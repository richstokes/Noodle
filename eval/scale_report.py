"""Scores `analyze --scales` output: how often the suggestions include the mode
a song is annotated in, and how often a mode is offered for plain songs.

  .build/release/analyze --scales eval/modes.tsv [--known] > modal.tsv
  .build/release/analyze --scales eval/hooktheory.tsv [--known] > plain.tsv
  python3 eval/scale_report.py modal.tsv plain.tsv
"""
import collections, sys

WANT = {"dorian": "Dorian", "mixolydian": "Mixolydian", "phrygian": "Phrygian", "lydian": "Lydian", "harmonic minor": "harmonic minor"}
def rows(path): return [(int(a), b.split("|")) for a, b, _ in (l.rstrip("\n").split("\t") for l in open(path))]

modes = [l.rstrip("\n").split("\t") for l in open("eval/modes.tsv")]
by = collections.defaultdict(list)
for i, names in rows(sys.argv[1]):
    by[modes[i][4]].append(names)
for m, v in by.items():
    print(f"{m:15s} n={len(v):4d}  offered {sum(WANT[m] in n for n in v) / len(v) * 100:5.1f}%  first {sum(n[0] == WANT[m] for n in v) / len(v) * 100:5.1f}%")

plain = [l.rstrip("\n").split("\t") for l in open("eval/hooktheory.tsv")]
hits, total = collections.Counter(), collections.Counter()
for i, names in rows(sys.argv[2]):
    minor = plain[i][2].endswith("m"); total[minor] += 1
    for w in WANT.values():
        if w in names: hits[(minor, w)] += 1
for (minor, w), k in sorted(hits.items()):
    print(f"plain {'minor' if minor else 'major'}: {w:15s} offered for {k / total[minor] * 100:4.1f}% of {total[minor]}")
