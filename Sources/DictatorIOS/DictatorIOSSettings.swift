import Foundation

/// Single source of truth for the iOS prototype's UserDefaults keys.
/// Centralised so the `@AppStorage` views in `SettingsView` and the
/// raw `UserDefaults.bool(forKey:)` reads in `RecordingViewModel` can't
/// drift apart on a typo.
///
/// Defaults are registered in `DictatorIOSApp.init()` via
/// `UserDefaults.standard.register(defaults:)` so first-launch reads
/// return the registered default rather than `false`.
enum DictatorIOSSettings {
    // Each toggle gates one family of substitutions inside
    // `SpokenCues.Options`. Defaults match the macOS app: everything on.
    static let cuePunctuationKey = "DictatorIOS.cues.punctuation"
    static let cueNumbersKey     = "DictatorIOS.cues.numbers"
    static let cueTimesKey       = "DictatorIOS.cues.times"
    static let cueCurrencyKey    = "DictatorIOS.cues.currency"
    static let cueEmojisKey      = "DictatorIOS.cues.emojis"

    /// The languages the user dictates in, as comma-separated codes ("de,fr");
    /// empty means all. Narrows which language's spoken punctuation a
    /// dictation is matched to. A string so `@AppStorage` can bind it.
    static let dictationLanguagesKey = "DictatorIOS.dictationLanguages"

    static func decodeLanguages(_ stored: String) -> [DictationLanguage] {
        stored.split(separator: ",").compactMap { DictationLanguage(rawValue: String($0)) }.filter { $0 != .auto }
    }

    static func encodeLanguages(_ languages: [DictationLanguage]) -> String {
        languages.map(\.rawValue).joined(separator: ",")
    }

    static var dictationLanguages: [DictationLanguage] {
        decodeLanguages(UserDefaults.standard.string(forKey: dictationLanguagesKey) ?? "")
    }

    /// Which of the user's languages they mostly dictate in, as a code; empty
    /// when unset. Asked only when they pick two or more, and the
    /// spoken-punctuation fallback when a dictation's language is unclear.
    static let primaryDictationLanguageKey = "DictatorIOS.primaryDictationLanguage"

    /// The stored primary while it's still one of the user's languages, else
    /// the first of them; nil with fewer than two.
    static var primaryDictationLanguage: DictationLanguage? {
        DictationLanguage.effectivePrimary(
            DictationLanguage(rawValue: UserDefaults.standard.string(forKey: primaryDictationLanguageKey) ?? ""),
            among: dictationLanguages)
    }

    /// Gates the optional Apple Foundation Models post-transcription
    /// cleanup pass. Defaults to ON when the device supports Apple
    /// Intelligence (the cleanup is genuinely useful for filler-heavy
    /// dictation and the cost is near-zero on capable hardware), OFF
    /// otherwise. `register(defaults:)` only fills in un-set keys, so
    /// any user who explicitly toggled it off keeps their preference.
    static let foundationCleanupKey = "DictatorIOS.foundationCleanupEnabled"

    /// Selected Parakeet model ID. Mirrors `ParakeetService.version(forID:)`
    /// — `"parakeet-tdt-0.6b-v3"`, `"parakeet-tdt-0.6b-v2"`, or
    /// `"parakeet-ultra"` (opt-in; see `ultraModelID`). Persists the
    /// user's pick across launches; first launch falls back to v3 via
    /// `registerDefaults()`.
    static let selectedModelKey = "DictatorIOS.selectedModelID"

    /// True once the user has either dismissed the "enable keyboard"
    /// onboarding card on the main view or actually used the keyboard
    /// (the host receives a `dictator://keyboard?...` URL). Hides the
    /// card thereafter so the main view stays uncluttered.
    static let keyboardOnboardingDismissedKey = "DictatorIOS.keyboardOnboardingDismissed"

    /// True once the user has either completed every step of the
    /// first-launch onboarding sheet (mic → model → keyboard install →
    /// Open Access) or chosen "Skip for now". One-and-done: the sheet
    /// supersedes the older scattered cards (which remain available as
    /// fallback re-prompts) and never re-presents once this flag flips.
    static let onboardingCompletedKey = "DictatorIOS.onboardingCompleted"

    /// True once the user has explicitly confirmed their model choice
    /// in the first-launch walkthrough's picker step. Persisted via
    /// `@AppStorage` rather than `@State` so a kill-and-relaunch
    /// mid-onboarding doesn't ask the user to re-pick a variant they
    /// already chose (and possibly already started downloading).
    static let modelChoiceConfirmedKey = "DictatorIOS.modelChoiceConfirmed"

    /// True once the user has dismissed the Scratchpad's "not syncing with
    /// your Mac" hint with its X button. Permanent — the hint never returns,
    /// even if they later disconnect a shared folder. No registered default:
    /// an un-set bool reads false, so the hint shows until explicitly closed.
    static let scratchpadSyncHintDismissedKey = "DictatorIOS.scratchpadSyncHintDismissed"

    /// How many minutes Dictator keeps the microphone warm in the background
    /// after a dictation, so the keyboard can dictate in place. 0 = off: the
    /// keyboard's Dictate button always opens the app. See BackgroundSession.
    static let backgroundSessionMinutesKey = "DictatorIOS.backgroundSessionMinutes"
    static let backgroundSessionChoices = [0, 5, 15, 60]

    /// Use Apple's Private Cloud Compute model for the Apple Intelligence
    /// passes (filler cleanup, Assist) when it's available, falling back to
    /// the on-device model. On by default; the larger model is markedly
    /// better at both, and the text goes to Apple's PCC servers, never ours.
    static let privateCloudComputeKey = "DictatorIOS.privateCloudComputeEnabled"

    /// Best-guess default Parakeet variant based on the device's
    /// preferred language. English-locale users get v2 (English-only)
    /// — it's slightly tighter on English accuracy because the model
    /// isn't splitting capacity across other European languages.
    /// Everyone else gets v3 (multilingual). The user can still flip
    /// either way from the onboarding picker or settings — this only
    /// decides what we recommend / pre-select.
    /// Parakeet Ultra: moondream's more accurate retrain of v3 — same
    /// languages, same decoder, int8 encoder (~615 MB against ~460 MB). The
    /// Mac's default, but only an option here and never recommended: it has
    /// not been run on a phone yet, and its encoder is ~40% bigger for the
    /// Neural Engine to compile and hold.
    static let ultraModelID = "parakeet-ultra"

    /// User-facing download size for a Parakeet variant, for copy that names
    /// the selected model's size (download buttons, the cellular warning).
    static func downloadSizeLabel(for modelID: String) -> String {
        modelID == ultraModelID ? "615 MB" : "460 MB"
    }

    /// The onboarding recommendation once the user has said which languages
    /// they dictate in: English alone gets v2, anything else needs v3. Not
    /// used for the registered default, which must not move under an install
    /// that already downloaded against it.
    @MainActor
    static func recommendedModelID(for languages: [DictationLanguage]) -> String {
        if languages.isEmpty { return recommendedModelID() }
        return languages == [.english] ? "parakeet-tdt-0.6b-v2" : "parakeet-tdt-0.6b-v3"
    }

    @MainActor
    static func recommendedModelID() -> String {
        // `Locale.preferredLanguages` returns BCP-47 tags like "en-GB"
        // / "en-US" / "fr-FR" / "de-DE". Prefix-match on the 2-letter
        // language code; the region doesn't matter for our split.
        let preferred = Locale.preferredLanguages.first ?? "en"
        let langCode = String(preferred.split(separator: "-").first ?? "en").lowercased()
        return langCode == "en" ? "parakeet-tdt-0.6b-v2" : "parakeet-tdt-0.6b-v3"
    }

    /// Register first-launch defaults so `UserDefaults.bool(forKey:)`
    /// reads return the intended value for un-set keys. Called once
    /// from `DictatorIOSApp.init()` (main actor). Built as a static
    /// func rather than a `static let` to keep Swift 6's Sendable
    /// check from flagging the dictionary's `Any` value type as
    /// not-concurrency-safe — this rebuilds the dict on each call,
    /// but it's only called once.
    @MainActor
    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            cuePunctuationKey: true,
            cueNumbersKey: true,
            cueTimesKey: true,
            cueCurrencyKey: true,
            cueEmojisKey: true,
            // Default reflects device capability — capable users get
            // the feature on, others see the toggle hidden so the
            // stored value is moot.
            foundationCleanupKey: AppleFoundationCleanup.isAvailable,
            // Locale-aware first-launch default: English locales get
            // v2, everyone else gets v3. The picker in the onboarding
            // sheet still lets the user flip either way.
            selectedModelKey: recommendedModelID(),
            backgroundSessionMinutesKey: 15,
            privateCloudComputeKey: true,
        ])
    }

    /// Composed `SpokenCues.Options` for non-view callers. Settings views
    /// should use `@AppStorage(...)` on the individual keys above so
    /// toggles propagate live.
    static var cueOptions: SpokenCues.Options {
        let defaults = UserDefaults.standard
        return SpokenCues.Options(
            punctuation: defaults.bool(forKey: cuePunctuationKey),
            numbers: defaults.bool(forKey: cueNumbersKey),
            times: defaults.bool(forKey: cueTimesKey),
            currency: defaults.bool(forKey: cueCurrencyKey),
            emojis: defaults.bool(forKey: cueEmojisKey),
            languages: dictationLanguages,
            primaryLanguage: primaryDictationLanguage
        )
    }
}
