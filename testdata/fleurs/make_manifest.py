"""Write manifest.json describing exactly the FLEURS subset in <data-dir>.
Run with: python3 -I make_manifest.py <data-dir> <manifest.json>"""
import csv, hashlib, io, json, os, sys, urllib.request

DATA, OUT = os.path.abspath(sys.argv[1]), sys.argv[2]
FLUID = ("FluidInference/fleurs", "8944693da251acbaf2f9686bddc4fedce8bd2edd")
GOOGLE = ("google/fleurs", "70bb2e84b976b7e960aa89f1c648e09c59f894dd")
# Languages not in FluidInference/fleurs: Norwegian and Catalan, plus (Dec 2026) the Whisper-only
# dictation languages. Keep in step with fetch_data.py's GOOGLE list.
GOOGLE_CODES = {"nb_no", "ca_es", "tr_tr", "ar_eg", "he_il", "hi_in", "ja_jp", "ko_kr", "cmn_hans_cn",
                "vi_vn", "th_th", "id_id", "ms_my"}

def get(url):
    with urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": "asr-bench"}), timeout=120) as r:
        return r.read()

def sha1(p):
    h = hashlib.sha1(); h.update(open(p, "rb").read()); return h.hexdigest()

langs = {}
for code in sorted(os.listdir(DATA)):
    d = os.path.join(DATA, code)
    if not os.path.isdir(d): continue
    refs = {}
    for line in open(os.path.join(d, f"{code}.trans.txt"), encoding="utf-8"):
        if line.strip():
            i, _, t = line.rstrip("\n").partition(" "); refs[i] = t
    wavs = sorted(f[:-4] for f in os.listdir(d) if f.endswith(".wav"))
    utts = []
    if code in GOOGLE_CODES:
        repo, rev = GOOGLE
        tsv = get(f"https://huggingface.co/datasets/{repo}/resolve/{rev}/data/{code}/test.tsv").decode("utf-8")
        by_id = {}
        for r in csv.reader(io.StringIO(tsv), delimiter="\t", quoting=csv.QUOTE_NONE):
            if len(r) >= 4: by_id.setdefault(int(r[0]), []).append(r)
        for uid in wavs:
            rows = sorted(by_id[int(uid.split("_")[-1])], key=lambda r: r[1])
            r = rows[0]  # fetch_data.py took the first speaker (by file name) per sentence id
            utts.append({"id": uid, "source": f"data/{code}/audio/test.tar.gz", "member": r[1],
                         "fleurs_sentence_id": int(r[0]), "transcription": r[3], "raw_transcription": r[2],
                         "sha1": sha1(os.path.join(d, uid + ".wav"))})
            assert refs[uid] == r[3], uid
    else:
        repo, rev = FLUID
        raw = {}
        for r in csv.DictReader(io.StringIO(get(f"https://huggingface.co/datasets/{repo}/resolve/{rev}/{code}/{code}.csv").decode("utf-8"))):
            raw[r["id"]] = r["raw_transcription"]
        for uid in wavs:
            utts.append({"id": uid, "source": f"{code}/{uid}.wav", "transcription": refs[uid],
                         "raw_transcription": raw.get(uid, ""), "sha1": sha1(os.path.join(d, uid + ".wav"))})
    langs[code] = {"dataset": repo, "revision": rev, "split": "test", "utterances": utts}
    print(code, len(utts))

json.dump({
    "description": "Subset of Google FLEURS (read speech, CC-BY 4.0) used by scratch/multilingual-asr-check. "
                   "'transcription' is FLEURS' normalised reference (what WER is scored against); "
                   "'raw_transcription' keeps case and punctuation. 21 languages come from FluidInference/fleurs "
                   "(per-file re-host of the FLEURS test split, the set FluidAudio's fleurs-benchmark uses); "
                   "nb_no, ca_es and the Whisper-only languages (tr_tr ar_eg he_il hi_in ja_jp ko_kr cmn_hans_cn vi_vn th_th "
                   "id_id ms_my) come from google/fleurs test tarballs. es is es_419, pt is pt_br, zh is cmn_hans_cn.",
    "license": "CC-BY-4.0 (Google FLEURS, https://huggingface.co/datasets/google/fleurs)",
    "languages": langs}, open(OUT, "w", encoding="utf-8"), ensure_ascii=False, indent=1)
