"""Deterministically build the spliced test clips from downloaded recordings.

    python3 -I tools/build.py [raw-dir] [out-dir] [lang ...]

Needs ffmpeg (decode only). Writes, per language:
  <out>/<lang>/<clip-id>.raw   float32 little-endian, 16 kHz mono (Bench RAWFILES)
  <out>/clips.json             every clip: kind, expected text/word/marks,
                               the source files (sha1 + speaker) and each gap.
Each source recording is trimmed of leading/trailing silence and peak-
normalised before splicing, so the gaps are the ones recorded here. Gap
lengths come from random.Random(SEED), so the same downloads always give the
same clips. Spliced single words are not continuous speech: no coarticulation,
no sentence prosody.
"""
import array, collections, json, math, os, random, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")
SEED = 20261221
SR = 16000
raw_dir = sys.argv[1] if len(sys.argv) > 1 else os.path.join(ROOT, "raw")
out_dir = sys.argv[2] if len(sys.argv) > 2 else os.path.join(ROOT, "clips")
only = set(sys.argv[3:])

# Invented words to spell (no language model can "know" them), plus the
# words scratch/german-spelling-check used with `say` voices.
SPELL_WORDS = {
    "de": ["BUCH", "DIXBERG", "HASSKAMP", "JÖRGSEN", "KEZMAYER", "LÜTZOW", "PFAFFINGER", "QUANDT",
           "VOLKWIN", "ÄBELWYN", "GRÜNDLAK", "VEXOLDT", "JAPPERT", "NOWIZKY", "SCHÖLMIG", "FRIEDVAX",
           "BLUMKE", "HYTTERS", "ZORMACK", "WEIßOP"],
    "fr": ["BUCH", "DIXBERG", "KEZMAYER", "QUANDT", "VOLKWIN", "GRANDLAK", "VEXOLDT", "JAPPERT",
           "NOWIZKY", "FRIEDVAX", "BLUMKE", "HYTTERS", "ZORMACK", "PELISSOU", "TRAVOGUE"],
    "es": ["BUCH", "DIXBERG", "KEZMAYER", "QUANDT", "VOLKWIN", "GRANDLAK", "VEXOLDT", "JAPPERT",
           "NOWIZKY", "FRIEDVAX", "BLUMKE", "HYTTERS", "ZORMACK", "PELISSOU", "TRAVOGUE"],
    "it": ["BUCH", "DIXBERG", "KEZMAYER", "QUANDT", "VOLKWIN", "GRANDLAK", "VEXOLDT", "JAPPERT",
           "NOWIZKY", "FRIEDVAX", "BLUMKE", "HYTTERS", "ZORMACK", "PELISSOU", "TRAVOGUE"],
    "pt": ["BUCH", "DIXBERG", "KEZMAYER", "QUANDT", "VOLKWIN", "GRANDLAK", "VEXOLDT", "JAPPERT",
           "NOWIZKY", "FRIEDVAX", "BLUMKE", "HYTTERS", "ZORMACK", "PELISSOU", "TRAVOGUE"],
}

# (spoken tokens, mark the cue tables should produce). Tokens are manifest
# tokens: one recording each. Multi-word cues are spliced from separate words
# unless the language has the whole phrase as one recording.
CUES = {
    "de": [(["Komma"], ","), (["Punkt"], "."), (["Fragezeichen"], "?"), (["Ausrufezeichen"], "!"),
           (["Doppelpunkt"], ":"), (["Semikolon"], ";"), (["Strichpunkt"], ";"),
           (["Klammer", "auf"], "("), (["Klammer", "zu"], ")"),
           (["Anführungszeichen", "unten"], "\u201E"), (["Anführungszeichen", "oben"], "\u201C"),
           (["neue", "Zeile"], "\n"), (["neuer", "Absatz"], "\n\n"), (["Zeilenumbruch"], "\n"),
           (["Bindestrich"], "-"), (["Schrägstrich"], "/"), (["Gedankenstrich"], "\u2013"),
           (["Auslassungspunkte"], "\u2026")],
    "fr": [(["virgule"], ","), (["point"], "."), (["point d’interrogation"], "?"),
           (["point d’exclamation"], "!"), (["deux-points"], ":"), (["point-virgule"], ";"),
           (["ouvrez", "parenthèse"], "("), (["fermez", "parenthèse"], ")"),
           (["ouvrez", "guillemets"], "\u00AB"), (["fermez", "guillemets"], "\u00BB"),
           (["à la ligne"], "\n"), (["nouveau paragraphe"], "\n\n"), (["nouveau", "paragraphe"], "\n\n"),
           (["tiret"], "\u2013"), (["points de suspension"], "\u2026")],
    "es": [(["coma"], ","), (["punto"], "."), (["punto y coma"], ";"), (["dos puntos"], ":"),
           (["abre", "paréntesis"], "("), (["cierra", "paréntesis"], ")"),
           (["abre", "comillas"], "\u201C"), (["cierra", "comillas"], "\u201D"),
           (["signo", "de", "interrogación"], "?"), (["signo", "de", "exclamación"], "!"),
           (["nueva", "línea"], "\n"), (["nuevo", "párrafo"], "\n\n"), (["punto y aparte"], ".\n\n"),
           (["puntos suspensivos"], "\u2026"), (["punto final"], ".")],
    "it": [(["virgola"], ","), (["punto"], "."), (["punto interrogativo"], "?"), (["punto esclamativo"], "!"),
           (["due punti"], ":"), (["punto e virgola"], ";"), (["apri", "parentesi"], "("),
           (["chiudi", "parentesi"], ")"), (["apri", "virgolette"], "\u201C"), (["chiudi", "virgolette"], "\u201D"),
           (["a capo"], "\n"), (["nuovo", "paragrafo"], "\n\n"), (["trattino"], "-"), (["puntini"], "\u2026")],
    "pt": [(["vírgula"], ","), (["ponto"], "."), (["ponto de interrogação"], "?"), (["ponto de exclamação"], "!"),
           (["dois pontos"], ":"), (["ponto e vírgula"], ";"), (["abre", "parênteses"], "("),
           (["fecha", "parênteses"], ")"), (["abre", "aspas"], "\u201C"), (["fecha", "aspas"], "\u201D"),
           (["nova", "linha"], "\n"), (["novo", "parágrafo"], "\n\n"), (["reticências"], "\u2026"),
           (["hífen"], "-"), (["ponto final"], ".")],
}
TERMINAL = {".", "?", "!", "\u2026", ".\n\n"}


def decode(path):
    pcm = subprocess.run(["ffmpeg", "-v", "error", "-i", path, "-ac", "1", "-ar", str(SR), "-f", "f32le", "-"],
                         check=True, capture_output=True).stdout
    a = array.array("f"); a.frombytes(pcm)
    return a


def trim_norm(a):
    """Cut leading/trailing silence (35 dB under the loudest 10 ms frame), keep
    40 ms either side, scale the peak to 0.5."""
    hop = SR // 100
    rms = [math.sqrt(sum(x * x for x in a[i:i + hop]) / max(1, len(a[i:i + hop]))) for i in range(0, len(a), hop)]
    if not rms or max(rms) == 0:
        return a
    th = max(rms) * 10 ** (-35 / 20)
    on = [i for i, r in enumerate(rms) if r > th]
    s = max(0, on[0] * hop - SR * 40 // 1000)
    e = min(len(a), (on[-1] + 1) * hop + SR * 40 // 1000)
    seg = a[s:e]
    peak = max(abs(x) for x in seg) or 1.0
    return array.array("f", (x * 0.5 / peak for x in seg))


def main():
    manifest = json.load(open(os.path.join(ROOT, "manifest.json")))["files"]
    cache = {}

    def seg(f):
        if f["sha1"] not in cache:
            # The MP3 transcodes fetch.py gets by default; ORIGINALS=1 for the uploads.
            if os.environ.get("ORIGINALS"):
                p = os.path.join(raw_dir, f["sha1"] + os.path.splitext(f["title"])[1].lower())
            else:
                ext = ".tc.ogg" if f.get("derivative_url", "").endswith(".ogg") else ".mp3"
                p = os.path.join(raw_dir, f["sha1"] + ext)
            cache[f["sha1"]] = trim_norm(decode(p)) if os.path.exists(p) else None
        return cache[f["sha1"]]

    clips = []
    for lang in sorted({f["lang"] for f in manifest}):
        if only and lang not in only:
            continue
        rng = random.Random(f"{SEED}-{lang}")
        os.makedirs(os.path.join(out_dir, lang), exist_ok=True)
        for old_clip in os.listdir(os.path.join(out_dir, lang)):   # no stale clips
            if old_clip.endswith(".raw"):
                os.remove(os.path.join(out_dir, lang, old_clip))
        # "exclude" marks a recording that doesn't say what its title says.
        have = [f for f in manifest if f["lang"] == lang and not f.get("exclude") and seg(f) is not None]
        by_tok = collections.defaultdict(list)
        for f in have:
            by_tok[(f["kind"], f["token"])].append(f)

        def write(cid, parts, meta):
            """parts: list of (file, gap-after-ms)."""
            pad = array.array("f", [0.0]) * (SR * 300 // 1000)
            out = array.array("f", pad)
            srcs = []
            for f, gap in parts:
                out += seg(f)
                out += array.array("f", [0.0]) * (SR * gap // 1000)
                srcs.append({"sha1": f["sha1"], "title": f["title"], "speaker": f["speaker"], "says": f["says"], "gap_after_ms": gap})
            out += pad
            with open(os.path.join(out_dir, lang, cid + ".raw"), "wb") as fh:
                out.tofile(fh)
            clips.append({"id": cid, "lang": lang, **meta, "seconds": round(len(out) / SR, 2), "sources": srcs})

        # 1. Every letter / cue / spell recording on its own.
        for f in have:
            if f["kind"] in ("letter", "cue", "spell"):
                write(f"iso.{f['kind']}.{f['token']}.{f['sha1'][:8]}".replace(" ", "_").replace("/", "_"),
                      [(f, 0)], {"kind": "iso-" + f["kind"], "token": f["token"], "expect": f["says"]})

        # 2. Spelled words, one voice where it has the letters.
        letters = {t: fs for (k, t), fs in by_tok.items() if k == "letter"}
        cover = collections.Counter(f["speaker"] for fs in letters.values() for f in fs)
        voices = [s for s, _ in cover.most_common(3)]
        spell_files = [f for (k, t), fs in by_tok.items() if k == "spell" for f in fs]
        for word in SPELL_WORDS.get(lang, []):
            if any(ch not in letters for ch in word):
                continue
            for plan in voices + ["mixed"]:
                pick = []
                for ch in word:
                    fs = sorted(letters[ch], key=lambda f: f["sha1"])
                    own = [f for f in fs if f["speaker"] == plan]
                    pick.append(own[0] if own else fs[rng.randrange(len(fs))])
                one_voice = len({f["speaker"] for f in pick}) == 1
                tag = "mixed" if plan == "mixed" else "v" + str(voices.index(plan) + 1)
                for variant, lo, hi in (("pause", 250, 400), ("quick", 100, 180), ("prefix", 250, 400)):
                    parts = [(f, rng.randint(lo, hi)) for f in pick]
                    parts[-1] = (parts[-1][0], 0)
                    meta = {"kind": "spell", "word": word, "variant": variant, "voice_plan": plan,
                            "one_voice": one_voice}
                    if variant == "prefix":
                        if not spell_files:
                            continue
                        pre = sorted(spell_files, key=lambda f: f["sha1"])
                        pv = [f for f in pre if f["speaker"] == plan] or pre
                        parts = [(pv[0], rng.randint(400, 600))] + parts
                        meta["prefix"] = pv[0]["says"]
                    write(f"spell.{word}.{tag}.{variant}", parts, meta)

        # 3. Carrier sentences around each cue.
        words = {t: fs for (k, t), fs in by_tok.items() if k == "word"}
        for ci, (toks, mark) in enumerate(CUES.get(lang, [])):
            if any(("cue", t) not in by_tok for t in toks) or len(words) < 6:
                continue
            for rep in range(3):
                cue_files = []
                for t in toks:
                    fs = sorted(by_tok[("cue", t)], key=lambda f: f["sha1"])
                    cue_files.append(fs[rep % len(fs)])
                voice = cue_files[0]["speaker"]

                def word_file(t):
                    fs = sorted(words[t], key=lambda f: f["sha1"])
                    own = [f for f in fs if f["speaker"] == voice]
                    return own[0] if own else fs[rng.randrange(len(fs))]
                names = sorted(words)
                pre = [names[rng.randrange(len(names))] for _ in range(rng.randint(2, 3))]
                post = [] if mark in TERMINAL else [names[rng.randrange(len(names))] for _ in range(2)]
                seq = [("w", t, word_file(t)) for t in pre] + [("c", t, f) for t, f in zip(toks, cue_files)] + \
                      [("w", t, word_file(t)) for t in post]
                # Words of one multi-word cue ("Klammer auf") run together as
                # they would in speech (30-80 ms); other words get 150-300 ms.
                parts = []
                for i, (kind, _, f) in enumerate(seq):
                    if i == len(seq) - 1:
                        gap = 0
                    elif kind == "c" and seq[i + 1][0] == "c":
                        gap = rng.randint(30, 80)
                    else:
                        gap = rng.randint(150, 300)
                    parts.append((f, gap))
                spoken = " ".join(f["says"] for _, _, f in seq)
                write(f"cue.{ci:02d}.{rep}", parts, {
                    "kind": "cue", "cue": " ".join(toks), "mark": mark, "before": pre[-1], "after": post[0] if post else None,
                    "spoken": spoken, "one_voice": len({f["speaker"] for _, _, f in seq}) == 1})
        print(lang, sum(1 for c in clips if c["lang"] == lang), "clips")

    # Languages not rebuilt this run keep their entries.
    path = os.path.join(out_dir, "clips.json")
    built = {c["lang"] for c in clips} | only
    old = json.load(open(path))["clips"] if os.path.exists(path) else []
    clips = [c for c in old if c["lang"] not in built] + clips
    json.dump({"seed": SEED, "sample_rate": SR, "format": "f32le mono", "clips": clips},
              open(path, "w"), ensure_ascii=False, indent=1)


if __name__ == "__main__":
    main()
