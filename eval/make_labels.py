"""Builds billboard.tsv (artist, title, key) from the McGill Billboard annotations.

Tonic comes straight from the annotation. Mode is inferred from the tonic chord:
whichever of major-type / minor-type chords on the tonic gets more bars wins.
Songs with a key change or an unclear mode are dropped.
"""
import collections, glob, re, sys

def beats_per_bar(metre):
    num, den = (int(x) for x in metre.split("/"))
    # Compound metres (6/8, 12/8) are felt in dotted beats.
    return num // 3 if den == 8 and num % 3 == 0 and num > 3 else num


MINOR = ("min", "dim", "hdim")
NEUTRAL = ("5", "1", "sus")
out, seen, skipped = [], set(), collections.Counter()
for path in sorted(glob.glob("billboard/McGill-Billboard/*/salami_chords.txt")):
    meta = {"tonic": []}
    counts = collections.Counter()
    timed = []  # (timestamp, bars on that line, beats per bar)
    for line in open(path, encoding="utf-8"):
        t = re.match(r"([\d.]+)\t(.*)", line)
        if t:
            bars = t.group(2).count("|") - 1
            rep = re.search(r"\|\s*x(\d+)", t.group(2))
            if rep:
                bars *= int(rep.group(1))
            timed.append((float(t.group(1)), max(bars, 0), beats_per_bar(meta.get("metre", "4/4"))))
        m = re.match(r"# (\w+): (.*)", line.strip())
        if m:
            if m.group(1) == "tonic":
                meta["tonic"].append(m.group(2).strip())
            else:
                meta[m.group(1)] = m.group(2).strip()
            continue
        for bar in re.findall(r"\|([^|]*)", line):
            chords = bar.split()
            for c in chords:
                if ":" not in c:
                    continue
                root, quality = c.split(":", 1)
                if not meta["tonic"] or root != meta["tonic"][-1]:
                    continue
                w = 1.0 / len(chords)
                if quality.startswith(MINOR):
                    counts["minor"] += w
                elif quality.startswith(NEUTRAL):
                    counts["neutral"] += w
                else:
                    counts["major"] += w
    if len(set(meta["tonic"])) != 1:
        skipped["key change"] += 1
        continue
    ident = (meta.get("artist", "").lower(), meta.get("title", "").lower())
    if ident in seen:
        skipped["duplicate"] += 1
        continue
    maj, mino = counts["major"], counts["minor"]
    if maj + mino < 4 or max(maj, mino) < 3 * min(maj, mino):
        skipped["unclear mode"] += 1
        continue
    seen.add(ident)
    # Tempo: beats / seconds for each annotated line, then the median.
    bpms = [60 * bars * beats / (t1 - t0)
            for (t0, bars, beats), (t1, _, _) in zip(timed, timed[1:]) if bars >= 2 and t1 - t0 > 2]
    bpm = sorted(bpms)[len(bpms) // 2] if len(bpms) >= 4 else 0
    out.append((meta["artist"], meta["title"], meta["tonic"][0] + ("m" if mino > maj else ""), f"{bpm:.1f}"))

with open("billboard.tsv", "w", encoding="utf-8") as f:
    for row in out:
        f.write("\t".join(row) + "\n")
print(len(out), "songs;", dict(skipped), file=sys.stderr)
print(collections.Counter("minor" if r[2].endswith("m") else "major" for r in out), file=sys.stderr)
