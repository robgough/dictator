# Languages

Which languages Dictator transcribes, how well, and how we know. Measured
December 2026.

## What's supported

| | Parakeet (Mac default, iPhone, iPad*) | Whisper Large v3 Turbo (Mac only) |
|---|---|---|
| **Best results** | English, German, Spanish, French, Italian, Portuguese, Russian, Ukrainian | the same |
| **Supported** | Dutch, Polish, Czech, Slovak, Croatian, Romanian, Bulgarian, Finnish | the same, plus Norwegian, Catalan, Turkish, Indonesian, Malay, Vietnamese, Japanese, Korean |
| **Results vary** | Swedish, Danish, Hungarian, Slovenian, Greek | the same, plus Arabic, Chinese, Thai, Hebrew, Hindi |
| **Total** | 21 | 34 |

\* On iPhone and iPad, Finnish and Romanian are under "Results vary", because the
model suggested there makes more mistakes in them.

- **Best results**: as accurate as English, about 1 word in 20 wrong or better.
- **Supported**: about 1 word in 10 to 15 wrong in our test.
- **Results vary**: more mistakes, and it depends more on your accent and how
  you speak. Worth trying, which is why these are offered.

Parakeet's makers list 25 European languages: these 21, plus Estonian, Latvian,
Lithuanian and Maltese, which we haven't tested and so don't list. Norwegian and
Catalan aren't among the 25. We tried them anyway and they came back mostly
wrong, with Norwegian written as Swedish. Whisper's makers list about 100
languages; we list the ones we tested.

The app itself is in English.

## Results

Word error rate: of the words spoken, the percentage that came out wrong,
missing or added. Lower is better. 50 recordings per language, engine left to
work out the language itself.

| Language | Parakeet Ultra | Parakeet v3 | Whisper Turbo |
|---|---|---|---|
| Italian | 2.2 | 2.4 | |
| Spanish | 2.7 | 3.3 | |
| German | 3.4 | 5.2 | 4.2 |
| Portuguese | 4.0 | 4.8 | |
| English | 4.7 | 4.8 | 4.7 |
| French | 4.9 | 5.0 | 7.3 |
| Ukrainian | 5.0 | 6.5 | |
| Russian | 5.1 | 6.5 | |
| Slovak | 6.8 | 10.8 | |
| Dutch | 7.3 | 8.1 | |
| Polish | 7.5 | 9.3 | |
| Czech | 9.0 | 11.1 | |
| Finnish | 9.3 | 13.7 | |
| Bulgarian | 9.5 | 10.5 | |
| Croatian | 9.8 | 12.0 | |
| Romanian | 10.5 | 15.4 | |
| Hungarian | 12.8 | 19.0 | 15.4 |
| Swedish | 13.9 | 16.6 | 10.1 |
| Danish | 15.7 | 18.5 | 14.6 |
| Slovenian | 19.7 | 26.3 | 24.6 |
| Greek | 32.2 | 37.1 | 12.7 |
| Norwegian | not offered (63.9) | not offered (65.6) | 10.4 |
| Catalan | not offered (70.3) | not offered (80.8) | 7.1 |
| Turkish | | | 6.5 |
| Malay | | | 7.1 |
| Indonesian | | | 8.5 |
| Vietnamese | | | 9.9 |
| Arabic | | | 17.0 |
| Hebrew | | | 37.6 |
| Hindi | | | 48.4 |

Scored by character, because these aren't written with spaces between words
(or, for Korean, not consistently):

| Language | Whisper Turbo |
|---|---|
| Korean | 6.9 |
| Japanese | 9.0 |
| Thai | 16.3 |
| Chinese | 17.1 |

A blank means we didn't run that combination, or that Parakeet doesn't do the
language. The full tables, with other engines and with the language set by hand,
are in [testdata/fleurs/results-2026-12.md](testdata/fleurs/results-2026-12.md).

Things the numbers don't show:

- The groups use Parakeet Ultra's numbers on the Mac and v3's on iPhone and iPad,
  which suggest v3 (or the English-only v2). v3 makes more mistakes, most of all
  in Finnish, Romanian, Hungarian and Slovenian. Ultra is an option there, as a
  larger download, but the groups stay the same if you choose it.
- Greek is hard for Parakeet because it can't write ς, the form of "s" that ends
  many Greek words.
- Whisper Turbo was 10 to 15 times slower than Parakeet, and has no live preview.
- Whisper sometimes adds a closing phrase nobody said. It did on 20 of 50
  Chinese and Japanese recordings ("谢谢", "はい").

## Which models Dictator suggests (Mac)

**Speech.** Parakeet Ultra, unless you pick a language it can't hear, or Greek;
then Whisper Turbo. Swedish also scores better on Whisper (and Danish about the same), but
not by enough to give up the speed and live preview.

**Formatting** (the optional tidy-up by a language model). In our tests Apple's
built-in model turned 9 to 13 of 46 short German, French, Spanish, Italian and
Portuguese dictations into English. Dictator spots nearly all of these and pastes
your own words instead, so what you lose is the formatting. Qwen 3.5 4B did it to
none of the 46. So:

| Your Mac | English only | Any other language |
|---|---|---|
| 8 GB | Apple's model, or none | Apple's model, or none |
| 16 GB | Apple's model, or Qwen 3.5 2B | Qwen 3.5 4B |
| 24 GB | Apple's model, or Qwen 3.5 4B | Qwen 3.5 4B |
| 32 GB or more | Apple's model, or Qwen 3.5 9B | Qwen 3.5 9B |

"Or" is for Macs without Apple Intelligence. Formatting hasn't been tested in
Norwegian or the languages only Whisper hears, and only lightly in Catalan.

Formatting doesn't rescue a poor transcript: it moved the error rate by about one
point either way. Greek swung more: one model took three points off, others
helped little or made it slightly worse.

## Spoken punctuation

You can say punctuation in English and 22 other languages: every Parakeet
language above, plus Norwegian and Catalan. "Komma", "virgule", "przecinek".

- Most phrases were checked with synthesised voices run through Parakeet. The
  Danish, Norwegian and Catalan voices came out too garbled to use, so those
  three are written but untested.
- German and French were also checked with recordings of native speakers.
- Some of these words are ordinary words too: Dutch "punt" is a full stop and a
  point. For those, the formatting model decides from the sentence. Of 13 real
  stops, Qwen 3.5 4B and 9B converted 9 to 13, and Apple's model 10 to 12. Of 13
  ordinary uses, the Qwen models got at most one wrong and Apple's two or three.

**Spelling a word to correct it** is less dependable outside English. With native
German speakers it was exact about half the time, and Ä, Ü and ß never came
through.

## How it was tested

**Recordings.** [FLEURS](https://huggingface.co/datasets/google/fleurs), a public
set from Google of people reading sentences aloud, about 12 seconds each. We used
the first 50 usable recordings per language from its test set. It's licensed CC
BY 4.0. For punctuation and spelling, 972 single-word recordings by native
speakers from Lingua Libre and Wiktionary
([credits](testdata/lingualibre/CREDITS.md)).

**Scoring.** Capitals and punctuation are ignored and digits spelled out, so
"5" and "five" count as the same word. The same scorer is used for every engine.

**What the app does.** Engines ran at the versions the app ships. Whisper's
automatic language detection was also run through the app's own transcription
code: 36 recordings in 12 languages, one after another, all returned in the
language spoken.

**What this can't tell you.**

- People reading aloud in a quiet room are easier to transcribe than someone
  thinking out loud next to a coffee machine. Expect more mistakes in real use.
- 50 recordings is enough to separate good from poor, not to rank languages a
  point or two apart.
- We don't speak most of these languages. If yours is in the wrong group, please
  [open an issue](https://github.com/robgough/dictator/issues).

## Running it again

The recordings aren't in this repository, but the exact list of files, their
checksums and the scripts that fetch them are. See
[testdata/README.md](testdata/README.md).

When results change, update `LanguageSupport.swift` (the groups the apps show),
`SetupRecommendation.swift` (the suggestions) and this page together.
