"""Looks up a genre for every held-out song (Deezer search, then the album's genre).

  eval/.venv/bin/python eval/fetch_genres.py out.json

Used by eval/genre_report.py to break accuracy down by genre. Resumable.
"""
import json, os, sys, time, urllib.parse, urllib.request
import numpy as np

SETS = ["billboard", "beatles", "keyfinder", "hooktheory"]
out = sys.argv[1]
done = json.load(open(out)) if os.path.exists(out) else {}

def get(url):
    for attempt in range(4):
        try:
            req = urllib.request.Request(url, headers={"User-Agent": "key-eval/1.0"})
            d = json.load(urllib.request.urlopen(req, timeout=15))
            if "error" in d and d["error"].get("code") == 4:      # quota: wait and retry
                time.sleep(2); continue
            return d
        except Exception:
            time.sleep(1 + attempt)
    return {}

names = []
for name in SETS:
    rows = [l.rstrip("\n").split("\t") for l in open(f"eval/features/{name}.labels.tsv", encoding="utf-8")]
    held = np.random.default_rng(42).permutation(len(rows))[: len(rows) // 5]
    names += [rows[i][5] for i in held]

for n, full in enumerate(names):
    if full in done:
        continue
    artist, _, title = full.partition(" - ")
    q = urllib.parse.quote(f'artist:"{artist}" track:"{title}"')
    hits = get(f"https://api.deezer.com/search?q={q}&limit=1").get("data") or \
           get(f"https://api.deezer.com/search?q={urllib.parse.quote(artist + ' ' + title)}&limit=1").get("data") or []
    genres = []
    if hits:
        album = get(f"https://api.deezer.com/album/{hits[0]['album']['id']}")
        genres = [g["name"] for g in (album.get("genres") or {}).get("data", [])]
    done[full] = genres
    time.sleep(0.12)
    if n % 100 == 0:
        json.dump(done, open(out, "w"))
        print(n, len(names), full, genres, flush=True)
json.dump(done, open(out, "w"))
print("done", len(done))
