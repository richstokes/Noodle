"""Builds eval/hooktheory.tsv from the Hooktheory dataset (SheetSage, CC BY-NC-SA 3.0).

  python3 eval/make_hooktheory.py path/to/Hooktheory.json.gz

Keeps songs whose annotated sections all agree on one major or minor key, and
drops anything already in the other sets so their held-out songs stay unseen.
Tempo comes from the beat alignment. Names are slugs turned back into words,
which is enough for the fuzzy preview search.
"""
import gzip, json, re, sys, random, statistics

MAJ, MIN = [2, 2, 1, 2, 2, 2], [2, 1, 2, 2, 1, 2]
NAMES = "C C# D Eb E F F# G Ab A Bb B".split()

def slug(s):
    s = re.sub(r"\s*[-(\[].*(remaster|version|edit|live|mono|stereo).*$", "", s, flags=re.I)
    return re.sub(r"[^a-z0-9]+", "-", s.lower().replace("&", "and").replace("'", "")).strip("-")

seen = set()
for name in ("billboard", "keyfinder", "beatles", "harmonix", "pop", "guitar"):
    for line in open(f"eval/{name}.tsv", encoding="utf-8"):
        p = line.rstrip("\n").split("\t")
        if len(p) >= 2:
            seen.add((re.sub("^the-", "", slug(p[0])), slug(p[1])))

songs = {}
for v in json.load(gzip.open(sys.argv[1])).values():
    h = v["hooktheory"]
    songs.setdefault((h["artist"], h["song"]), []).append(v)

rows = []
for (artist, song), sections in songs.items():
    if (re.sub("^the-", "", artist), song) in seen:
        continue
    keys = set()
    for v in sections:
        ks = v["annotations"]["keys"]
        iv = ks[0]["scale_degree_intervals"]
        keys.add((ks[0]["tonic_pitch_class"], iv == MIN) if len(ks) == 1 and iv in (MAJ, MIN) else None)
    if len(keys) != 1 or None in keys:
        continue
    tonic, minor = keys.pop()
    bpms = []
    for v in sections:
        t = (v.get("alignment") or {}).get("refined") or {}
        times = t.get("times") or []
        if "TEMPO_CHANGES" in v["tags"] or len(times) < 8:
            continue
        gaps = [b - a for a, b in zip(times, times[1:]) if b > a]
        if gaps:
            bpms.append(60 / statistics.median(gaps))
    bpm = f"{statistics.median(bpms):.1f}" if bpms and max(bpms) / min(bpms) < 1.04 else ""
    rows.append((artist.replace("-", " "), song.replace("-", " "), NAMES[tonic] + ("m" if minor else ""), bpm))

random.Random(1).shuffle(rows)
with open("eval/hooktheory.tsv", "w", encoding="utf-8") as f:
    for r in rows:
        f.write("\t".join(r) + "\n")
print(len(rows), "songs;", sum(1 for r in rows if r[3]), "with tempo;", sum(1 for r in rows if r[2].endswith("m")), "minor")
