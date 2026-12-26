import Foundation
@preconcurrency import AVFoundation
import Accelerate
import CoreMedia
import os

/// Thin NSObject shim that bridges AVCaptureAudioDataOutput's
/// Objective-C delegate protocol to a Swift closure. Lets `AudioRecorder`
/// stay a plain `final class` rather than inheriting NSObject just to
/// adopt one delegate method. Marked `@unchecked Sendable` because the
/// AVCapture machinery only invokes the delegate from its configured
/// queue; the closure handles the actor hop itself.
private final class SampleBufferForwarder: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let handler: @Sendable (CMSampleBuffer) -> Void

    init(handler: @escaping @Sendable (CMSampleBuffer) -> Void) {
        self.handler = handler
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        handler(sampleBuffer)
    }
}

/// Microphone capture, built on AVCaptureSession.
///
/// Why AVCaptureSession and not AVAudioEngine? Capture-only workloads sit
/// awkwardly inside AVAudioEngine's audio-graph model — every recording
/// pays for the graph machinery (AUHAL device-property overrides, tap
/// format propagation, ConfigurationChange rebuilds) without using it.
/// In practice that machinery is *also* the source of most of the
/// flakiness we see: USB devices that share clock with the output (Yeti,
/// audio interfaces) get silently knocked into stale formats when system
/// audio output changes, and the engine's catch-all ConfigurationChange
/// notification doesn't always fire for those subtle clock shifts.
///
/// AVCaptureSession is the AVFoundation media-capture stack — same one
/// Apple's speech-recognition samples and most macOS recording apps use.
/// It's designed around "this device → give me samples; handle
/// reconfiguration internally", with dedicated notifications for runtime
/// errors and device disconnects, and an explicit
/// beginConfiguration/commitConfiguration model for hot-swaps. We get a
/// stream of `CMSampleBuffer`s on a delegate queue; everything else (mono
/// downmix, level metering, 16 kHz resample for WhisperKit) is ours.
@MainActor
final class AudioRecorder {
    private let targetSampleRate: Double = 16_000

    /// Captured audio, and the rate it was captured at.
    ///
    /// Behind a lock, and written on the capture queue rather than the main
    /// actor. It used to be main-actor state appended from a
    /// `Task { @MainActor }` per buffer, which loses the end of the recording:
    /// `stop()` runs on the main actor, bumps `startGeneration` and reads the
    /// buffer immediately, so every hop still queued behind it then failed its
    /// generation check and was **discarded**. However far behind the main actor
    /// happened to be — driving the HUD, the level meter and SwiftUI, on a main
    /// thread this app has a documented history of starving — is exactly how
    /// much of the tail went missing, which is why it came and went.
    ///
    /// The per-buffer hop was also unordered: `Task { @MainActor }` carries no
    /// FIFO guarantee, so buffers could be appended out of sequence and quietly
    /// scramble the audio.
    ///
    /// The main actor now only gets the level meter, which is allowed to drop
    /// frames. Audio never is.
    private struct Captured {
        var samples: [Float] = []   // mono, at native rate
        var sampleRate: Double = 0  // from the first CMSampleBuffer
        var generation: Int = 0
        var accepting = false
    }
    private let captured = OSAllocatedUnfairLock(initialState: Captured())
    private var running = false
    private var startInFlight = false

    /// Thread-safe "a capture session is physically running right now" flag.
    /// Flipped true off-main the instant `startRunning()` returns — *before*
    /// the main-actor hop that publishes readiness to the pipeline — so the
    /// off-main starvation sentinel can tell "the mic is live and capturing,
    /// only the main-actor UI update is wedged behind a WindowServer stall"
    /// apart from "the mic genuinely hasn't started yet". Diagnostic only;
    /// minor staleness across teardown paths doesn't matter.
    let sessionPhysicallyLive = OSAllocatedUnfairLock(initialState: false)

    /// Which leg of the startup pipeline the in-flight attempt is on.
    /// Drives two things: the resolution watchdog's "are we still stuck
    /// where I think we are" check, and the cancel/teardown logs that
    /// tell us *where* a slow start was when the user gave up on it.
    private enum StartPhase: String {
        case idle, resolving, buildingSession, running
    }
    private var startPhase: StartPhase = .idle

    /// Wall-clock origin of the in-flight start, for the phase logs.
    private var startBegan = Date.distantPast

    /// Generation counter so a Bluetooth start still in HFP negotiation
    /// when the user releases the hotkey doesn't end up adopting its
    /// session after we've already returned to .idle. Bumped by `start`,
    /// `stop`, `cancelStart`, and on each retry path inside
    /// `handleStartFailure`.
    private var startGeneration: Int = 0

    /// The live session, set once `adoptSession` accepts a started session
    /// from the off-main setup task. Nil between `stop()` and the next
    /// successful start.
    private var session: AVCaptureSession?

    /// Last successfully-resolved capture device, keyed by its CoreAudio
    /// UID. `AVCaptureDevice(uniqueID:)` plus the Bluetooth transport
    /// probe are synchronous coreaudiod round-trips that can block for
    /// seconds when the HAL is busy (USB mic waking from autosuspend,
    /// aggregate-device churn from meeting taps, recent default-device
    /// swap) — and they used to run *before* any watchdog existed, which
    /// is how "stuck on Connecting" happened. Re-using the device object
    /// from the previous start skips those queries entirely in the common
    /// same-mic-as-last-time case. Invalidated when the device
    /// disconnects (observer in `init`) and re-validated against
    /// `isConnected` before each use.
    private var cachedDevice: (uid: String, device: AVCaptureDevice, isBT: Bool)?

    /// Lifetime observer (separate from the per-session `observers` array,
    /// which is torn down after every recording) that drops `cachedDevice`
    /// when its hardware goes away.
    private var cacheInvalidationObserver: NSObjectProtocol?
    /// Strong reference to the delegate object — AVCaptureAudioDataOutput
    /// only weakly retains it.
    private var sampleForwarder: SampleBufferForwarder?
    /// Notification observers tied to the live session's lifecycle.
    private var observers: [NSObjectProtocol] = []
    /// Dedicated dispatch queue the capture output delivers buffers on.
    /// Reused across recordings.
    private let outputQueue = DispatchQueue(label: "Dictator.AudioRecorder.output", qos: .userInitiated)

    /// Most-recent time a CMSampleBuffer made it back to the main actor.
    /// The silent-capture watchdog uses this to spot the rare case where
    /// AVCaptureSession.startRunning() returns but no audio actually
    /// flows (device claimed exclusively by another app, BT device whose
    /// HFP negotiation half-failed, etc.).
    private var lastBufferTime: Date?
    private var silentCaptureTask: Task<Void, Never>?

    /// The mic the latest recording really used, which after a fallback isn't
    /// the preferred one.
    private(set) var deviceName: String?

    /// The `onLevel` value of the quietest signal `SilenceTrimmer.hasSound`
    /// counts as sound: √(1e-4) × 2.5, the meter's own scale. A muted mic
    /// stays below it; an idle room doesn't.
    static let soundLevel: Float = 0.025

    /// Why a recording gave no words, naming the mic: a muted mic and a mic
    /// that heard only the room need different fixes.
    func noWordsMessage(for samples: [Float]) -> String {
        let mic = deviceName ?? "your microphone"
        return SilenceTrimmer.hasSound(samples)
            ? "No speech heard from \(mic)"
            : "No sound from \(mic). Is it muted?"
    }

    /// 0...1 RMS reported on the main actor.
    var onLevel: (@MainActor (Float) -> Void)?

    /// Fired once the capture session is genuinely producing audio. On
    /// Bluetooth mics this can be 2–5 s after `start()` returns —
    /// callers should reflect "warming up" in their UI until then.
    var onReady: (@MainActor () -> Void)?

    /// Fired if session startup fails outright (mic permission denied at
    /// the OS level, the chosen device couldn't be added to the session,
    /// no input device at all, or the warm-up / silent-capture watchdog
    /// gave up). The recorder is left in a stopped state.
    var onStartFailed: (@MainActor (Error) -> Void)?

    /// Fired if capture is lost while running — runtime error from
    /// CoreAudio, the active input device was disconnected, or session
    /// was interrupted. The recorder stops itself first.
    var onUnexpectedStop: (@MainActor (String) -> Void)?

    init() {
        // Drop the cached device the moment its hardware disappears so a
        // stale AVCaptureDevice can't win the fast path after a replug.
        // Same Sendable dance as the per-session observers below: pull the
        // UID out of the Notification before entering assumeIsolated.
        cacheInvalidationObserver = NotificationCenter.default.addObserver(
            forName: AVCaptureDevice.wasDisconnectedNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let uniqueID = (note.object as? AVCaptureDevice)?.uniqueID
            MainActor.assumeIsolated {
                guard let self, let uniqueID, self.cachedDevice?.uid == uniqueID else { return }
                self.cachedDevice = nil
            }
        }
    }

    /// Kick off session startup. Returns immediately — every CoreAudio /
    /// AVFoundation touch (device resolution, BT probe, session build,
    /// `startRunning()`) runs off-main. Keeping the main actor free is
    /// load-bearing for the warmup watchdogs: they're async `Task @MainActor`s
    /// that need to actually run when their sleep ends, which they can't do
    /// if main is mid-CoreAudio query. Caller is notified via `onReady`
    /// (success) or `onStartFailed` (failure), both on the main actor.
    func start() {
        // Neither early-out may stay silent: a silent return here leaves the
        // pipeline waiting forever for an onReady that will never fire —
        // i.e. "stuck on Connecting" with zero log evidence, which is
        // exactly the hole that made the Jun 2026 stalls undiagnosable.
        if startInFlight {
            MicLog.log("Mic start: ignored — start already in flight (phase=\(startPhase.rawValue), gen=\(startGeneration), began \(Int(Date().timeIntervalSince(startBegan) * 1000))ms ago)")
            return
        }
        if running {
            // Desync: the caller believes it's starting fresh but we still
            // hold a live session, so some previous stop never happened.
            // Recover by dropping the zombie and starting clean — the
            // alternative (silently no-oping) wedges every dictation until
            // the app is relaunched.
            MicLog.log("Mic start: recorder still running from a previous session (gen=\(startGeneration)) — stopping zombie and starting fresh")
            _ = stop()
        }
        lastBufferTime = nil
        sessionPhysicallyLive.withLock { $0 = false }

        startInFlight = true
        startGeneration &+= 1
        let generation = startGeneration
        captured.withLock {
            $0 = Captured(samples: [], sampleRate: 0, generation: generation, accepting: true)
        }

        startBegan = Date()
        let preferred = AudioDeviceManager.shared.preferredConnectedDevice()
        MicLog.log("Mic start: gen=\(generation) preferred=\(preferred?.name ?? "system default")")

        // Fast path: same explicit device as last time, still connected →
        // reuse the resolved AVCaptureDevice and skip the coreaudiod
        // round-trips entirely. This makes the everyday case (Yeti on the
        // desk, dictating all day) immune to HAL sluggishness — there is
        // nothing left in the path that can block before the session-phase
        // watchdog is armed.
        if let preferred, !preferred.isSystemDefault,
           let cached = cachedDevice, cached.uid == preferred.uid,
           cached.device.isConnected {
            MicLog.log("Mic start: cached device '\(cached.device.localizedName)' (gen \(generation))")
            beginSession(device: cached.device, isBT: cached.isBT, allowDefaultFallback: true, generation: generation)
            return
        }

        resolveAndStart(preferred: preferred, allowDefaultFallback: true, generation: generation)
    }

    /// Resolve `preferred` (nil = system default) to a live AVCaptureDevice
    /// off-main, then hand off to `beginSession` on success. The resolution
    /// queries are synchronous Mach round-trips into coreaudiod that can
    /// block for seconds when the HAL is busy; two defences here:
    ///
    /// 1. They run on a GCD global queue, NOT the Swift cooperative pool —
    ///    a wedged query parks a disposable GCD thread instead of eating
    ///    one of the pool's ~core-count threads (repeated retries against a
    ///    wedged coreaudiod used to starve the pool and stall *everything*).
    /// 2. A dedicated watchdog covers the resolution phase. This phase had
    ///    NO timeout before — the session-phase watchdog was only armed
    ///    after resolution completed, so a blocked `AVCaptureDevice(uniqueID:)`
    ///    left the user staring at "Connecting" forever. On timeout we
    ///    orphan the stuck query (generation bump), fall back to the system
    ///    default, and if even that doesn't resolve, fail with a real error.
    private func resolveAndStart(preferred: AudioDevice?, allowDefaultFallback: Bool, generation: Int) {
        startPhase = .resolving
        let began = Date()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let device = Self.resolveCaptureDevice(preferred: preferred)
            let isBT = Self.isBluetoothDevice(device)
            let ms = Int(Date().timeIntervalSince(began) * 1000)
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard generation == self.startGeneration else {
                    // The watchdog (or a cancel) moved on without us. Log the
                    // real duration — this is the line that tells us how long
                    // the wedged query actually took.
                    MicLog.log("Mic start: stale resolution of '\(device?.localizedName ?? "nil")' discarded after \(ms)ms (gen \(generation))")
                    return
                }
                MicLog.log("Mic start: resolved '\(device?.localizedName ?? "nil")' isBT=\(isBT ? 1 : 0) in \(ms)ms (gen \(generation))")
                if let device, let preferred, !preferred.isSystemDefault, device.uniqueID == preferred.uid {
                    self.cachedDevice = (preferred.uid, device, isBT)
                }
                self.beginSession(device: device, isBT: isBT, allowDefaultFallback: allowDefaultFallback, generation: generation)
            }
        }

        // Resolution watchdog. Generation guard + phase check together mean
        // this only fires while *this* attempt is still stuck resolving —
        // once beginSession runs, the phase moves on and the session-phase
        // watchdog owns the timeout.
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(Self.resolutionTimeoutSeconds))
            guard let self else { return }
            guard self.startInFlight, generation == self.startGeneration, self.startPhase == .resolving else { return }
            if allowDefaultFallback {
                MicLog.log("Mic start: resolution timed out after \(Self.resolutionTimeoutSeconds)s (gen \(generation)) — falling back to system default")
                self.startGeneration &+= 1
                self.resolveAndStart(preferred: nil, allowDefaultFallback: false, generation: self.startGeneration)
            } else {
                MicLog.log("Mic start: default-device resolution timed out after \(Self.resolutionTimeoutSeconds)s (gen \(generation)) — giving up")
                self.startInFlight = false
                self.startPhase = .idle
                self.onStartFailed?(NSError(
                    domain: "Dictator",
                    code: -4,
                    userInfo: [NSLocalizedDescriptionKey: "The audio system isn't responding. Try again in a moment, or pick a different input in Settings."]
                ))
            }
        }
    }

    /// Main-actor continuation once a device is in hand (resolved or cached).
    /// Bails if the generation has moved on (user released the hotkey, or a
    /// concurrent start raced us). Picks the timeout / retry policy from the
    /// device's BT-ness, then hands off to the existing per-attempt setup.
    private func beginSession(device: AVCaptureDevice?, isBT: Bool, allowDefaultFallback: Bool, generation: Int) {
        guard generation == startGeneration else { return }
        startPhase = .buildingSession
        // Pick a timeout (and retry policy) based on device type. Bluetooth
        // legitimately takes 3–5 s for HFP negotiation on the first open,
        // so it gets the generous budget. Wired devices (USB, built-in)
        // should be sub-second; a multi-second wait there usually means
        // CoreAudio is wedged on a transient glitch — those clear cleanly
        // on a same-device retry, which is much more user-visible than
        // falling straight back to the system default.
        let timeout: Double = isBT ? 6 : Self.wiredWarmupTimeoutSeconds
        let sameDeviceRetries = isBT ? 0 : 1
        startSessionAsync(
            device: device,
            allowDefaultFallback: allowDefaultFallback,
            sameDeviceRetriesRemaining: sameDeviceRetries,
            generation: generation,
            timeoutSeconds: timeout
        )
    }

    /// Timeout budget for wired devices (USB, built-in). Short because a
    /// healthy `startRunning()` on those returns in well under a second;
    /// the sub-3-second window catches genuine hangs while still allowing
    /// some headroom for first-touch CoreAudio bring-up.
    private static let wiredWarmupTimeoutSeconds: Double = 2.5

    /// Timeout budget for the device-resolution phase. A healthy
    /// `AVCaptureDevice(uniqueID:)` + transport probe completes in
    /// single-digit milliseconds; anything in whole seconds means
    /// coreaudiod is wedged and waiting longer won't help.
    private static let resolutionTimeoutSeconds: Double = 2.0

    /// True when the AVCaptureDevice's underlying CoreAudio device reports
    /// a Bluetooth transport. We bridge via the device UID since
    /// AVCaptureDevice itself doesn't expose transport type for audio.
    /// Nonisolated so the detached startup task can run it off-main —
    /// the underlying CoreAudio property query is one of the calls that
    /// previously froze main on a busy coreaudiod.
    private nonisolated static func isBluetoothDevice(_ device: AVCaptureDevice?) -> Bool {
        guard let device,
              let coreAudioID = AudioDeviceEnumerator.deviceID(forUID: device.uniqueID)
        else { return false }
        return AudioDeviceEnumerator.isBluetooth(deviceID: coreAudioID)
    }

    /// One-line state snapshot for the pipeline-level warmup watchdog —
    /// when `.warmingUp` hangs, this names which of our invariants broke.
    var debugState: String {
        let lastBuffer = lastBufferTime.map { "\(Int(Date().timeIntervalSince($0) * 1000))ms ago" } ?? "never"
        return "running=\(running) startInFlight=\(startInFlight) phase=\(startPhase.rawValue) gen=\(startGeneration) session=\(session == nil ? "nil" : "live") lastBuffer=\(lastBuffer)"
    }

    /// Abort an in-flight startup. The async setup task still runs to
    /// completion (we can't preempt CoreAudio negotiation), but its
    /// completion handler discards the session instead of adopting it.
    /// Safe to call when no startup is in flight.
    func cancelStart() {
        if startInFlight {
            // The smoking-gun line for slow starts: how long the user sat
            // on "Connecting" before giving up, and which phase ate it.
            MicLog.log("Mic start: cancelled by caller after \(Int(Date().timeIntervalSince(startBegan) * 1000))ms in phase=\(startPhase.rawValue)")
        }
        startGeneration &+= 1
        startInFlight = false
        startPhase = .idle
    }

    /// Mid-recording snapshot of the captured audio, resampled to 16 kHz
    /// mono so it can be fed straight into the same ASR path as the final
    /// transcript. Used by the HUD's interim preview — we re-transcribe the
    /// growing buffer every ~second so the user sees a running draft.
    /// The internal buffer isn't drained; this is purely a read.
    func snapshotResampled16k() -> [Float] {
        let (snap, rate) = captured.withLock { ($0.samples, $0.sampleRate) }
        guard rate > 0, !snap.isEmpty else { return [] }
        if abs(rate - targetSampleRate) < 1 { return snap }
        return AudioResampler.mono(samples: snap, from: rate, to: targetSampleRate) ?? []
    }

    /// How long the mic stays open after the hotkey is released.
    ///
    /// Releasing the key is not the moment the last word reached us: a
    /// buffer spends ~100–150 ms between the capsule and the delegate (USB
    /// transfer, the device's own buffering, AVCaptureSession's queue), and
    /// people let go *as* they finish the word, not after it. Stopping on the
    /// release itself threw that audio away — "the end of what I said is
    /// missing, sometimes", depending on how close to the last syllable the
    /// key came up. The silence trimmer takes back whatever this over-captures.
    static let releaseTailSeconds: Double = 0.35

    /// `stop()`, after keeping the mic open for `releaseTailSeconds`.
    ///
    /// Cancellation cuts the wait short but still stops the recorder, so a
    /// cancelled caller can never leave the mic running.
    func stopAfterReleaseTail() async -> [Float] {
        try? await Task.sleep(for: .seconds(Self.releaseTailSeconds))
        return stop()
    }

    /// Stop capture and return 16 kHz mono Float32 samples ready for
    /// WhisperKit. All sample-rate conversion happens here on the main
    /// actor, off the capture queue. Safe to call multiple times; later
    /// calls return an empty array.
    func stop() -> [Float] {
        startGeneration &+= 1
        startInFlight = false
        startPhase = .idle
        sessionPhysicallyLive.withLock { $0 = false }
        if running {
            teardownSession()
            running = false
        }
        silentCaptureTask?.cancel()
        silentCaptureTask = nil

        // Close the door first, then wait for the capture queue to go idle, so
        // a delegate callback already in flight finishes appending before the
        // buffer is read. `outputQueue` is serial, so this returns as soon as
        // any in-progress buffer is done — microseconds, not a delay the user
        // can feel, and it is the difference between keeping the last words and
        // dropping them.
        captured.withLock { $0.accepting = false }
        outputQueue.sync {}

        let (nativeSamples, rate) = captured.withLock { state -> ([Float], Double) in
            let result = (state.samples, state.sampleRate)
            state.samples = []
            return result
        }

        // How much audio we kept against how long the mic was open. These should
        // agree to within a buffer; a gap means samples were lost on the way in,
        // which is exactly the failure that made dictations lose their last
        // words and left no trace anywhere. Cheap, and it turns a silent class
        // of bug into a line in the log.
        if rate > 0, startBegan.timeIntervalSince1970 > 0 {
            let captured = Double(nativeSamples.count) / rate
            let elapsed = Date().timeIntervalSince(startBegan)
            MicLog.log(String(format: "Mic stop: kept %.2fs of audio, mic open %.2fs.", captured, elapsed))
            if elapsed > 0.5, captured < elapsed - 0.35 {
                MicLog.log(String(format:
                    "Mic stop: kept %.2fs of audio but the mic was open %.2fs — %.2fs missing.",
                    captured, elapsed, elapsed - captured))
            }
        }

        guard rate > 0 else { return nativeSamples }
        return AudioResampler.mono(samples: nativeSamples, from: rate, to: targetSampleRate)
            ?? nativeSamples
    }

    // MARK: - Setup pipeline

    private func startSessionAsync(
        device: AVCaptureDevice?,
        allowDefaultFallback: Bool,
        sameDeviceRetriesRemaining: Int,
        generation: Int,
        timeoutSeconds: Double
    ) {
        guard let device else {
            startInFlight = false
            startPhase = .idle
            onStartFailed?(NSError(
                domain: "Dictator",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "No microphone available."]
            ))
            return
        }

        // Forwarder closes over `generation` so any samples it delivers
        // are tagged with the start they came from. If the user cancels or
        // we retry, samples from the stale generation get dropped on main.
        let capturedGeneration = generation
        let store = captured
        let forwarder = SampleBufferForwarder { [weak self] sampleBuffer in
            guard let processed = Self.processSampleBuffer(sampleBuffer) else { return }
            // Append here, on the serial capture queue, so the audio lands in
            // order and without waiting on the main actor. This is the whole
            // fix for the dropped tail — see `Captured`.
            let accepted = store.withLock { state -> Bool in
                guard state.accepting, state.generation == capturedGeneration else { return false }
                state.samples.append(contentsOf: processed.mono)
                state.sampleRate = processed.sampleRate
                return true
            }
            guard accepted else { return }
            // The meter and the diagnostics can hop, and can be dropped: they
            // are how the recording *looks*, not what it is.
            Task { @MainActor [weak self, processed, capturedGeneration] in
                guard let self, self.startGeneration == capturedGeneration else { return }
                self.noteBufferArrived(level: processed.level, sampleRate: processed.sampleRate)
            }
        }
        let queue = outputQueue
        let liveFlag = sessionPhysicallyLive

        // GCD global queue, not Task.detached: `AVCaptureDeviceInput(device:)`
        // and `startRunning()` both block in CoreAudio/CMIO when the HAL is
        // slow. On the Swift cooperative pool a blocked call holds one of the
        // pool's ~core-count threads hostage; a few retries against a wedged
        // coreaudiod could starve the pool and stall every other async task
        // in the app. GCD spins up (and later reaps) extra threads instead.
        let sessionBuildBegan = Date()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let session = AVCaptureSession()
            session.beginConfiguration()

            do {
                let input = try AVCaptureDeviceInput(device: device)
                guard session.canAddInput(input) else {
                    session.commitConfiguration()
                    throw NSError(
                        domain: "Dictator",
                        code: -2,
                        userInfo: [NSLocalizedDescriptionKey: "Couldn't attach \(device.localizedName) to the capture session."]
                    )
                }
                session.addInput(input)

                let output = AVCaptureAudioDataOutput()
                // Interleaved Float32 PCM keeps the per-buffer extraction
                // simple — one CMBlockBuffer, samples laid out frame-by-
                // frame with channels grouped. Sample rate and channel
                // count are left to the device; we downmix and resample
                // ourselves at stop time so the device can use whatever
                // it likes natively (usually 44.1 / 48 / 96 kHz).
                output.audioSettings = [
                    AVFormatIDKey: Int(kAudioFormatLinearPCM),
                    AVLinearPCMBitDepthKey: 32,
                    AVLinearPCMIsFloatKey: true,
                    AVLinearPCMIsNonInterleaved: false,
                    AVLinearPCMIsBigEndianKey: false,
                ]
                output.setSampleBufferDelegate(forwarder, queue: queue)
                guard session.canAddOutput(output) else {
                    session.commitConfiguration()
                    throw NSError(
                        domain: "Dictator",
                        code: -3,
                        userInfo: [NSLocalizedDescriptionKey: "Couldn't attach the audio output to the capture session."]
                    )
                }
                session.addOutput(output)

                session.commitConfiguration()
                // startRunning blocks until the session is producing
                // samples. On BT this includes HFP profile negotiation;
                // on USB it's near-instant unless the device is held by
                // another app — that case is what the watchdog below
                // catches.
                session.startRunning()
                // The mic is now physically capturing. Record that here, off-main,
                // before the main-actor hop below — which can sit starved for
                // seconds behind a WindowServer wedge. The starvation sentinel
                // reads this to report the honest state ("mic live, UI frozen").
                liveFlag.withLock { $0 = true }
            } catch {
                Task { @MainActor [weak self] in
                    self?.handleStartFailure(
                        error: error,
                        allowDefaultFallback: allowDefaultFallback,
                        generation: generation
                    )
                }
                return
            }

            let ms = Int(Date().timeIntervalSince(sessionBuildBegan) * 1000)
            Task { @MainActor [weak self] in
                guard let self else { return }
                MicLog.log("Mic start: session running on '\(device.localizedName)' in \(ms)ms (gen \(generation), total \(Int(Date().timeIntervalSince(self.startBegan) * 1000))ms)")
                self.adoptSession(
                    session: session,
                    forwarder: forwarder,
                    generation: generation
                )
            }
        }

        // Warmup watchdog. CoreAudio occasionally blocks indefinitely
        // inside startRunning — USB device claimed exclusively by another
        // app, device in power-state limbo, coreaudiod stuck after a
        // recent input swap. After `timeoutSeconds` of no progress treat
        // the in-flight attempt as a timeout — different path from a
        // hard failure (config error, no device) because timeouts on
        // wired devices typically clear on a same-device retry.
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(timeoutSeconds))
            guard let self else { return }
            guard self.startInFlight, generation == self.startGeneration else { return }
            MicLog.log("Mic start: session warmup timed out after \(timeoutSeconds)s on '\(device.localizedName)' (gen \(generation), retries left \(sameDeviceRetriesRemaining), fallback \(allowDefaultFallback ? 1 : 0))")
            let err = NSError(
                domain: "Dictator",
                code: -1,
                userInfo: [
                    NSLocalizedDescriptionKey: "\(device.localizedName) didn't respond. Another app may be using it — try a different input in Settings."
                ]
            )
            self.handleStartTimeout(
                error: err,
                device: device,
                sameDeviceRetriesRemaining: sameDeviceRetriesRemaining,
                allowDefaultFallback: allowDefaultFallback,
                generation: generation,
                timeoutSeconds: timeoutSeconds
            )
        }
    }

    /// Main-actor completion handler for a successful off-main setup. If
    /// the generation no longer matches, the user released the hotkey
    /// while we were warming up — drop the session rather than firing
    /// `onReady`.
    private func adoptSession(
        session newSession: AVCaptureSession,
        forwarder: SampleBufferForwarder,
        generation: Int
    ) {
        guard generation == startGeneration else {
            // Superseded mid-warmup (user released, or a retry/fallback bumped
            // the generation). `startRunning()` set `sessionPhysicallyLive` true
            // off-main on this now-stale session; clear it so the stall sampler
            // and starvation sentinel don't read a false "mic live".
            sessionPhysicallyLive.withLock { $0 = false }
            stopSessionAsync(newSession)
            return
        }
        session = newSession
        deviceName = (newSession.inputs.first as? AVCaptureDeviceInput)?.device.localizedName
        sampleForwarder = forwarder
        installObservers(for: newSession)
        running = true
        startInFlight = false
        startPhase = .running
        startSilentCaptureWatchdog()
        onReady?()
    }

    /// Called on hard configuration errors (no device, can't add input /
    /// output to the session). Skips the same-device retry path because
    /// these errors are repeatable — retrying the same device just hits
    /// the same wall.
    private func handleStartFailure(
        error: Error,
        allowDefaultFallback: Bool,
        generation: Int
    ) {
        guard generation == startGeneration else { return }
        MicLog.log("Mic start: session setup failed (gen \(generation), fallback \(allowDefaultFallback ? 1 : 0)): \(error.localizedDescription)")
        if allowDefaultFallback {
            // Bump the generation so any still-pending setup task becomes
            // stale on completion, then retry against the system default.
            // Resolution of the default device goes through the watchdogged
            // off-main path — `AVCaptureDevice.default(for:)` is itself a
            // coreaudiod round-trip and used to run right here on the main
            // actor, where a wedged HAL froze the UI on "Connecting".
            startGeneration &+= 1
            resolveAndStart(preferred: nil, allowDefaultFallback: false, generation: startGeneration)
        } else {
            startInFlight = false
            startPhase = .idle
            onStartFailed?(error)
        }
    }

    /// Called when the warmup watchdog fires. Distinct from
    /// `handleStartFailure` because a wedged `startRunning()` on a wired
    /// device — the common case the user actually sees — almost always
    /// clears on a same-device retry; that's much closer to what the
    /// user wanted (their picked input) than the silent fallback to the
    /// system default that the old code did. We bump the generation
    /// before the retry so the original hung detached task's eventual
    /// completion gets discarded by `adoptSession`'s generation guard.
    private func handleStartTimeout(
        error: Error,
        device: AVCaptureDevice,
        sameDeviceRetriesRemaining: Int,
        allowDefaultFallback: Bool,
        generation: Int,
        timeoutSeconds: Double
    ) {
        guard generation == startGeneration else { return }
        if sameDeviceRetriesRemaining > 0 {
            startGeneration &+= 1
            startSessionAsync(
                device: device,
                allowDefaultFallback: allowDefaultFallback,
                sameDeviceRetriesRemaining: sameDeviceRetriesRemaining - 1,
                generation: startGeneration,
                timeoutSeconds: timeoutSeconds
            )
        } else if allowDefaultFallback {
            // Same off-main, watchdogged default-device path as
            // `handleStartFailure` — never query the HAL from main.
            startGeneration &+= 1
            resolveAndStart(preferred: nil, allowDefaultFallback: false, generation: startGeneration)
        } else {
            startInFlight = false
            startPhase = .idle
            onStartFailed?(error)
        }
    }

    // MARK: - Runtime observation

    private func installObservers(for session: AVCaptureSession) {
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: AVCaptureSession.runtimeErrorNotification,
            object: session,
            queue: .main
        ) { [weak self] note in
            // Extract Sendable values from the Notification before crossing
            // into MainActor.assumeIsolated — Notification itself isn't
            // Sendable so Swift 6 won't let us reference it from inside.
            let detail = (note.userInfo?[AVCaptureSessionErrorKey] as? NSError)?.localizedDescription
                ?? "unknown error"
            MainActor.assumeIsolated {
                self?.handleUnexpectedStop("Audio capture failed: \(detail).")
            }
        })
        observers.append(center.addObserver(
            forName: AVCaptureDevice.wasDisconnectedNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let device = note.object as? AVCaptureDevice
            let uniqueID = device?.uniqueID
            let localizedName = device?.localizedName ?? "Microphone"
            MainActor.assumeIsolated {
                guard let self, let uniqueID else { return }
                guard self.running else { return }
                let inputDevices = (self.session?.inputs.compactMap { ($0 as? AVCaptureDeviceInput)?.device }) ?? []
                guard inputDevices.contains(where: { $0.uniqueID == uniqueID }) else { return }
                self.handleUnexpectedStop("\(localizedName) was disconnected.")
            }
        })
        observers.append(center.addObserver(
            forName: AVCaptureSession.wasInterruptedNotification,
            object: session,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleUnexpectedStop("Audio capture was interrupted.")
            }
        })
    }

    private func teardownObservers() {
        let center = NotificationCenter.default
        for o in observers { center.removeObserver(o) }
        observers.removeAll()
    }

    private func teardownSession() {
        teardownObservers()
        silentCaptureTask?.cancel()
        silentCaptureTask = nil
        if let s = session {
            stopSessionAsync(s)
        }
        session = nil
        sampleForwarder = nil
        // The session is gone — keep the diagnostic flag honest (covers
        // stop() and the unexpected-stop / device-loss path).
        sessionPhysicallyLive.withLock { $0 = false }
        // And stop accepting audio into the buffer. `stop()` does this before
        // draining the queue; this covers the paths that don't go through it,
        // like a device disappearing mid-recording.
        captured.withLock { $0.accepting = false }
    }

    /// `stopRunning()` can block briefly when tearing down a Bluetooth
    /// session (un-engaging HFP). Move it off-main so it doesn't beach-
    /// ball the UI during a stop. Capture the session by value into the
    /// detached task — once we've stopped tracking it on the main actor
    /// it's safe to let the task own it for the brief stop window.
    private nonisolated func stopSessionAsync(_ session: AVCaptureSession) {
        // GCD rather than the cooperative pool for the same reason as the
        // setup path: a teardown blocked on a flaky device shouldn't pin
        // one of the pool's threads.
        DispatchQueue.global(qos: .utility).async { session.stopRunning() }
    }

    private func handleUnexpectedStop(_ message: String) {
        guard running else { return }
        MicLog.log("Mic capture lost: \(message)")
        teardownSession()
        running = false
        startPhase = .idle
        onUnexpectedStop?(message)
    }

    // MARK: - Silent-capture watchdog

    /// Belt-and-braces: AVCaptureSession.startRunning() can return having
    /// declared itself "running" without ever producing a sample buffer
    /// (we've seen this on USB devices that get stuck mid-init). Without
    /// this, the user gets a Recording state with a flat waveform and no
    /// transcript. After 1.5 s of running with no buffer delivered, treat
    /// it as a startup failure so the pipeline can leave the recording
    /// state cleanly.
    private func startSilentCaptureWatchdog() {
        silentCaptureTask?.cancel()
        silentCaptureTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1500))
            guard let self else { return }
            guard self.running, self.lastBufferTime == nil else { return }
            MicLog.log("Mic start: silent-capture watchdog fired — session running but no buffers after 1.5s")
            self.handleUnexpectedStop("Mic isn't producing audio. Try a different input in Settings.")
        }
    }

    // MARK: - Sample buffer ingest

    /// Main-actor bookkeeping for a buffer that has *already* been stored.
    ///
    /// Deliberately carries no audio. The samples are appended on the capture
    /// queue before this is scheduled, so a slow or starved main actor can delay
    /// the meter and the watchdog's clock without costing a single sample.
    private func noteBufferArrived(level: Float, sampleRate: Double) {
        guard running || startInFlight else { return }
        if lastBufferTime == nil {
            MicLog.log("Mic start: first buffer \(Int(Date().timeIntervalSince(startBegan) * 1000))ms after start (rate=\(Int(sampleRate)))")
        }
        lastBufferTime = Date()
        onLevel?(level)
    }

    // MARK: - Static helpers (off-main, no actor isolation)

    private struct ProcessedBuffer: Sendable {
        let mono: [Float]
        let level: Float
        let sampleRate: Double
    }

    private nonisolated static func processSampleBuffer(_ sampleBuffer: CMSampleBuffer) -> ProcessedBuffer? {
        guard let formatDesc = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbdPtr = CMAudioFormatDescriptionGetStreamBasicDescription(formatDesc) else { return nil }
        let asbd = asbdPtr.pointee
        let sampleRate = asbd.mSampleRate
        let channels = Int(asbd.mChannelsPerFrame)
        guard channels > 0, sampleRate > 0 else { return nil }

        let frameCount = Int(CMSampleBufferGetNumSamples(sampleBuffer))
        guard frameCount > 0,
              let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { return nil }

        var totalLength = 0
        var dataPointer: UnsafeMutablePointer<CChar>?
        let status = CMBlockBufferGetDataPointer(
            blockBuffer,
            atOffset: 0,
            lengthAtOffsetOut: nil,
            totalLengthOut: &totalLength,
            dataPointerOut: &dataPointer
        )
        guard status == noErr, let dataPointer else { return nil }
        let totalFloats = totalLength / MemoryLayout<Float>.size
        // Defensive: the CMBlockBuffer should contain exactly
        // frameCount * channels floats. Bail rather than read garbage.
        guard totalFloats == frameCount * channels else { return nil }

        let floats = UnsafeRawPointer(dataPointer)
            .assumingMemoryBound(to: Float.self)
        let buffer = UnsafeBufferPointer(start: floats, count: totalFloats)

        var mono = [Float](repeating: 0, count: frameCount)
        if channels == 1 {
            mono.withUnsafeMutableBufferPointer { dst -> Void in
                memcpy(dst.baseAddress!, buffer.baseAddress!, frameCount * MemoryLayout<Float>.size)
            }
        } else {
            mono.withUnsafeMutableBufferPointer { dst -> Void in
                let base = dst.baseAddress!
                let invChannels = 1 / Float(channels)
                for i in 0..<frameCount {
                    var sum: Float = 0
                    let frameStart = i * channels
                    for c in 0..<channels { sum += buffer[frameStart + c] }
                    base[i] = sum * invChannels
                }
            }
        }

        var rms: Float = 0
        mono.withUnsafeBufferPointer { ptr -> Void in
            vDSP_rmsqv(ptr.baseAddress!, 1, &rms, vDSP_Length(frameCount))
        }
        // Map RMS onto [0, 1] via a square-root curve. Linear scaling (the
        // original `rms * 8`) collapses quieter mics — AirPods, distant USB,
        // anything with low OS-side gain — below the HUD waveform's 0.05
        // floor, so the bars looked frozen during normal speech. Sqrt
        // compresses the dynamic range so RMS ~0.005 (quiet) lifts visibly
        // off the floor without pinning RMS ~0.2 (loud) at the top.
        let level = min(1, max(0, sqrtf(rms) * 2.5))
        return ProcessedBuffer(mono: mono, level: level, sampleRate: sampleRate)
    }

    /// Resolve a preferred entry through to a live `AVCaptureDevice`. The
    /// "System default" sentinel — and any fall-through case — resolves to
    /// `AVCaptureDevice.default(for: .audio)`, which is whatever macOS
    /// currently has set as the system input. `AVCaptureDevice.uniqueID`
    /// matches CoreAudio's device UID for real hardware, so the look-up
    /// just works. Nonisolated and takes the preferred entry as a parameter
    /// (rather than reading `AudioDeviceManager.shared` itself) so the
    /// caller can do the cheap dict read on main and hand the heavy
    /// `AVCaptureDevice(uniqueID:)` lookup off to a background task.
    private nonisolated static func resolveCaptureDevice(preferred: AudioDevice?) -> AVCaptureDevice? {
        guard let preferred else {
            return AVCaptureDevice.default(for: .audio)
        }
        if preferred.isSystemDefault {
            return AVCaptureDevice.default(for: .audio)
        }
        return AVCaptureDevice(uniqueID: preferred.uid)
            ?? AVCaptureDevice.default(for: .audio)
    }

}
