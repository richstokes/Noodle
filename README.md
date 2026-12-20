<img src="icon/AppIcon.png" width="128" alt="Noodle icon">

# Noodle

Mac app that watches what Spotify or Apple Music is playing and shows the key, tempo, scales to improvise with and the chords in that key. The scale is drawn on a guitar fretboard, or on a piano keyboard.

<p>
  <img src="screenshots/guitar.png" width="420" alt="Noodle showing Separate Ways in E minor on the guitar neck">
  <img src="screenshots/piano.png" width="420" alt="Noodle showing the same scale on a piano keyboard">
</p>

## Install

With Homebrew:

```
brew install --cask richstokes/tap/noodle
```

Recent Homebrew versions ask you to trust a third-party tap first; if it says so, run `brew trust richstokes/tap` and try again.  

To update: `brew update && brew upgrade --cask noodle`.

Or by hand: download [Noodle.dmg](https://github.com/richstokes/Noodle/releases/latest/download/Noodle.dmg) from the latest release, open it and drag Noodle into Applications.

macOS asks for two permissions:

- Control Spotify / Music: only used to read the song already playing at startup
- System audio recording: lets it hear the song as it plays. The player's output only, never the microphone, and nothing is written to disk

## Using it

Play something in Spotify or Apple Music. Whichever one is playing takes over the window. Noodle shows the key and tempo within a couple of seconds and firms them up as the song plays.

- Scales go beyond pentatonic and major/minor. For known songs you get the mode people annotated (Dorian, Mixolydian, Phrygian, Lydian, harmonic minor). For other songs Dorian and Mixolydian are suggested as "worth a try" when the audio hints at them
- Click a scale to see it on the fretboard. The neck scrolls sideways up to fret 24
- Guitar / Piano swaps the fretboard for a keyboard
- Click a chord to see how to play it. The arrows step through positions up the neck, or inversions if you've picked Piano
- The pin button (or Window > Keep on Top, ⌥⌘T) keeps Noodle above other windows while you play along
- Window > Chordbook (⌘B) looks up any chord, whatever is playing
- "One position" shows just the classic first-position box (one octave on piano)
- Click the relative key under the key name to switch to it
- Settings (⌘,) lets you pin scales you always want, e.g. harmonic minor. They're always in the list for songs in a matching key
- Click the key name to pick any key by hand, and the line under the tempo flips half/double time. Both are remembered per song

## How it works

1. Spotify's desktop app and Apple Music both announce each track change, so Noodle knows the title and artist. No API or login
2. If people have already worked the song out by hand, Noodle uses their key. It carries a table of ~14,000 songs from Hooktheory for this
3. Otherwise two small neural networks work out the key and tempo from audio: first from the free 30 second previews on Deezer and iTunes, then from the player's own output while the song plays
4. Scales, chords and the fretboard are plain music theory worked out from the key

The networks are tiny (about 2 MB), run on your Mac, and need no API key. The only network traffic is the Deezer/iTunes lookups.

How good is it? About 85-90% exact on the key when the song is in the lookup table, and about 70% when it isn't (80% counting the relative major/minor, where the scales still fit). Tempo is right about 79% of the time, and most misses are half/double. Detail in [docs/MODELS.md](docs/MODELS.md).

## Build / run

```
./build-app.sh
```

Builds the app, quits any running copy and launches the new one. Needs Xcode or the command line tools. The build is ad-hoc signed, so macOS may ask for the audio permission again after a rebuild.

To test the analysis without the app:

```
swift run -c release analyze "Michael Jackson" "Billie Jean"
```

`scripts/release.sh` builds, signs, notarizes and publishes `Noodle.dmg` as a GitHub release, then updates the Homebrew cask in [richstokes/homebrew-tap](https://github.com/richstokes/homebrew-tap) (patch bump by default; setup notes are at the top of the script).

## More

- [CHANGELOG.md](CHANGELOG.md) - what changed, including every change to the models
- [docs/MODELS.md](docs/MODELS.md) - how the detection works, accuracy tables, training and evaluation, things that didn't help, known gaps
- [AGENTS.md](AGENTS.md) - notes for AI agents working on the repo

## Credits / license of the data

The lookup table (`KnownKeysData.swift`) and `eval/hooktheory.tsv` are derived from the Hooktheory dataset released with [SheetSage](https://github.com/chrisdonahue/sheetsage) (Donahue, Thickstun, Liang), which is CC BY-NC-SA 3.0 and built from user contributions to [Hooktheory](https://www.hooktheory.com). The key network's weights are trained on it too. So those parts are non-commercial, share-alike.
