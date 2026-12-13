"""Trains the key-detection network on log-frequency spectrograms from `analyze --dump`.

  eval/.venv/bin/python eval/train_cnn.py --sets billboard beatles keyfinder --epochs 80

Splits each set 80/20 (fixed seed), reports held-out accuracy per set plus the
hand-labelled pop/guitar sets, and can write the weights for the Swift app.
"""
import argparse, json, struct, sys, time
import numpy as np
import torch
import torch.nn as nn
import torch.nn.functional as F

sys.path.insert(0, "eval")
from experiment import relation, summarize, fmt

BINS = 144


def load_spec(name):
    labels = [l.rstrip("\n").split("\t") for l in open(f"eval/features/{name}.labels.tsv", encoding="utf-8")]
    blob = np.fromfile(f"eval/features/{name}.spec.f32", dtype=np.float32)
    songs, pos = [], 0
    for l in labels:
        t = int(l[6])
        songs.append(np.log1p(blob[pos:pos + t * BINS].reshape(t, BINS)))
        pos += t * BINS
    assert pos == len(blob), name
    y = np.array([int(l[1]) + 12 * int(l[2]) for l in labels])
    return songs, y, [l[5] for l in labels]


def shift(spec, semitones):
    """Transpose by moving the spectrogram along the frequency axis (2 bins a semitone)."""
    k = 2 * semitones
    out = np.zeros_like(spec)
    if k > 0:
        out[:, k:] = spec[:, :-k]
    elif k < 0:
        out[:, :k] = spec[:, -k:]
    else:
        out[:] = spec
    return out


class KeyNet(nn.Module):
    """Convolutional over time and pitch, never pooling pitch below one bin per
    semitone. The head gives a (major, minor) score at every semitone position;
    positions an octave apart are averaged, so the network is the same function
    for every key and each training song teaches all twelve."""

    def __init__(self, width=8, drop=0.2):
        super().__init__()
        w = width
        def block(i, o, k):
            return nn.Sequential(nn.Conv2d(i, o, k, padding=(k[0] // 2, k[1] // 2), bias=False), nn.BatchNorm2d(o), nn.ELU())
        self.features = nn.Sequential(
            block(1, w, (5, 5)), block(w, w, (3, 3)), nn.MaxPool2d((2, 2)), nn.Dropout2d(drop),   # -> semitones
            block(w, 2 * w, (3, 13)), block(2 * w, 2 * w, (3, 13)), nn.MaxPool2d((2, 1)), nn.Dropout2d(drop),
            block(2 * w, 4 * w, (3, 25)), nn.MaxPool2d((2, 1)), nn.Dropout2d(drop),
            block(4 * w, 4 * w, (3, 25)), nn.Dropout2d(drop),
        )
        self.head = nn.Conv2d(4 * w, 2, 1)

    def forward(self, x):  # x: batch x 1 x time x 144
        o = self.head(self.features(x)).mean(dim=2)        # batch x 2 x 72 semitones from A1
        o = o.reshape(o.shape[0], 2, 6, 12).mean(dim=2)    # fold octaves: index 0 = A
        o = torch.roll(o, shifts=9, dims=2)                # index 0 = C
        return o.reshape(o.shape[0], 24)                   # 0-11 major, 12-23 minor


def batches(songs, y, idx, crop, rng, train):
    order = rng.permutation(idx) if train else idx
    for i in range(0, len(order), 32):
        xs, ys = [], []
        for j in order[i:i + 32]:
            s, label = songs[j], y[j]
            if train:
                k = int(rng.integers(-4, 8))
                s = shift(s, k)
                label = (label % 12 + k) % 12 + 12 * (label // 12)
                t0 = int(rng.integers(0, max(1, len(s) - crop + 1)))
                s = s[t0:t0 + crop]
            if len(s) < crop:
                s = np.pad(s, ((0, crop - len(s)), (0, 0)))
            xs.append(s[:crop] if train else s[:160])
            ys.append(label)
        if not train:  # pad to a common length for batching
            m = max(len(x) for x in xs)
            xs = [np.pad(x, ((0, m - len(x)), (0, 0))) for x in xs]
        yield torch.from_numpy(np.stack(xs))[:, None], torch.tensor(ys)


def predict(model, songs, dev, tta=(0,)):
    """Key logits per song. With several `tta` shifts the clip is transposed by
    each, scored, and the scores rotated back and averaged."""
    model.eval()
    out = []
    with torch.no_grad():
        for s in songs:
            x = torch.from_numpy(np.stack([shift(s, k) for k in tta]))[:, None].to(dev)
            logits = model(x).cpu().numpy().reshape(len(tta), 2, 12)
            out.append(np.mean([np.roll(l, -k, axis=1) for l, k in zip(logits, tta)], axis=0).reshape(24))
    return np.stack(out)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--sets", nargs="+", default=["billboard", "beatles"])
    ap.add_argument("--epochs", type=int, default=60)
    ap.add_argument("--width", type=int, default=8)
    ap.add_argument("--drop", type=float, default=0.2)
    ap.add_argument("--crop", type=int, default=96)
    ap.add_argument("--lr", type=float, default=2e-3)
    ap.add_argument("--all", action="store_true", help="train on everything (no held-out split)")
    ap.add_argument("--export", help="write weights to this file for the Swift app")
    ap.add_argument("--save-logits", help="save held-out logits (npz) for ensembling experiments")
    ap.add_argument("--seed", type=int, default=0)
    ap.add_argument("--test-only", nargs="*", default=[], help="sets to score on their held-out 20% without training on them")
    ap.add_argument("--fraction", type=float, default=1.0, help="train on this share of the training songs (learning curve)")
    a = ap.parse_args()

    torch.manual_seed(a.seed)
    rng = np.random.default_rng(a.seed)
    dev = torch.device("mps" if torch.backends.mps.is_available() else "cpu")

    songs, ys, src, test_mask = [], [], [], []
    for name in a.sets + a.test_only:
        s, y, _ = load_spec(name)
        split = np.random.default_rng(42).permutation(len(y))  # same split every run
        held = np.zeros(len(y), bool)
        held[split[: len(y) // 5]] = True
        songs += s; ys += list(y); src += [name] * len(y); test_mask += list(held)
    y = np.array(ys); src = np.array(src); test_mask = np.array(test_mask)
    train_idx = np.arange(len(y)) if a.all else np.where(~test_mask & ~np.isin(src, a.test_only))[0]
    if a.fraction < 1:
        train_idx = np.random.default_rng(7).permutation(train_idx)[: int(len(train_idx) * a.fraction)]
    test_idx = np.where(test_mask)[0]
    external = {n: load_spec(n) for n in ("pop", "guitar")}
    print(f"{len(train_idx)} train, {len(test_idx)} held out, minor share {np.mean(y >= 12):.2f}, device {dev}", flush=True)

    model = KeyNet(a.width, a.drop).to(dev)
    print("parameters:", sum(p.numel() for p in model.parameters()))
    opt = torch.optim.AdamW(model.parameters(), lr=a.lr, weight_decay=1e-3)
    sched = torch.optim.lr_scheduler.OneCycleLR(opt, max_lr=a.lr, total_steps=a.epochs * (len(train_idx) // 32 + 1))

    def evaluate(tag):
        logits = predict(model, [songs[i] for i in test_idx], dev)
        pred = logits.argmax(1)
        line = ""
        for name in a.sets + a.test_only:
            m = src[test_idx] == name
            if m.sum():
                c, mirex = summarize(pred[m], y[test_idx][m])
                line += f"\n   {name:10s} n={m.sum():4d} {fmt(c, mirex, m.sum())}"
        c, mirex = summarize(pred, y[test_idx])
        line += f"\n   {'held-out':10s} n={len(test_idx):4d} {fmt(c, mirex, len(test_idx))}"
        for name, (ss, yy, _) in external.items():
            cc, mm = summarize(predict(model, ss, dev).argmax(1), yy)
            line += f"\n   {name:10s} n={len(yy):4d} {fmt(cc, mm, len(yy))}"
        print(tag + line, flush=True)
        return logits

    t = time.time()
    for ep in range(1, a.epochs + 1):
        model.train()
        total, n = 0.0, 0
        for x, target in batches(songs, y, train_idx, a.crop, rng, True):
            x, target = x.to(dev), target.to(dev)
            loss = F.cross_entropy(model(x), target, label_smoothing=0.1)
            opt.zero_grad(); loss.backward(); opt.step(); sched.step()
            total += loss.item() * len(x); n += len(x)
        if ep % 10 == 0 or ep == a.epochs:
            evaluate(f"epoch {ep} loss {total / n:.3f} ({time.time() - t:.0f}s)")

    logits = evaluate("final")
    if a.save_logits:
        tta = predict(model, [songs[i] for i in test_idx], dev, tta=(-2, -1, 0, 1, 2))
        ext = {f"{n}_{k}": v for n, (ss, yy, _) in external.items()
               for k, v in (("logits", predict(model, ss, dev)), ("tta", predict(model, ss, dev, tta=(-2, -1, 0, 1, 2))), ("y", yy))}
        np.savez(a.save_logits, logits=logits, tta=tta, y=y[test_idx], src=src[test_idx], idx=test_idx, **ext)
    if a.export:
        export(model, a.export)


def export(model, path):
    """Folds batch norm into the convolutions and writes the weights as a Swift
    source file (base64 of a flat binary) so the app needs no resource bundle.
    Binary: layer count, then per layer 7 ints (out, in, kh, kw, pool time,
    pool freq, elu) + weights + bias, all little endian."""
    import base64
    model = model.cpu().eval()
    layers = []
    mods = list(model.features)
    for i, m in enumerate(mods):
        if isinstance(m, nn.Sequential):
            conv, bn = m[0], m[1]
            scale = bn.weight / torch.sqrt(bn.running_var + bn.eps)
            w = conv.weight * scale[:, None, None, None]
            b = bn.bias - bn.running_mean * scale
            pool = (1, 1)
            if i + 1 < len(mods) and isinstance(mods[i + 1], nn.MaxPool2d):
                pool = mods[i + 1].kernel_size
            layers.append((w.detach().numpy(), b.detach().numpy(), pool, 1))
    layers.append((model.head.weight.detach().numpy(), model.head.bias.detach().numpy(), (1, 1), 0))
    blob = struct.pack("<i", len(layers))
    for w, b, pool, elu in layers:
        blob += struct.pack("<7i", *w.shape, pool[0], pool[1], elu)
        blob += w.astype("<f4").tobytes() + b.astype("<f4").tobytes()
    with open(path, "w") as f:
        f.write("// Generated by eval/train_cnn.py --export. Do not edit.\n")
        f.write("enum KeyNetWeights {\n    static let base64 = \"" + base64.b64encode(blob).decode() + "\"\n}\n")
    print("exported", path, sum(w.size + b.size for w, b, _, _ in layers), "weights,", len(blob) // 1024, "KB")


if __name__ == "__main__":
    main()
