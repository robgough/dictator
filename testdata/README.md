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
