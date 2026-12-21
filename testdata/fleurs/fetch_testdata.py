"""Re-download exactly the FLEURS subset listed in manifest.json and verify sha1s.
Python 3 stdlib only. Usage: python3 -I fetch_testdata.py <manifest.json> <target-dir> [lang,lang...]
Writes <target-dir>/<lang>/<id>.wav and <target-dir>/<lang>/<lang>.trans.txt ("<id> <transcription>").
Idempotent: files whose sha1 already matches are skipped. Exits 1 if any file fails verification."""
import hashlib, json, os, sys, tarfile, urllib.request

man = json.load(open(sys.argv[1], encoding="utf-8"))
target = os.path.abspath(sys.argv[2])
only = set(sys.argv[3].split(",")) if len(sys.argv) > 3 else None

def opener(url):
    return urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": "fleurs-testdata"}), timeout=600)

def sha1_ok(path, want):
    if not os.path.exists(path): return False
    h = hashlib.sha1()
    with open(path, "rb") as f:
        for b in iter(lambda: f.read(1 << 20), b""): h.update(b)
    return h.hexdigest() == want

bad = 0
for code, spec in man["languages"].items():
    if only and code not in only: continue
    d = os.path.join(target, code); os.makedirs(d, exist_ok=True)
    base = f"https://huggingface.co/datasets/{spec['dataset']}/resolve/{spec['revision']}/"
    with open(os.path.join(d, f"{code}.trans.txt"), "w", encoding="utf-8") as f:
        for u in spec["utterances"]: f.write(f"{u['id']} {u['transcription']}\n")
    todo = [u for u in spec["utterances"] if not sha1_ok(os.path.join(d, u["id"] + ".wav"), u["sha1"])]
    tar_members = {}
    for u in todo:
        if "member" in u: tar_members.setdefault(u["source"], {})[u["member"]] = u
        else:
            with opener(base + u["source"]) as r: open(os.path.join(d, u["id"] + ".wav"), "wb").write(r.read())
    for src, members in tar_members.items():
        print(f"  {code}: streaming {src} for {len(members)} files", flush=True)
        with opener(base + src) as r, tarfile.open(fileobj=r, mode="r|gz") as tf:
            for m in tf:
                name = os.path.basename(m.name)
                if m.isfile() and name in members:
                    u = members.pop(name)
                    open(os.path.join(d, u["id"] + ".wav"), "wb").write(tf.extractfile(m).read())
                    if not members: break
    failed = [u["id"] for u in spec["utterances"] if not sha1_ok(os.path.join(d, u["id"] + ".wav"), u["sha1"])]
    bad += len(failed)
    print(f"{code}: {len(spec['utterances']) - len(failed)}/{len(spec['utterances'])} verified" + (f", FAILED {failed}" if failed else ""), flush=True)
sys.exit(1 if bad else 0)
