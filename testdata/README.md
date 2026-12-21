# Test data

Speech test sets for measuring the transcription engines and the text passes
on real recordings. Only the recipes live here: each folder has a manifest
naming every file, its source, licence and sha1, and a script that downloads
exactly those files. The audio itself is never committed — fetch it into
`testdata/audio/` (gitignored) or any folder you like.

The harnesses that use this data live in `scratch/` (gitignored) and are
described in CLAUDE.md's "What's in scratch/" section.

## fleurs/

50 utterances per language from the Google FLEURS test split, in the 23
dictation languages (English plus the 22 with spoken-punctuation tables).
Plus 11 languages only Whisper offers (tr, ar, he, hi, ja, ko, zh, vi, th, id,
ms), all from google/fleurs at the pinned revision, scored by CER for zh, ja,
ko and th.
Read speech, about 12 s per clip. Licence: CC BY 4.0, Google
(https://huggingface.co/datasets/google/fleurs); 21 of the languages come
from FluidInference/fleurs, a per-file re-host of the same test split, and
Norwegian and Catalan from google/fleurs itself. Both are pinned to a
revision in `manifest.json`.

    python3 -I testdata/fleurs/fetch_testdata.py testdata/fleurs/manifest.json testdata/audio/fleurs [de_de,fr_fr,...]

Writes `<target>/<lang>/<id>.wav` plus `<lang>.trans.txt` (the reference
transcripts), skips files whose sha1 already matches and exits 1 on any
mismatch. `make_manifest.py` is how the manifest was built.

`results-2026-12.md` is the December 2026 baseline: Parakeet Ultra and v3,
Cohere Transcribe Nano, Nemotron Unified and Canary, with and without a
language hint, scored by `scratch/multilingual-asr-check`.

## Native speakers (Lingua Libre / Wiktionary on Commons)

972 single-word recordings from 102 named speakers: letter names, spoken
punctuation words and ordinary words in German and French (all letters),
with partial Spanish, Italian and Portuguese. `tools/build.py` splices them
(fixed seed) into spellings and cue sentences described by `clips/clips.json`.
Licences per file in `manifest.json`; names in `CREDITS.md`. Mostly CC BY-SA,
so spliced clips are share-alike too. Neither the audio nor the clips are
committed.

    python3 -I testdata/lingualibre/tools/fetch.py testdata/lingualibre/manifest.json testdata/lingualibre/raw
    python3 -I testdata/lingualibre/tools/build.py testdata/lingualibre/raw testdata/lingualibre/clips

The fetch uses Commons' MP3/Ogg transcodes, because upload.wikimedia.org
throttles anonymous downloads of originals; a file Wikimedia re-transcodes
reports RETRANSCODED (`ACCEPT_RETRANSCODED=1` keeps it, `ORIGINALS=1` fetches
originals slowly). The scoring harness is scratch/native-speech-check.
