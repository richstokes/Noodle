"""Key-detection experiments on features dumped by `analyze --dump`.

Each song is frames x 72 semitone bins (MIDI 28..99, tuning corrected, linear
magnitude). We turn that into a few octave-band chroma vectors and learn key
templates that are tied across all 12 transpositions.
"""
import sys
import numpy as np

LOW = 28
NB = 72


def load(name):
    labels = [l.rstrip("\n").split("\t") for l in open(f"eval/features/{name}.labels.tsv", encoding="utf-8")]
    blob = np.fromfile(f"eval/features/{name}.f32", dtype=np.float32)
    songs, pos = [], 0
    for l in labels:
        t = int(l[3])
        songs.append(blob[pos:pos + t * NB].reshape(t, NB))
        pos += t * NB
    assert pos == len(blob)
    y = np.array([int(l[1]) + 12 * int(l[2]) for l in labels])  # 0-11 major, 12-23 minor
    return songs, y, [l[5] for l in labels]


def features(frames, bands=((28, 100),), compress="sqrt", frame_norm="max", harmonics=0):
    x = frames.astype(np.float64)
    if compress == "sqrt":
        x = np.sqrt(x)
    elif compress == "log":
        x = np.log1p(x * 10)
    elif compress == "cbrt":
        x = np.cbrt(x)
    out = []
    for lo, hi in bands:
        chroma = np.zeros((x.shape[0], 12))
        for midi in range(lo, hi):
            chroma[:, midi % 12] += x[:, midi - LOW]
        if frame_norm == "max":
            m = chroma.max(axis=1, keepdims=True)
            chroma = chroma / np.where(m > 0, m, 1)
        elif frame_norm == "l1":
            m = chroma.sum(axis=1, keepdims=True)
            chroma = chroma / np.where(m > 0, m, 1)
        c = chroma.mean(axis=0)
        c = c / (c.max() if c.max() > 0 else 1)
        out.append(c)
    return np.stack(out)  # bands x 12


def all_rotations(X):
    """X: n x bands x 12 -> n x 12 x bands x 12, rotation t puts pitch class t at index 0."""
    return np.stack([np.roll(X, -t, axis=2) for t in range(12)], axis=1)


def scores(W, b, R):
    """W: 2 x bands x 12, b: 2. R: n x 12 x bands x 12 -> n x 24 key scores."""
    s = np.einsum("ntbp,mbp->nmt", R, W) + b[None, :, None]
    return s.reshape(len(R), 24)


def train(X, y, l2=1e-3, steps=600, lr=0.05, class_weight=None, seed=0):
    R = all_rotations(X)
    n, _, nb, _ = R.shape
    rng = np.random.default_rng(seed)
    W = rng.normal(0, 0.01, (2, nb, 12))
    b = np.zeros(2)
    w = np.ones(n) if class_weight is None else np.where(y >= 12, class_weight, 1.0)
    w = w / w.sum()
    mW, vW, mb, vb = 0, 0, 0, 0
    onehot = np.eye(24)[y]
    for i in range(1, steps + 1):
        s = scores(W, b, R)
        s -= s.max(axis=1, keepdims=True)
        p = np.exp(s)
        p /= p.sum(axis=1, keepdims=True)
        g = ((p - onehot) * w[:, None]).reshape(n, 2, 12)  # n x mode x tonic
        gW = np.einsum("nmt,ntbp->mbp", g, R) + l2 * W
        gb = g.sum(axis=(0, 2))
        mW = 0.9 * mW + 0.1 * gW; vW = 0.999 * vW + 0.001 * gW ** 2
        mb = 0.9 * mb + 0.1 * gb; vb = 0.999 * vb + 0.001 * gb ** 2
        W -= lr * (mW / (1 - 0.9 ** i)) / (np.sqrt(vW / (1 - 0.999 ** i)) + 1e-8)
        b -= lr * (mb / (1 - 0.9 ** i)) / (np.sqrt(vb / (1 - 0.999 ** i)) + 1e-8)
    return W, b


def predict(W, b, X):
    return scores(W, b, all_rotations(X)).argmax(axis=1)


def relation(pred, true):
    pt, pm, tt, tm = pred % 12, pred // 12, true % 12, true // 12
    if pred == true:
        return "exact"
    if pm != tm and ((pm == 1 and (pt + 3) % 12 == tt) or (pm == 0 and (pt - 3) % 12 == tt)):
        return "relative"
    if pm == tm and (pt - tt) % 12 in (5, 7):
        return "fifth"
    if pt == tt:
        return "parallel"
    return "wrong"


def summarize(pred, y):
    rel = [relation(p, t) for p, t in zip(pred, y)]
    n = len(y)
    c = {k: rel.count(k) for k in ("exact", "relative", "fifth", "parallel", "wrong")}
    mirex = (c["exact"] + 0.5 * c["fifth"] + 0.3 * c["relative"] + 0.2 * c["parallel"]) / n
    return c, mirex


def fmt(c, mirex, n):
    return (f"exact {100 * c['exact'] / n:5.1f}%  rel {100 * c['relative'] / n:4.1f}%  5th {100 * c['fifth'] / n:4.1f}%  "
            f"par {100 * c['parallel'] / n:4.1f}%  wrong {100 * c['wrong'] / n:4.1f}%  MIREX {mirex:.3f}")


def cross_validate(X, y, folds=5, **kw):
    idx = np.random.default_rng(1).permutation(len(y))
    pred = np.zeros(len(y), dtype=int)
    for f in range(folds):
        test = idx[f::folds]
        tr = np.setdiff1d(idx, test)
        W, b = train(X[tr], y[tr], **kw)
        pred[test] = predict(W, b, X[test])
    return pred


AS_MAJOR = np.array([0.238, 0.006, 0.111, 0.006, 0.137, 0.094, 0.016, 0.214, 0.009, 0.080, 0.008, 0.081])
AS_MINOR = np.array([0.220, 0.006, 0.104, 0.123, 0.019, 0.103, 0.012, 0.214, 0.062, 0.022, 0.061, 0.052])


def profile_predict(X):
    """Pearson correlation against fixed profiles, single band."""
    out = []
    for x in X[:, 0, :]:
        best, arg = -9, 0
        for m, prof in enumerate((AS_MAJOR, AS_MINOR)):
            for t in range(12):
                r = np.corrcoef(np.roll(x, -t), prof)[0, 1]
                if r > best:
                    best, arg = r, t + 12 * m
        out.append(arg)
    return np.array(out)


# ---- Chord histogram features ------------------------------------------------

def triad_templates():
    T = np.zeros((24, 12))
    for r in range(12):
        T[r, [r, (r + 4) % 12, (r + 7) % 12]] = 1          # major
        T[12 + r, [r, (r + 3) % 12, (r + 7) % 12]] = 1     # minor
    return T / np.linalg.norm(T, axis=1, keepdims=True)


TRIADS = triad_templates()


def frame_chroma(frames, lo=28, hi=100, compress="sqrt"):
    x = np.sqrt(frames.astype(np.float64)) if compress == "sqrt" else frames.astype(np.float64)
    chroma = np.zeros((x.shape[0], 12))
    for midi in range(lo, hi):
        chroma[:, midi % 12] += x[:, midi - LOW]
    return chroma


def smooth(c, width):
    if width <= 1:
        return c
    k = np.ones(width) / width
    return np.stack([np.convolve(c[:, i], k, mode="same") for i in range(c.shape[1])], axis=1)


def chord_hist(frames, width=9, beta=15.0, lo=40, hi=88, bass_hi=52):
    """24-bin soft histogram of major/minor triads over smoothed frames, plus a
    12-bin histogram of the strongest bass note per frame."""
    c = smooth(frame_chroma(frames, lo, hi), width)
    n = np.linalg.norm(c, axis=1, keepdims=True)
    c = c / np.where(n > 0, n, 1)
    s = c @ TRIADS.T
    p = np.exp(beta * (s - s.max(axis=1, keepdims=True)))
    p /= p.sum(axis=1, keepdims=True)
    hist = p.mean(axis=0)

    b = smooth(frame_chroma(frames, 28, bass_hi), width)
    bn = b.sum(axis=1, keepdims=True)
    b = (b / np.where(bn > 0, bn, 1)) ** 2
    bs = b.sum(axis=1, keepdims=True)
    bass = (b / np.where(bs > 0, bs, 1)).mean(axis=0)
    return hist, bass


def chord_features(frames, **kw):
    """Rows of 12 so the tied-rotation trainer can use them: chroma, major-triad
    histogram, minor-triad histogram, bass-note histogram."""
    hist, bass = chord_hist(frames, **kw)
    chroma = features(frames)[0]
    return np.stack([chroma, hist[:12] / max(hist.max(), 1e-9), hist[12:] / max(hist.max(), 1e-9), bass / max(bass.max(), 1e-9)])


# ---- Chord transitions + a small tied-rotation network ----------------------

def chord_posteriors(frames, width=9, beta=15.0, lo=40, hi=88):
    c = smooth(frame_chroma(frames, lo, hi), width)
    n = np.linalg.norm(c, axis=1, keepdims=True)
    c = c / np.where(n > 0, n, 1)
    s = c @ TRIADS.T
    p = np.exp(beta * (s - s.max(axis=1, keepdims=True)))
    return p / p.sum(axis=1, keepdims=True)


def bigram_features(frames, lag=8, **kw):
    """Soft chord-transition counts between frames `lag` apart, laid out as
    (mode1, mode2, interval) x root so a key rotation is a roll of the last axis."""
    p = chord_posteriors(frames, **kw)
    a, b = p[:-lag], p[lag:]
    M = (a.T @ b) / max(len(a), 1)             # 24 x 24: from chord i to chord j
    out = np.zeros((2, 2, 12, 12))
    for m1 in range(2):
        for m2 in range(2):
            block = M[12 * m1:12 * m1 + 12, 12 * m2:12 * m2 + 12]
            for iv in range(12):
                out[m1, m2, iv] = [block[r, (r + iv) % 12] for r in range(12)]
    out = out.reshape(48, 12)
    return out / max(out.max(), 1e-9)


def rich_features(frames):
    return np.concatenate([chord_features(frames), bigram_features(frames)])  # 52 x 12


def rot_flat(X):
    """n x rows x 12 -> n x 12 x (rows*12): the input for each candidate tonic."""
    R = all_rotations(X)
    return R.reshape(R.shape[0], 12, -1)


def train_mlp(X, y, hidden=48, l2=1e-3, epochs=150, lr=3e-3, class_weight=1.0, drop=0.2, seed=0):
    """Shared network applied to each of the 12 rotations; outputs (major, minor)
    scores for that tonic. Softmax over all 24."""
    rng = np.random.default_rng(seed)
    R = rot_flat(X)
    n, _, d = R.shape
    P = {"W1": rng.normal(0, np.sqrt(2 / d), (d, hidden)), "b1": np.zeros(hidden),
         "W2": rng.normal(0, np.sqrt(1 / hidden), (hidden, 2)), "b2": np.zeros(2)}
    m = {k: 0 for k in P}; v = {k: 0 for k in P}
    w = np.where(y >= 12, class_weight, 1.0)
    onehot = np.eye(24)[y]
    step = 0
    for ep in range(epochs):
        order = rng.permutation(n)
        for i in range(0, n, 64):
            idx = order[i:i + 64]
            x = R[idx]                                  # b x 12 x d
            h = np.maximum(0, x @ P["W1"] + P["b1"])    # b x 12 x hidden
            mask = (rng.random(h.shape) > drop) / (1 - drop)
            hd = h * mask
            o = hd @ P["W2"] + P["b2"]                  # b x 12 x 2
            s = o.transpose(0, 2, 1).reshape(len(idx), 24)
            s = s - s.max(axis=1, keepdims=True)
            p = np.exp(s); p /= p.sum(axis=1, keepdims=True)
            g = (p - onehot[idx]) * (w[idx] / w[idx].sum())[:, None]
            go = g.reshape(len(idx), 2, 12).transpose(0, 2, 1)   # b x 12 x 2
            G = {"W2": np.einsum("bth,btk->hk", hd, go) + l2 * P["W2"], "b2": go.sum(axis=(0, 1))}
            gh = (go @ P["W2"].T) * mask * (h > 0)
            G["W1"] = np.einsum("btd,bth->dh", x, gh) + l2 * P["W1"]
            G["b1"] = gh.sum(axis=(0, 1))
            step += 1
            for k in P:
                m[k] = 0.9 * m[k] + 0.1 * G[k]; v[k] = 0.999 * v[k] + 0.001 * G[k] ** 2
                P[k] -= lr * (m[k] / (1 - 0.9 ** step)) / (np.sqrt(v[k] / (1 - 0.999 ** step)) + 1e-8)
    return P


def mlp_scores(P, X):
    R = rot_flat(X)
    h = np.maximum(0, R @ P["W1"] + P["b1"])
    o = h @ P["W2"] + P["b2"]
    return o.transpose(0, 2, 1).reshape(len(X), 24)


def cv_generic(X, y, fit, score, folds=5):
    idx = np.random.default_rng(1).permutation(len(y))
    pred = np.zeros(len(y), dtype=int)
    for f in range(folds):
        test = idx[f::folds]
        tr = np.setdiff1d(idx, test)
        model = fit(X[tr], y[tr])
        pred[test] = score(model, X[test]).argmax(axis=1)
    return pred
