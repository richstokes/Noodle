# Models, accuracy and training

The technical detail behind Noodle's key and tempo detection. For what changed and when, see [CHANGELOG.md](../CHANGELOG.md).

## Under the hood

- Audio features: 16384-point FFT, peak-based tuning estimate, then a log-frequency spectrogram (144 quarter-tone bands from A1, ~5 frames a second) centred on the recording's own tuning
- Key network: a small convolutional network over that spectrogram. It scores major/minor at each of 72 semitone positions and averages positions an octave apart, so it's the same function in every key. Trained on ~10,500 songs, and each one teaches all twelve keys
- Tempo network: fully connected, input is three autocorrelation tempograms (all frequencies, bass, treble) on a log BPM grid. It picks the tempo region; the exact figure comes from the autocorrelation peak inside that region
- Both networks run in plain Swift with Accelerate. Weights are embedded as generated source files (`KeyNetWeights.swift`, `TempoNetWeights.swift`), so there's no model file to ship
- Live audio comes from a Core Audio process tap on Spotify's processes (hence macOS 14.4+)
- Preview clips and live chunks add to one running total per song (`SongEvidence`), weighted by duration
- Saved state is in `~/Library/Application Support/Noodle/`: `cache-v4.json` (results and running totals) and `corrections.json` (your overrides)

## Accuracy

Key, on well-known songs (my two hand-labelled lists, both preview clips):

| | lead guitar list (26) | pop list (20) |
|---|---|---|
| Audio only | 15 exact, 5 relative | 12 exact, 5 relative |
| With the Hooktheory lookup | 22 exact (85%), 3 relative | 18 exact (90%), 1 relative |

The lookup had 22 of the 26 and 18 of the 20. "Relative" means it said C major for an A minor song or similar: same notes, so the suggested scales still fit.

Key, audio only, on songs the network never saw (a fixed 20% of each dataset, one clip):

| held-out set | songs | exact | relative | wrong |
|---|---|---|---|---|
| Hooktheory (pop, rock, metal, soundtracks) | 1,773 | 68.8% | 12.8% | 11.4% |
| Billboard | 123 | 74.0% | 4.9% | 9.8% |
| KeyFinder (mostly dance) | 182 | 59.3% | 6.0% | 18.7% |
| Beatles | 30 | 76.7% | 0% | 13.3% |

So: about 85-90% when the song is in the lookup table, about 70% (80% counting relatives) when it isn't. How often you land in the table depends on what you listen to. It's mostly popular songs; it had 17% of the older chart and dance songs in the original held-out set.

Names are matched exactly after tidying (case, accents, "The", "&", remaster and live suffixes), then once more ignoring spacing, punctuation and bracketed subtitles. That second pass took the table from 565 to 614 hits on 2,723 test songs, with no wrong songs among the 49 it added. `analyze --lookup eval/billboard.tsv ...` prints what it adds.

The audio numbers are a floor. The label sources only agree with each other ~87% of the time (several expert labels are a semitone off the actual recording), and Deezer sometimes serves a different recording than the one that was annotated.

Tempo, 295 held-out songs: 79.3% right (85.5% on the Harmonix songs, whose labels are cleaner). Most of what's left is half/double, which the app shows as an alternative.

## Training / evaluation

Everything is in `eval/`. The app icon is drawn by `icon/make-icon.swift`. Clips and features are not checked in; they get re-downloaded.

```
python3 -m venv eval/.venv && eval/.venv/bin/pip install numpy torch

# labelled sets -> clips -> features
swift build -c release --product analyze
for s in billboard beatles keyfinder harmonix hooktheory pop guitar; do
  .build/release/analyze --fetch eval/$s.tsv
  .build/release/analyze --dump eval/$s.tsv
done

# train on 80%, report on the held-out 20%
eval/.venv/bin/python eval/train_cnn.py --sets billboard beatles keyfinder hooktheory --width 12 --epochs 20
eval/.venv/bin/python eval/train_tempo.py --hidden 256 --drop 0.4 --epochs 400

# train on everything and write the weights into the app
eval/.venv/bin/python eval/train_cnn.py --sets billboard beatles keyfinder hooktheory --width 12 --epochs 20 --all --export Sources/NoodleCore/KeyNetWeights.swift
eval/.venv/bin/python eval/train_tempo.py --hidden 256 --drop 0.4 --epochs 400 --all --export Sources/NoodleCore/TempoNetWeights.swift

# score the Swift implementation against cached clips
.build/release/analyze --eval eval/guitar.tsv --clips both -v            # audio only
.build/release/analyze --eval eval/guitar.tsv --clips both --known -v    # with the lookup, as the app does
```

Label sources:

- `billboard.tsv` - McGill Billboard annotations (tonic from the annotation, mode from the tonic chord, tempo from bar timestamps). Rebuilt by `eval/make_labels.py`
- `keyfinder.tsv` - Ibrahim Sha'ath's KeyFinder v2 dataset
- `beatles.tsv` - Isophonics reference annotations
- `harmonix.tsv` - Harmonix Set BPMs (tempo only)
- `hooktheory.tsv` - songs from the [Hooktheory dataset](https://github.com/chrisdonahue/sheetsage) whose annotated sections agree on one key, minus anything in the other sets. Rebuilt by `eval/make_hooktheory.py`; `eval/make_key_index.py` builds the app's lookup table from the same download
- `pop.tsv`, `guitar.tsv` - hand-labelled, small, not used for training
- `heldout.tsv` - the held-out 20% of the three key sets, so the Swift CLI can score exactly what the Python split holds out

## Accuracy by genre

Audio-only key, 2,108 held-out songs, genre from Deezer's album tag (`eval/fetch_genres.py`, `eval/genre_report.py`):

| genre | songs | exact | exact + relative | wrong |
|---|---|---|---|---|
| Country | 34 | 94% | 94% | 3% |
| Pop | 436 | 77% | 86% | 8% |
| Rock | 288 | 69% | 80% | 10% |
| Dance | 178 | 69% | 86% | 7% |
| R&B | 67 | 67% | 82% | 12% |
| Alternative | 361 | 66% | 80% | 12% |
| Electro | 284 | 66% | 78% | 12% |
| Films/Games | 122 | 64% | 73% | 17% |
| Rap/Hip Hop | 99 | 61% | 70% | 21% |
| Jazz | 27 | 52% | 63% | 30% |
| Classical | 35 | 51% | 57% | 29% |

Jazz and classical are clearly worse, though on small samples (27 and 35 songs). Both modulate, and the training data has very little of either.

## Scale suggestions

Tested separately from key detection: given the right key, does the app offer the mode the song is annotated in? 1,060 modal songs from Hooktheory (`eval/modes.tsv`, `analyze --scales`, `eval/scale_report.py`):

| annotated mode | songs | audio rule fires | offered, song in the lookup table |
|---|---|---|---|
| Dorian | 455 | 46% | 96% |
| Mixolydian | 378 | 50% | 97% |
| Phrygian | 99 | 36% | 89% |
| Lydian | 111 | 64% | 100% |
| Harmonic minor | 17 | 35% | 100% |

The lookup column is the same source as the labels, so it only shows the table is wired up and the names match; it isn't an independent accuracy figure. When the table knows the mode, that scale is listed first.

From audio alone, on 8,869 plain major/minor songs, the same rule fires wrongly for Dorian on 10% of minor songs, harmonic minor 7%, Phrygian 5%, and for Mixolydian and Lydian on 7% of major songs each. Rock is no worse than average for major keys (12% get some mode) and a bit worse for minor (24% of 59 songs).

What matters is how often a suggestion is right, and modal songs are rare (about 10% of the table), so the false alarms outnumber the hits:

| mode | share of songs | caught | false alarm | right when suggested |
|---|---|---|---|---|
| Dorian | ~10% of minor | 45% | 10% | about 1 in 3 |
| Mixolydian | ~7% of major | 50% | 7% | about 1 in 3 |
| Phrygian | ~2% of minor | 36% | 5% | about 1 in 7 |
| Lydian | ~2% of major | 64% | 7% | about 1 in 7 |

Stricter thresholds cut hits and false alarms together (Lydian at 2.5x: 32% caught, 2.8% false, still about 1 in 5). So Phrygian and Lydian are only shown when the lookup table says so, never guessed from audio. Dorian and Mixolydian are still guessed, worded as "worth a try" and never listed first; the pentatonic and blues scales above them fit either way.

## Things I tried that didn't help

- Better key profiles, chord histograms, chord-transition features, an MLP on top of those: all plateau around 68% on Billboard (profile matching is at 64%)
- Genre as an input: leaning each song towards its genre's usual major/minor split changed held-out exact by +0.3 points (sd 0.6 over 20 splits), which is noise. The model already hears what the genre would tell it
- Bigger networks, ensembles of four, test-time transposition: no change. The networks all miss the same songs
- Hooktheory's tempo (from its beat alignment) in place of the tempo network: slightly worse, its beat unit is often half or double the usual count
- More training songs of the same kind: held-out accuracy is flat from a quarter of the training set (~340 songs, 64.4% exact) to all of it (~1,340 songs, 65.0%). `train_cnn.py --fraction` reproduces this. The limit is what a 30s clip contains and how clean the labels are, not how many songs there are
- AcousticBrainz as a second opinion (key computed from the full track): pooled over many recordings of a song it helped a little, but that needs MusicBrainz's text search, which answers 503 most of the time. Via ISRC it's dependable but only covers ~60% of songs and was right on a third of them. Not worth the dependency
- Rock Corpus for more rock training data: its keys are nominal, not sounding pitch (Billie Jean in G)
- Typo-tolerant and prefix matching against the lookup table: typos found about 20 extra songs in 2,700, mostly misspellings in the test lists that Spotify wouldn't have, and prefix matching paired songs with their remixes and acoustic versions
- Chordonomicon (crowd-sourced chord sheets by Spotify track ID) as a lookup: it only had 6 of the 26 songs on my guitar list, and half of those sheets were transposed away from the recording's key
- Spotify's own key/tempo data: the audio features endpoint has been closed to new developer apps since November 2024, and the desktop app doesn't expose it

## Known gaps

- The accuracy numbers above are for preview clips only. The live listening is not measured: there's no labelled set of full tracks to score it on. Fed through in 20s pieces, the preview clips score about the same as analysed whole, so the path works, but how much hearing the whole song helps is unknown
- Riff-based rock that's neither cleanly major nor minor (Back in Black, Let's Go Crazy) is still shaky
- Songs with no preview on Deezer or iTunes only get analysed from live listening, so nothing shows for the first 20 seconds
- Only works with the Spotify desktop app and Apple Music. Browsers (Spotify web, YouTube) don't send a track-change notification, and macOS's system-wide now-playing info isn't readable by ordinary apps
