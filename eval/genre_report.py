"""Key accuracy by genre on the held-out songs, and whether a genre-based
major/minor lean would help.

  eval/.venv/bin/python eval/train_cnn.py --sets billboard beatles keyfinder hooktheory --width 12 --epochs 20 --seed 1 --save-logits logits.npz
  eval/.venv/bin/python eval/fetch_genres.py genres.json
  eval/.venv/bin/python eval/genre_report.py logits.npz genres.json
"""
import collections, json, sys
import numpy as np
sys.path.insert(0, "eval")
from experiment import relation

z = np.load(sys.argv[1], allow_pickle=True)
genres = json.load(open(sys.argv[2]))
logits, y, idx = z["logits"], z["y"], z["idx"]

names = []
for name in ["billboard", "beatles", "keyfinder", "hooktheory"]:
    names += [l.rstrip("\n").split("\t")[5] for l in open(f"eval/features/{name}.labels.tsv", encoding="utf-8")]
g = [(genres.get(names[i]) or ["(none found)"])[0] for i in idx]
pred = logits.argmax(1)
rel = np.array([relation(int(p), int(t)) for p, t in zip(pred, y)])

print(f"{'genre':22s} {'songs':>5s} {'exact':>6s} {'+rel':>6s} {'wrong':>6s} {'minor':>6s}")
counts = collections.Counter(g)
for name, n in counts.most_common():
    if n < 15: continue
    m = np.array([x == name for x in g])
    print(f"{name:22s} {n:5d} {np.mean(rel[m]=='exact')*100:5.1f}% {np.mean(np.isin(rel[m],['exact','relative']))*100:5.1f}% {np.mean(rel[m]=='wrong')*100:5.1f}% {np.mean(y[m]>=12)*100:5.1f}%")
print("small genres:", {k: v for k, v in counts.items() if v < 15})

# Would a genre-based lean towards major or minor help? Learn each genre's
# minor share on half the songs, add it to the scores on the other half.
rng = np.random.default_rng(0)
gains = []
for trial in range(20):
    perm = rng.permutation(len(y)); a, b = perm[: len(y) // 2], perm[len(y) // 2:]
    share = {}
    for name in counts:
        m = [i for i in a if g[i] == name]
        share[name] = (sum(y[i] >= 12 for i in m) + 2) / (len(m) + 4)      # smoothed
    best = None
    for w in (0.5, 1, 2):
        adj = logits.copy()
        for i in range(len(y)):
            p = share[g[i]]
            adj[i, 12:] += w * np.log(p); adj[i, :12] += w * np.log(1 - p)
        fit = np.mean(adj[a].argmax(1) == y[a])
        if best is None or fit > best[0]: best = (fit, np.mean(adj[b].argmax(1) == y[b]))
    gains.append(best[1] - np.mean(pred[b] == y[b]))
print(f"genre lean: exact changes by {np.mean(gains)*100:+.2f} points on unseen half (sd {np.std(gains)*100:.2f}, 20 splits)")
