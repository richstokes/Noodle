"""Builds eval/modes.tsv: Hooktheory songs annotated in a mode other than plain
major or minor (Dorian, Mixolydian, Phrygian, Lydian, harmonic minor), where
every annotated section agrees. Used to test the app's scale suggestions.

  python3 eval/make_modes.py path/to/Hooktheory.json.gz

Columns: artist, title, key (major/minor by the mode's third), blank, mode.
"""
import collections, gzip, json, random, sys

MODES = {(2, 2, 1, 2, 2, 1): "mixolydian", (2, 1, 2, 2, 2, 1): "dorian", (1, 2, 2, 2, 1, 2): "phrygian",
         (2, 2, 2, 1, 2, 2): "lydian", (2, 1, 2, 2, 1, 3): "harmonic minor"}
NAMES = "C C# D Eb E F F# G Ab A Bb B".split()

songs = collections.defaultdict(set)
for v in json.load(gzip.open(sys.argv[1])).values():
    h, ks = v["hooktheory"], v["annotations"]["keys"]
    iv = tuple(ks[0]["scale_degree_intervals"]) if len(ks) == 1 else None
    songs[(h["artist"], h["song"])].add((ks[0]["tonic_pitch_class"], MODES.get(iv)) if iv else None)

rows = []
for (artist, song), keys in songs.items():
    if len(keys) != 1:
        continue
    k = keys.pop()
    if not k or not k[1]:
        continue
    minor = k[1] in ("dorian", "phrygian", "harmonic minor")
    rows.append((artist.replace("-", " "), song.replace("-", " "), NAMES[k[0]] + ("m" if minor else ""), "", k[1]))
random.Random(1).shuffle(rows)
open("eval/modes.tsv", "w", encoding="utf-8").write("".join("\t".join(r) + "\n" for r in rows))
print(len(rows), collections.Counter(r[4] for r in rows))
