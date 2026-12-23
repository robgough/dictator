# Dictator Meetings Changelog

User-facing changes to Dictator Meetings. Internal changes — refactors,
build/CI tweaks, website edits under `docs/`, dependency bumps with no
behaviour change — don't belong here. Style: a single sentence the user
could read without context.

At release time the workflow extracts the `## Unreleased` section, uses it
as the GitHub Release body and the Sparkle "What's new" panel inside the
app, then moves it under a `## v<version> — <date>` heading.

Inline markdown (bold, links, code) is not supported by the converter —
keep entries as plain bullet lines.

## Unreleased

- The on-device AI models load faster.
- Mentioning "open paren" or "close bracket" in the middle of a sentence no longer leaves a stray bracket: one without its partner stays as words, unless it is the first or last thing you say.
- Say "open brackets" and "close brackets" and what's between them is now bracketed, even if you pause around the words. Where English calls ( ) brackets, as in the UK, that's what you get; say "square brackets" for [ ]. Brackets you ask for are also kept when the formatting model would have dropped them.
- French spoken punctuation now also works when "fermez" or "ouvrez" is heard as "fermé" or "ouvré", and for "point de suspension" said in the singular.
- The Models tab now shows what each model can do: which speech models handle languages other than English, and which note-writing models can write meeting notes and keep other languages untranslated.
- A new Performance tab in Settings shows how fast your models really run on this Mac: per-call time, time to the first word and tokens a second for each kind of notes pass, time per call for cloud models, and how quickly meetings are transcribed and split by speaker. The figures are shared with Dictator on the same Mac, so both apps add to one set.

## v2026.10.0 — 2026-10-28

- The recording screen no longer runs off the edges of a narrower window, cutting off the sidebar, the Stop button and the transcript. The talk-share figures step aside when there isn't room.
- Record Meeting no longer freezes the app for up to a minute when your synced folder is in iCloud Drive with Optimise Mac Storage on. The meetings list loads in the background, and only meetings that have changed are read again, so files iCloud has offloaded aren't downloaded every time the app opens.
- A new app icon in the same family as Dictator's, built for the Liquid Glass look, with light, dark, tinted and clear versions.
- The menu bar shows a matching Dictator Meetings mark when no meeting is recording.
- With Apple Intelligence writing the notes, meetings that touch on sensitive-sounding subjects are refused far less often.
- A model download's progress bar no longer freezes when its state is refreshed mid-download.
- You can now choose NVIDIA's Nemotron 3 Diarization for telling speakers apart, in Settings → Models → Speaker separation. It is more accurate than the built-in engine, especially with several people on a call or people talking over each other, and tells apart up to eight voices on each side of the call. It is a 220 MB download. People Dictator Meetings already recognises by voice are still recognised after you switch.
- Parakeet Ultra is available as a transcription model and is the default for new installs: a more accurate retrain of Parakeet v3 with the same 25 languages and the same speed. It is a slightly larger download (615 MB rather than 475 MB) and needs no more memory than v3. If you already use Parakeet, your current model stays selected until you switch in Settings → Models.
- Transcription picks up the latest fixes to the Parakeet speech engine, including words that could be dropped or doubled where a long recording is stitched together from shorter pieces.
- You can choose which calendars Dictator Meetings reads. Settings → Meetings → Choose calendars lists each of your calendars by name; switch off any you don't want, and it's left out of Today's up next and never used to name a recording.
- Connect Calendar on the Today screen now works. The app was missing the permission it needs to ask for calendar access, so clicking it did nothing; it now shows the macOS prompt, and if access is off it offers a button straight to the right place in System Settings.
- The companion panel always opens where you can see it. It could reappear partly off the top of a screen, out of reach, after the displays changed or it grew; it's now kept inside the screen it's on, and comes back if a display is unplugged mid-call.
- Dictator Meetings no longer crashes a few minutes into a recording. The companion panel resized itself in a way that could send the window's layout round in circles until the app gave up; it now resizes calmly as its contents change.
- Dictator Meetings responds straight away when you click. Opening a meeting no longer loads its whole transcript and both audio recordings before the window can react — the audio opens when you first press play — and switching back to the window no longer re-reads every meeting before your click lands.
- Writing notes with a cloud model can no longer sit on "Rewriting notes…" indefinitely. A request that couldn't reach the service used to wait silently for up to 20 minutes; it now fails straight away and is retried. While notes are being written you can see which model is writing them and for how long, and Cancel stops it.
- Very long meetings get complete notes. The notes for each part of a long meeting were merged in one step, which could overflow a smaller model and cut the result short; they're now merged in stages when they don't fit, and the final merge has room to write notes for the whole meeting.
- Cloud models that think before they answer — GLM, Claude and OpenAI's reasoning models among them — can write meeting notes. A reply was capped at 4,096 tokens, their thinking counts against that, and they could run out before writing a word. Cloud replies now get 16,000 tokens, one that still runs out is retried with twice the room, and a model chosen from the list uses the limits the service reports for it.
- The meeting assistant is now a conversation. Ask in the Ask panel beside the notes and follow up without repeating yourself; answers come from the notes, your pad and the transcript, with times you can click to jump to that moment. Ask it to change the notes and it shows the change for you to apply. The conversation is saved with the meeting, and ⌘⌥A still asks by voice.
- API keys for cloud providers save again with "Sync keys with iCloud Keychain" switched on. That sync isn't available to this build, and every save was silently failing; keys are now kept in this Mac's Keychain, the setting says why it's unavailable, and the key field tells you it was saved.
- Choosing a model for OpenRouter, OpenAI or another compatible service no longer means typing its id: Choose… lists every model the service offers, searchable, with its context size and price.
- A companion panel floats beside the call while you record: the time and Stop, whether both sides are being heard, how the talking is split, your key points, the last few things the notes caught, and a field to jot something into your pad. Drag it wherever suits; turn it off in Settings.
- New Today screen: your next meeting from the calendar, with a button to record it the moment it starts, the meetings still waiting for notes, and the action items from all your notes, yours first. Ticking one off ticks it in that meeting's notes.
- The sidebar is now a library: All meetings, Needs notes (with a count), each kind of meeting, and the people you meet with. Choosing one lists those meetings beside the meeting you're reading, each marked with whether its notes are written.
- After a call, the Notes tab walks you through it: first who spoke, with the longest thing each person said and a button to hear it, then writing the notes, then sending them.
- The recording screen has been rearranged. The time, both audio levels, your share of the talking, the notes style and Stop now sit in one strip across the top, and the right-hand side shows one thing at a time — key points, the live transcript or the shared screen — at full height, instead of four cramped cards and a transcript that cut off mid-line.
- The audio meters while recording are the same live waveform Dictator uses when you dictate, instead of flat bars. Each side stays grey until it's actually heard, and quiet rooms now read as quiet rather than filling half the meter.
- The Notes tab now only ever holds the final notes. Until they're written it opens with a Write notes button at the top of the page, rather than a draft with the button somewhere below it. The rough notes from the call always have their own Live notes tab, and the Details panel just shows whether the notes have been written.
- Meeting recordings no longer lose their last moments. Audio was written to disk through the same queue that draws the window, and stopping a meeting deliberately discarded whatever was still waiting there — usually the end, which is where the decisions tend to be. Audio is now written the moment it arrives, and stopping waits for the last of it to land before closing the file.
- Two more models can write meeting notes: Qwen 3.5 9B and Gemma 4 12B. Gemma 4 E4B is still the recommended one — it remains the model the notes are tuned against.
- New language models to choose from for the on-device provider: Qwen 3.5 in 2B, 4B and 9B sizes, and Gemma 4 12B. Older models (Llama 3.2 and Qwen 2.5) are no longer offered, but one you're already using stays selected and stays listed.
- New Demo mode in Settings swaps your meetings, notes, transcripts and people for fictional stand-ins while you record a video or take a screenshot; it switches off when Dictator Meetings quits.

## v2026.9.1 — 2026-09-07

- The notes assistant now knows the current date and time when answering questions or drafting follow-ups.
- Renaming a meeting no longer occasionally renames a different meeting: a title you type is now always applied to the meeting you typed it into, even if you click straight to another meeting in the sidebar, and clicking away saves the new title instead of losing it.

## v2026.9.0 — 2026-09-06

- Fixed: the meetings list could come up empty on launch because the window scanned for meetings before the app had pointed storage at your synced folder. Existing meetings were never touched; they just weren't listed.
- Dictator Meetings has its own app icon: the two-people-and-a-voice symbol from its menu bar item, in Dictator's blue, so the two apps are easy to tell apart in the Dock and the app switcher.
- The AI instructions field in Settings → General is a full-width, left-aligned text field that grows as you type.
- First standalone release. Meetings moved out of Dictator into its own app; your recordings, notes and settings carry over automatically.

