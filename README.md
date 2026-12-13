<img src="icon/AppIcon.png" width="128" alt="Noodle icon">

# Noodle

Mac app that watches what Spotify is playing and shows the key, tempo, scales to improvise with and the chords in that key. The scale is drawn on a guitar fretboard, or on a piano keyboard if you flip the Guitar / Piano switch (it remembers which you picked).

<p>
  <img src="screenshots/learning-to-fly.png" width="420" alt="Noodle showing Learning to Fly in G major">
  <img src="screenshots/darker-still.png" width="420" alt="Noodle showing Darker Still in A minor">
</p>

## Install

Download [Noodle.dmg](https://github.com/richstokes/Noodle/releases/latest/download/Noodle.dmg) from the latest release, open it and drag Noodle into Applications. Needs macOS 14.4+ (Apple Silicon or Intel) and the Spotify desktop app.

## Build / run

```
./build-app.sh
```

That builds the app, quits any running copy and launches the new one.

Needs macOS 14.4+ and Xcode (or the command line tools). macOS asks for two permissions:

- Control Spotify: only used to read the song already playing at startup. Track changes after that come from Spotify's own notifications
- System audio recording: lets it hear the song as Spotify plays it (Spotify's output only, via a Core Audio process tap; nothing is written to disk). The build is ad-hoc signed, so macOS may ask again after a rebuild

### Releasing

`scripts/release.sh` builds a universal app, signs it with a Developer ID, notarizes it, and publishes `Noodle.dmg` as a GitHub release. It bumps the patch version from the last `vX.Y.Z` tag by default (`minor`, `major` or an exact version also work), and `--dry-run` stops after making the DMG. One-time setup (certificate and notary credentials) is in the comments at the top of the script.

To test the analysis without the app:

```
swift run -c release analyze "Michael Jackson" "Billie Jean"
```

## How it works

So basically, the app finds out what's playing, gets some audio of it, and two small neural networks work out the key and tempo from that audio. Everything after that is plain music theory.

Step by step, when a song starts:

1. **Spotify says what's playing.** The Spotify desktop app broadcasts a notification on every track change, with the title and artist. No polling, and no Spotify API or login
2. **First guess from preview clips.** The app finds the song on Deezer and iTunes and downloads each one's free 30 second preview. Takes a couple of seconds
3. **Known songs.** If people have already worked the song out by hand, the app uses their key. It carries a table of ~14,000 songs from Hooktheory for this. The steps below still run, for tempo and as the fallback
4. **Key.** The audio is turned into a picture of which pitches are sounding over time. A neural network looks at that picture and scores each of the 24 keys (12 major, 12 minor). Highest score wins, and the scores also give the "% confident" figure
5. **Tempo.** A second, smaller network looks at how the rhythm repeats and decides which tempo range is right (mainly the "is this 70 or 140?" question). The exact BPM is then measured from the audio
6. **Scales, chords and fretboard.** Worked out from the key with ordinary music theory. No AI in this part. Click a scale to see it on the fretboard, or switch to Piano to see it on a keyboard. Tick "One position" to see just the classic first-position box (root on the low E string) and not the whole neck; on piano it shows a single octave. Clicking the relative key under the key name swaps to it
7. **Listening to the real thing.** While the song plays, the app hears Spotify's actual output (see below) and every 20 seconds adds it to what it already knows. The answer firms up as more of the song goes by, and a song with no preview clips still gets analysed
8. **Remembering.** The result is saved per song, so next time it's instant and carries on improving. If you correct the key or flip half/double tempo, that's saved too and always wins

Things worth knowing:

- **It's not a chatbot-style AI.** The two networks are tiny (about 2 MB between them), were trained for this one job, and run on your Mac in a fraction of a second. No API key, no cost, nothing sent to an AI service. The only network traffic is the Deezer/iTunes lookups
- **It's not using the microphone.** It takes Spotify's audio digitally from inside macOS, before it reaches the speakers. Room noise and your own playing aren't picked up, headphones work, other apps aren't captured, and no audio is written to disk
- **It's an estimate.** A song's key is a judgement about which note feels like home, and the audio only shows which notes are playing. See Accuracy below for how often it's right. Of note is that when it's wrong it's often the relative major/minor (C major instead of A minor), where the suggested scales still fit

### Under the hood

- Audio features: 16384-point FFT, peak-based tuning estimate, then a log-frequency spectrogram (144 quarter-tone bands from A1, ~5 frames a second) centred on the recording's own tuning
- Key network: a small convolutional network over that spectrogram. It scores major/minor at each of 72 semitone positions and averages positions an octave apart, so it's the same function in every key. Trained on ~10,500 songs, and each one teaches all twelve keys
- Tempo network: fully connected, input is three autocorrelation tempograms (all frequencies, bass, treble) on a log BPM grid. It picks the tempo region; the exact figure comes from the autocorrelation peak inside that region
- Both networks run in plain Swift with Accelerate. Weights are embedded as generated source files (`KeyNetWeights.swift`, `TempoNetWeights.swift`), so there's no model file to ship
- Live audio comes from a Core Audio process tap on Spotify's processes (hence macOS 14.4+)
- Preview clips and live chunks add to one running total per song (`SongEvidence`), weighted by duration
- Saved state is in `~/Library/Application Support/Noodle/`: `cache-v3.json` (results and running totals) and `corrections.json` (your overrides)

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

## Things I tried that didn't help

- Better key profiles, chord histograms, chord-transition features, an MLP on top of those: all plateau around 68% on Billboard (profile matching is at 64%)
- Bigger networks, ensembles of four, test-time transposition: no change. The networks all miss the same songs
- Hooktheory's tempo (from its beat alignment) in place of the tempo network: slightly worse, its beat unit is often half or double the usual count
- More training songs of the same kind: held-out accuracy is flat from a quarter of the training set (~340 songs, 64.4% exact) to all of it (~1,340 songs, 65.0%). `train_cnn.py --fraction` reproduces this. The limit is what a 30s clip contains and how clean the labels are, not how many songs there are
- AcousticBrainz as a second opinion (key computed from the full track): pooled over many recordings of a song it helped a little, but that needs MusicBrainz's text search, which answers 503 most of the time. Via ISRC it's dependable but only covers ~60% of songs and was right on a third of them. Not worth the dependency
- Rock Corpus for more rock training data: its keys are nominal, not sounding pitch (Billie Jean in G)
- Chordonomicon (crowd-sourced chord sheets by Spotify track ID) as a lookup: it only had 6 of the 26 songs on my guitar list, and half of those sheets were transposed away from the recording's key
- Spotify's own key/tempo data: the audio features endpoint has been closed to new developer apps since November 2024, and the desktop app doesn't expose it

## Known gaps

- The accuracy numbers above are for preview clips only. The live listening is not measured: there's no labelled set of full tracks to score it on. Fed through in 20s pieces, the preview clips score about the same as analysed whole, so the path works, but how much hearing the whole song helps is unknown
- Riff-based rock that's neither cleanly major nor minor (Back in Black, Let's Go Crazy) is still shaky
- Songs with no preview on Deezer or iTunes only get analysed from live listening, so nothing shows for the first 20 seconds
- Only works with the Spotify desktop app. Spotify in a browser and YouTube don't send the track-change notification

## Credits / license of the data

The lookup table (`KnownKeysData.swift`) and `eval/hooktheory.tsv` are derived from the Hooktheory dataset released with [SheetSage](https://github.com/chrisdonahue/sheetsage) (Donahue, Thickstun, Liang), which is CC BY-NC-SA 3.0 and built from user contributions to [Hooktheory](https://www.hooktheory.com). The key network's weights are trained on it too. So those parts are non-commercial, share-alike.
