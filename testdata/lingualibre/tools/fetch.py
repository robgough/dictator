"""Download exactly the files in manifest.json and verify each sha1.

    python3 -I tools/fetch.py [manifest.json] [target-dir] [lang ...]
    ORIGINALS=1 python3 -I tools/fetch.py ...   # the uploaded originals instead

By default this fetches Wikimedia's MP3 transcode of each file
("derivative_url", verified against "derivative_sha1"): upload.wikimedia.org
rate-limits anonymous downloads of *originals* hard (a handful of files, then
429 with Retry-After: 600), while transcodes are served freely. Wikimedia can
regenerate a transcode, which changes its bytes; a mismatch is then reported
as RETRANSCODED and the file kept only with ACCEPT_RETRANSCODED=1. Originals
always verify against "sha1".

Stdlib only. Files already present with the right sha1 are skipped. Files are
saved as <sha1><ext> so names with odd characters can't matter; manifest.json
maps them back to their Commons titles.
"""
import hashlib, json, os, re, subprocess, sys, time

PACE = float(os.environ.get("PACE", "1"))  # seconds between files
UA = "dictator-asr-research/0.1 (offline ASR evaluation)"
here = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
manifest = sys.argv[1] if len(sys.argv) > 1 else os.path.join(here, "manifest.json")
target = sys.argv[2] if len(sys.argv) > 2 else os.path.join(here, "raw")
langs = set(sys.argv[3:])
os.makedirs(target, exist_ok=True)


ORIGINALS = bool(os.environ.get("ORIGINALS"))
ACCEPT = bool(os.environ.get("ACCEPT_RETRANSCODED"))


def derivative_urls(f):
    """The recorded transcode, else the MP3 then the Ogg transcode (some LL
    .wav files only have the Ogg one)."""
    if f.get("derivative_url"):
        return [f["derivative_url"]]
    base, name = f["url"].split("?")[0].rsplit("/", 1)
    t = base.replace("/wikipedia/commons/", "/wikipedia/commons/transcoded/") + f"/{name}/{name}"
    return [t + ".mp3", t + ".ogg"]


def derivative_name(f, url):
    return f["sha1"] + (".mp3" if url.endswith(".mp3") else ".tc.ogg")


def local_name(f, original=None):
    original = ORIGINALS if original is None else original
    if original:
        return f["sha1"] + os.path.splitext(f["title"])[1].lower()
    return derivative_name(f, derivative_urls(f)[0])


def want_sha1(f):
    return f["sha1"] if ORIGINALS else f.get("derivative_sha1")


bad = 0
blocked = 0
doc = json.load(open(manifest))
RECORD = bool(os.environ.get("RECORD"))   # set when building the manifest, never when re-fetching
files = [f for f in doc["files"] if not langs or f["lang"] in langs]
for i, f in enumerate(files):
    urls = [f["url"].split("?")[0]] if ORIGINALS else derivative_urls(f)
    if not ORIGINALS and not f.get("derivative_url"):
        have = [u for u in urls if os.path.exists(os.path.join(target, derivative_name(f, u)))]
        if have and RECORD:
            data = open(os.path.join(target, derivative_name(f, have[0])), "rb").read()
            f["derivative_url"], f["derivative_sha1"] = have[0], hashlib.sha1(data).hexdigest()
            continue
    path = os.path.join(target, local_name(f))
    if os.path.exists(path) and (want_sha1(f) is None or hashlib.sha1(open(path, "rb").read()).hexdigest() == want_sha1(f)):
        continue
    code = 0
    for attempt in range(10):
        url = urls[0]
        # curl rather than urllib: upload.wikimedia.org answered urllib with
        # 429 while serving curl the same file at the same pace.
        r = subprocess.run(["curl", "-s", "-A", UA, "-o", "-", "-D", "/dev/stderr", "-w", "%{http_code}",
                            "--max-time", "60", url], capture_output=True)
        code = int(r.stdout[-3:]) if r.stdout[-3:].isdigit() else 0
        data = r.stdout[:-3]
        if code == 200:
            blocked = 0
            break
        if code == 404 and len(urls) > 1:
            urls = urls[1:]
            continue
        if code == 404:
            break
        if code == 429:
            m = re.search(rb"(?im)^retry-after:\s*(\d+)", r.stderr)
            wait = int(m.group(1)) if m else 60
            blocked += 1
            print(f"  429 on {f['title']}, waiting {wait}s", file=sys.stderr, flush=True)
            if blocked >= 3:
                if RECORD:
                    json.dump(doc, open(manifest, "w"), ensure_ascii=False, indent=1)
                sys.exit(f"still rate-limited after {blocked} waits; re-run later (done files are kept)")
            time.sleep(wait)
        else:
            print(f"  {code} on {f['title']}, retrying", file=sys.stderr, flush=True)
            time.sleep(10 * (attempt + 1))
    if code != 200:
        print("FAILED", code, f["title"]); bad += 1; continue
    if not ORIGINALS:
        path = os.path.join(target, derivative_name(f, url))
    got = hashlib.sha1(data).hexdigest()
    if want_sha1(f) and got != want_sha1(f):
        if ORIGINALS or not ACCEPT:
            print("SHA1 MISMATCH" if ORIGINALS else "RETRANSCODED", f["title"]); bad += 1; continue
    if not ORIGINALS and RECORD:
        f["derivative_url"], f["derivative_sha1"] = url, got
    open(path, "wb").write(data)
    time.sleep(PACE)
    if i % 50 == 0:
        print(f"  {i}/{len(files)}", file=sys.stderr, flush=True)
        if RECORD:
            json.dump(doc, open(manifest, "w"), ensure_ascii=False, indent=1)
if RECORD:
    # First download of a transcode: write its URL and sha1 into the manifest.
    json.dump(doc, open(manifest, "w"), ensure_ascii=False, indent=1)
print(f"{len(files) - bad}/{len(files)} files ok in {target}")
sys.exit(1 if bad else 0)
