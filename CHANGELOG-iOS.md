# iOS Changelog

User-facing changes to Dictator for iOS. Internal changes — refactors,
build tweaks, dependency bumps that don't change behaviour — don't belong
here. Style: a single sentence the user could read without context.

At release time the workflow extracts the `## Unreleased` section, uses it
as the App Store "What's New in This Version" copy, then moves it under
a `## v<version> — <date>` heading.

iOS uses the same YYYY.MM.N version scheme as the macOS app and the
website — year.month.count-of-releases-this-month — so the matching
release-tag conventions stay legible across platforms.

Inline markdown (bold, links, code) is not supported by the App Store
listing — keep entries as plain bullet lines.

## Unreleased

- Mentioning "open paren" or "close bracket" in the middle of a sentence no longer leaves a stray bracket: one without its partner stays as words, unless it is the first or last thing you say.
- Say "open brackets" and "close brackets" and what's between them is now bracketed, even if you pause around the words. Where English calls ( ) brackets, as in the UK, that's what you get; say "square brackets" for [ ]. Brackets you ask for are also kept when the formatting model would have dropped them.
- Choosing your languages now groups them by how well Parakeet hears them, with flags and each language's own name, and asks which one you mostly use when you pick more than one, so short dictations get that language's spoken punctuation. Norwegian and Catalan are no longer offered, as Parakeet writes them as another language; if you'd chosen one it stays chosen.
- French spoken punctuation now also works when "fermez" or "ouvrez" is heard as "fermé" or "ouvré", and for "point de suspension" said in the singular.
- Spanish and Italian dictation no longer turns "punto" or "coma" into punctuation when you meant the word (un buen punto, a che punto siamo, que el niño coma), and French keeps "point" in phrases like "point d'accord".
- Spoken punctuation now works in most of the European languages Dictator transcribes, not just English: say "Klammer auf", "virgule" or "przecinek" and get the mark. With Tidy on, words that are also ordinary words, like Dutch "punt" or Polish "kropka", are judged from the sentence, so "een goed punt" keeps its point.
- Tell Dictator which languages you dictate in, during setup or in Settings → Languages, so spoken punctuation follows the right one and the right speech model is suggested.
- With the Dictator keyboard, select a misheard word and spell it out, like "K-E-R-R-I-G-A-N", and the word is replaced, keeping its capitals; anywhere else, start with "spell".
- Tidy no longer hands back a non-English dictation translated into English; when Apple's model does that, you get your words as you said them.
- Saying "open paren" or "open quote" no longer leaves a space inside the brackets or quotes.
- Stats now shows how fast this device transcribes, how long Tidy and Assist take, and how long a dictation takes from stopping to the text being ready, as typical and slow-case figures. With a shared folder connected, the figures also appear in Dictator's Settings → Usage on your Mac.

## v2026.10.0 — 2026-10-28

- The Dictator keyboard is now two short rows that leave far more of the screen to your app: Undo, Paste, Assist and the mic on top, space, return and delete below. While you talk the mic becomes the same red or violet pill as the app, a small dot shows when the mic is ready, and on iPad or the open iPhone Duo it sits as a centred band.
- Dictator now runs on iPad, including split view, Slide Over and floating windows, and works in any orientation on iPhone and iPad. Dictate, Scratchpad and Journal are the three tabs, with History a button on Dictate and Settings a gear at the top of every tab.
- On a wide screen, like iPad or the open iPhone Duo, History sits in a column beside Dictate and the Journal's calendar and search sit beside the day you're reading; a partly folded Duo keeps everything clear of the fold.
- The Dictate screen has one record button: tap or hold the mic to talk, and while recording it becomes a pill you tap to send, with a cancel button beside it. With text on screen, Copy and Assist sit right next to the mic, and Assist has a new icon.
- Scratchpad and Journal now use the same record button as Dictate, so the mic looks and works the same on every tab, and the model's status is a small dot at the top of Dictate, leaving more room for your text.
- On iPhone, the Scratchpad and Journal controls sit just above the tab bar, and when you scroll they shrink to fit on one row beside the tab button, leaving more of the screen for your note.
- Recording, the record button's changes and the level meter are smoother, up to 120 frames a second on ProMotion screens, and unfolding the iPhone Duo or turning an iPad now slides the side column in and out smoothly instead of jumping. Folding the Duo part way, or opening it flat again, now moves the columns smoothly around the fold too.
- The Dictate screen's keyboard button has moved to the top bar, where it sits on the Scratchpad too.
- A new app icon, built for the Liquid Glass look, with light, dark, tinted and clear versions, plus a matching launch screen.
- The keyboard now fits dictated text to what's already in the field: a space where it would run into the previous word, a lower-case start mid-sentence, and a full stop on the previous dictation when a new sentence follows it.
- When the keyboard has to open Dictator to start a recording, Dictator now shows how to get back to the app you were in, where you can keep talking and tap Stop.
- Apple Intelligence cleanup and Assist refuse ordinary dictation far less often. They now use Apple's setting for rewriting text you've given it, rather than its stricter chat filter.
- Journal has its own tab. Tap the mic to add to today's entry, or write one by hand (with the mic and Reword there too) and add photos from the camera or your library, browse a calendar of earlier days, search everything you have written, and edit or delete entries. Entries go into the same Markdown files as the Mac's journal when you use a shared folder.
- Vocabulary rules can now match exactly, by sound, or by pattern, as on the Mac, and can be reordered. New rules go to the top of the list.
- The tab bar is now Dictation, Journal, Scratchpad, History and Settings. Vocabulary has moved into Settings.
- The keyboard's Assist now works on highlighted text, so there's no need to copy it first. Copying still works when nothing is highlighted.
- Anything that's transcribing or rewording can now be cancelled with a tap: the Dictation bar, the Scratchpad, the Journal and its entry form, and the keyboard.
- Recordings where nothing was said no longer sit on "Transcribing…" while Apple Intelligence tidies up an empty transcript.
- The Dictation tab's two big round buttons are now one bar, split between Dictate and Assist, and Copy has moved to the top bar.
- The Scratchpad's mic, Reword, space, return and delete now share one row above the tab bar, and tuck in beside it when it shrinks as you scroll.
- Dictating no longer stops when you leave Dictator or lock your phone. The recording carries on, a Live Activity on the Lock Screen and in the Dynamic Island shows it's listening, and Stop there finishes it and copies the text.
- The Dictator keyboard can dictate without leaving the app you're in. After your first dictation from the keyboard, Dictator keeps the microphone ready in the background for a while (15 minutes by default, set in Settings). While it's ready, Dictate and Assist record right there, with a level meter and a Stop button, and the text goes straight into the field. The orange microphone indicator and a Live Activity stay on for as long as the microphone is ready, with a button to turn it off.
- When the keyboard does open Dictator to start a dictation, the text is now typed into the field you came from when you switch back, instead of only being copied to the clipboard.
- The screen no longer dims or locks while you're dictating.

## Experimental — not currently shipping

- Tidying and Assist can use Apple's larger Private Cloud Compute model, on by default with a switch in Settings, falling back to the on-device model when it can't be reached. Waiting on Apple to grant the Private Cloud Compute entitlement.

- History calls the unedited version of a dictation "Transcript" instead of "raw", matching the Mac app.

- Parakeet Ultra is available as a transcription model, in Settings or when you first download a model: a more accurate retrain of the multilingual model with the same languages. It is a larger download, about 615 MB rather than 460 MB.
- Transcription picks up the latest fixes to the Parakeet speech engine, including words that could be dropped or doubled where a long recording is stitched together from shorter pieces.
- "Double" and "triple" now work in a number read out loud: "my number is double seven three four" becomes 7734. On its own, "press double seven" is left exactly as said — it only expands inside something long enough to be a number.
- Numbers said the short way are no longer half-converted. "Three sixty one" was coming out as "three 61", which is wrong however you read it. The whole phrase is now left for the language model, which can tell a price from a quantity from a time.
- Numbers read out digit by digit are now judged from the sentence rather than by counting words. "The code is six nine six zero" becomes 6960 and "call me on oh seven nine one two" becomes 07912, while "four five seconds" and "two three days" stay as you said them. In Quick mode, which runs no language model, only unmistakable runs of four or more are joined.
- Saying a couple of numbers in a row no longer glues them together. "Four five seconds" was becoming "45 seconds". Digits read out one at a time still join up, but it now takes four or more — the length of a real phone number, card number or PIN — because a short run is almost always just speech.
- Numbers read out the British way now work: "oh seven nine one two" becomes 07912. "Oh" only counts as a zero inside a run that already looks like a number, so "oh dear" and "Oh, four five seconds" are left alone.
- Saying the name of a punctuation mark no longer types the mark. "If there's a question mark" stayed as those words instead of turning into "if there's a?", and the same goes for an em dash, an at sign, a full stop and the rest — an "a", "an" or "the" in front of the phrase now means you're talking about the mark, not asking for one.
- Dictionary rules that match by sound, or by pattern, now work here too. Create them on the Mac; they arrive through your synced folder and apply to iPhone dictation like any other rule.
- Phone codes and negative numbers spoken as "plus 44" or "minus 3" now come out as "+44" and "-3", which they never actually did before.
- Dictation now writes multiplier notation tightly: say "ten x" or "ten X" and you get "10x", "two point five x" becomes "2.5x", and so on.
- Everyday phrases like "four times a day" or "three to four times" stay as words instead of turning into "4 times a day".
- New bottom tab bar — Dictation, Scratchpad, History, Vocabulary, and Settings each get their own tab, with the iOS 26 Liquid Glass look throughout.
- Dictation screen: the Copy to Clipboard button is now a blue-tinted translucent glass capsule, and the mic, assist, and copy buttons are a little smaller so the screen feels less cramped.
- Dictation screen: the "can make mistakes" note moved out of the button area and now shows as an amber warning near the bottom of the empty transcript box, keeping the controls uncluttered.
- Added a Scratchpad: a quick notes tab that syncs with the Scratchpad on your Mac when you connect a shared folder, so notes you jot on your phone show up on your Mac and vice versa. Dictate into a note with the mic (it inserts at the cursor, replaces selected text, or adds to the end), reword selected text — or the whole note — with the assistant button, or tap the keyboard button to type. Quick space, return, and delete keys let you tidy a note without the full keyboard, and an undo button (which becomes redo) reverses a dictation or reword.
- History and Vocabulary are now top-level tabs instead of being tucked inside Settings.
- The Dictator keyboard now uses the iOS 26 Liquid Glass look.

## v2026.6.0 — 2026-06-04

- Fixed the Parakeet v3 (multilingual) model download always failing at the end with "model layout looks incomplete" — the downloader was looking for the speech model under an old name and never fetched it. If you were stuck on this error, tap Try again after updating: your previous progress is kept and only the missing piece is downloaded.

## v2026.5.2 — 2026-06-01

- The Dictator keyboard now works as a basic typing keyboard (letters, numbers, and symbols) even when you haven't given it Full Access — instead of showing buttons that can't do anything without it. A slim banner reminds you to turn on Full Access in Settings for dictation, since the keyboard can't reach the microphone on its own. With Full Access on, the Dictate/Assist keyboard is unchanged.
- If you've turned down microphone access, the reminder screen now has an Open Settings button that jumps straight to Dictator's settings, with clearer wording.
- Dictation now records only while Dictator is open. If you switch to another app or lock your phone mid-recording, Dictator finishes transcribing what you've said so far and copies it to the clipboard, ready to paste, instead of the recording carrying on invisibly in the background.
- Dictate and Assist on the main screen now do two things: tap them to toggle recording on, tap them again to stop, OR hold them down for push-to-talk — release stops the recording. Anything shorter than ~0.35 seconds reads as a tap; anything longer reads as a hold. Lets you choose whichever feels right for the moment without changing a setting.
- The Dictator keyboard's Paste row now reads as part of the same family of buttons as the rest of the keys — both the Paste button and the clipboard preview share the same rounded-rectangle shape and height. The preview is also always visible: it shows your last Dictator transcript when that's still on the clipboard, "Content from another app" when something pasteable is there but Dictator can't peek at it without triggering the iOS "Pasted from X" toast, and "Nothing on the clipboard" when there's nothing to paste.
- Assist now hides itself on iPhones that can't run Apple Intelligence (anything older than iPhone 15 Pro). The purple Assist button is gone from the main screen and the Dictator keyboard on those devices, leaving a single full-width Dictate button, and Settings now has an "Assist not available" note that says what's needed. If you have a supported iPhone but Apple Intelligence is turned off, Settings tells you that too and points you to where to turn it on.
- The first-launch walkthrough now has a dedicated step to choose your language model before the download starts — Parakeet English-only (recommended when your phone's language is English, slightly tighter accuracy because the model isn't splitting capacity across other languages) or Parakeet multilingual (covers English plus French, German, Spanish, Italian, Dutch, and other European languages). Both are around 460 MB. The locale-recommended option appears first with a "Recommended" tag, and your choice survives a kill-and-relaunch mid-onboarding so an interrupted download doesn't bounce you back to the picker. After you've picked, the step shows which model you chose and stays tappable so you can swap up to the moment the download starts — once bytes start landing the choice locks in, and from then on you change it in Settings.
- The first-launch model download no longer stops when you switch to another app or lock the phone — it keeps running in the background and resumes from where it left off if your connection drops or you relaunch Dictator. The progress bar now shows megabytes downloaded, total size, and current transfer rate, with Pause and Cancel buttons if you want to step in, and a clear "you can leave the app" message under the bar. The same rich progress view now also appears directly on the first-launch walkthrough's Download model step, and the cellular-data confirmation alert is wired through the walkthrough — tapping Download on cellular no longer looked like it did nothing. The walkthrough's download step now has an explicit "Start download" button right on the card instead of starting silently when you tapped the row.
- Assist on the Dictator keyboard now works off your clipboard. Copy the text you want to transform first (long-press → Copy, like normal), then tap Assist — Dictator opens with that text and you speak your instruction. The button shows "Copy first" with a clipboard icon and stays disabled until you've copied something. iOS limits keyboard extensions to seeing only a sliding window of the host app's text, so the old "use your selection directly" path was silently dropping the middle of long selections in Mail and other rich-text fields; the clipboard route is the only one that works the same everywhere.
- Replaced the Dictator keyboard's auto-paste with a simpler clipboard handoff. Every successful transcription / assist in the Dictator app now copies the result straight to your system clipboard, and the keyboard has a new always-on Paste chip you tap when you're ready to drop it into your field. Position your cursor or select text first if you want the paste to replace something specific. The Paste chip also shows a short preview and word count of what's about to land, so you can confirm before tapping.
- Dropped the "Send to keyboard" button and the in-app keyboard-mode banner — the auto-copy + always-on Paste handles the handoff, so there's no separate mode for the app to enter. Tapping Dictate or Assist on the keyboard still opens the app and auto-starts recording; leave like any in-app session when you're done.
- Tapping the transcript field no longer summons your keyboard — selection, cursor positioning, and the long-press magnifier all still work. A new keyboard button at the bottom of the transcript card brings up the system keyboard when you actually need to type. Stops Dictator's own keyboard from briefly popping up inside Dictator, and keeps the field tappable for selection without disappearing half the screen behind a keyboard.
- The recording row now shows a live waveform next to the model status chip while you're talking, matching the menu-bar HUD on the Mac.
- Dictating multiple times now builds the transcript up instead of replacing it — each press appends to what's already there, so you can capture a thought in a few passes without losing the earlier ones. A new floating Clear button on the left of the transcript card is the explicit way to start fresh; the Undo button has moved to the right of the card to mirror it.
- Dictation now lands at your cursor or replaces the text you have selected, turning the transcript field into a mini editor for fixing typos by voice.
- Using the Dictator keyboard, dictation no longer auto-sends back as soon as the first transcription finishes. You can dictate more, edit by voice or keyboard, run Assist again, and then tap a new Send to keyboard button when you're ready — the transcript flies back when you switch to your original app. Tapping Send flips the button to a green Sent confirmation with a short hint to switch back to your app, in place of the old modal popup.
- Tapping Dictate from the Dictator keyboard now clears whatever was already in the transcript so you can start fresh. Undo brings it back if you tapped the keyboard's mic by mistake.
- Tapping Assist from the Dictator keyboard with nothing selected now operates on the entire text field, not just the bit before your cursor — so a tweak applied mid-paragraph rewrites the whole thing instead of stranding the trailing text.
- Model download now warns you first if you're on cellular data so a 460 MB download doesn't blindside your monthly cap.
- New first-launch walkthrough that takes you through microphone access, downloading the speech model, installing the Dictator keyboard, and enabling Full Access in one place.
- About screen now credits NVIDIA's Parakeet TDT model alongside the FluidAudio library that runs it.
- About screen now shows a Your usage section with two colour-coded cards: Dictation (transcriptions, average words per transcription, words spoken, words delivered) and Assistant (turns, average words per instruction, instruction words, reply words), counted on-device.
- A third Local LLM card shows approximate total tokens the on-device foundation model has generated across cleanup and assistant turns, with input/output breakdown.
- When more than one device is contributing to a shared stats folder, the LLM card splits into a side-by-side of this device vs. all devices.
- Stats move out of the About screen into their own Settings → Stats page.
- Stats footer now reports the actual number of devices contributing to your totals when more than one is sharing the folder.
- New Settings → Shared folder option. Pick a folder in iCloud Drive (typically iCloud Drive › Documents › Dictator on a Mac with Desktop & Documents syncing on) to share your custom vocabulary and usage stats with the Mac app or another iPhone signed into the same iCloud account. Dictation history and assistant conversations stay on this device only.
- Vocabulary editor moves into its own pushed page from Settings, with an entry-count badge on the link, so the Settings screen stops scrolling past the substitution toggles.
- Spoken-cue toggles (Punctuation, Numbers, Clock times, Currency, Emoji names) move to their own Substitutions page reached from Settings.
