# Changelog

Newest first. Model changes get their own "Models" entry with what changed in the data or recipe and the before/after numbers.

## Unreleased

Nothing yet.

## 0.1.20 - 2026-12-20

- Fixed Spotify reopening by itself after you quit it while Noodle was open (broken in 0.1.19)

## 0.1.19 - 2026-12-20

- Removed the Refresh button. Noodle now re-checks what's playing by itself when Spotify or Apple Music opens or quits, and whenever you switch back to it. Quitting the player clears the last song

## 0.1.18 - 2026-12-20

- When a song has no preview clip, Noodle now says it's listening to work out the key and shows a progress bar counting down the 20 seconds. Before, it showed one grey line and looked like nothing was happening

## 0.1.17 - 2026-12-20

- Keep on Top: the pin button in the toolbar, or Window > Keep on Top (⌥⌘T), floats Noodle above other apps' windows. Applies to the Chordbook too and is remembered

## 0.1.16 - 2026-12-16

- With Piano selected, chords show on a keyboard instead of a guitar neck, in the pop-up and the Chordbook. The arrows step through inversions, with right-hand fingering
- The Chordbook has its own Guitar / Piano switch. It's the same setting as the main window

## 0.1.15 - 2026-12-16

- Click a chord under "Chords in this key" to see how to play it on guitar, with arrows (or the arrow keys) to step through positions up the neck
- New Chordbook window (Window > Chordbook, ⌘B): look up any root in 17 chord types, whatever song is playing

## 0.1.14 - 2026-12-16

- Notes on the top string no longer touch the controls above the fretboard when scroll bars are always shown

## 0.1.13 - 2026-12-16

- The fretboard now gets the full width of the window. Scales and chords stay underneath it in wide windows instead of moving to a column on the right

## 0.1.12 - 2026-12-15

- Fixed live listening when the Mac's output is an audio interface that also has inputs (a Focusrite Scarlett, for example). Noodle was reading the interface's input channels instead of the player's audio, so it showed "Can't hear Spotify", or would have analysed whatever was plugged into the interface

## 0.1.11 - 2026-12-13

- More songs are found in the lookup table when names differ only in spacing or punctuation ("OneRepublic", "Funkytown", "Y.M.C.A.") or carry a bracketed subtitle ("Kokomo (From The Cocktail Soundtrack)")

### Models

- Lookup table matching: after the exact match fails, a second pass ignores spacing and punctuation, drops bracketed subtitles, and tidies the dataset's own names ("ft-jay-z" suffixes, "%28" codes). The table data is unchanged. On 2,723 songs from the Billboard, KeyFinder, Beatles, Harmonix, guitar and pop lists: found 565 (20.7%) before, 614 (22.5%) after. I read all 49 extra matches and each is the right song. Typo matching (1-2 letters different) and prefix matching were measured and left out: typos mostly caught misspellings in the test lists themselves, and prefixes paired originals with remixes and acoustic versions in other keys. `eval/guitar.tsv` and `eval/pop.tsv` unchanged: 22 exact of 26, 18 exact of 20

## 0.1.10 - 2026-12-13

- The About window links to the GitHub repo
- Local dev builds show the release they are based on (such as 0.1.9-dev) instead of 0.0.0-dev

## 0.1.9 - 2026-12-13

- Installable with Homebrew: `brew install --cask richstokes/tap/noodle`. The release script keeps the cask up to date

## 0.1.8 - 2026-12-12

- Fixed live listening reading audio at the wrong sample rate when the output device and the audio tap disagree (e.g. 44.1 kHz speakers). Every pitch was heard about a semitone and a half sharp and the tempo about 9% fast, so the more of a song Noodle heard, the more it drifted to the wrong key. Darker Still went from A minor (clips) to Bb minor (after live audio); it now stays A minor
- Saved results are reset (new cache file), since anything with live audio in it was affected. Your key and tempo corrections are kept

### Models

- 2026-12-12 - Live audio: sample rate now comes from the capture device, with a timing check on how fast frames arrive. Networks and preview-clip results unchanged. Live listening still has no accuracy number of its own

## 0.1.7 - 2026-12-12

- Pinned scales no longer jump to the top or become the default. They're always in the list, after the scales the song suggests

## 0.1.6 - 2026-12-12

- Settings (⌘, or the gear in the toolbar): pin scales you always want to see. Pinned scales go to the top of "Scales to try" for every song in a matching key, so the first one is what the fretboard shows. Display only; it doesn't touch key detection

## 0.1.5 - 2026-12-12

- Tidier window: song title and artist in the title bar with Refresh and Re-analyse as toolbar buttons, sections grouped into panels
- Click the key name to change it. The label above says whether it's a guess (with how sure), worked out by hand, or your pick
- Fretboard drawn as a neck (board, solid nut, soft inlays) with a fade where it scrolls on
- "Notes in the song" and the "Based on" line moved into a Details section, closed by default
- The blues scale's b5 is spelled as a flat (Eb in A blues, not D#)

## 0.1.4 - 2026-12-12

- Phrygian and Lydian are now only shown for songs annotated that way. Guessed from audio they were wrong about 6 times in 7
- Dorian and Mixolydian guesses are worded as "worth a try", since they're right about 1 time in 3

### Models

- 2026-12-12 - Scale suggestions: removed audio-based Phrygian and Lydian detection (5% and 7% false alarms against ~2% of songs really being in those modes). Dorian, Mixolydian and harmonic minor rules unchanged. Networks unchanged

## 0.1.3 - 2026-12-12

- Known songs now show the mode people annotated them in (Dorian, Mixolydian, Phrygian, Lydian, harmonic minor), listed first
- Phrygian and Lydian added as scales, suggested when their characteristic note stands out in the audio

### Models

- 2026-12-12 - Lookup table (`KnownKeysData.swift`) now carries each song's annotated mode; 1,484 of the 14,236 songs are modal. No change to keys
- 2026-12-12 - Scale suggestions from audio: Phrygian (b2 over 2) and Lydian (#4 over 4) use the same rule as Dorian and Mixolydian. On annotated modal songs with the right key they're offered 36% and 64% of the time; on plain songs they show up wrongly 5% and 7% of the time. Networks unchanged

## 0.1.2 - 2026-12-12

- Apple Music support: works the same as Spotify (track changes, lookup, preview clips, live listening). Whichever player starts playing takes over the window. Track detection is tested with simulated notifications; live listening hasn't been tried against the real Music app yet

## 0.1.1 - 2026-12-12

- Fretboard scrolls sideways up to fret 24 (15 frets visible by default)
- "One position" toggle: just the first-position box on guitar, one octave on piano
- Guitar / Piano toggle, remembered between launches
- Relative key under the key name is clickable
- Window is resizable; scales and chords move beside the fretboard when it's wide
- Fixed the top of the fretboard being cut off
- Known-song lookup: keys for ~14,000 songs from the Hooktheory dataset are used ahead of the audio model. Key on the hand-labelled lists went from 15/26 to 22/26 exact (guitar) and 12/20 to 18/20 (pop)
- README split up: technical detail moved to docs/MODELS.md, history to this file

### Models

- 2026-12-12 - Key network retrained with ~8,900 Hooktheory songs added to Billboard, Beatles and KeyFinder (~10,500 songs, same architecture, width 12, 20 epochs). Held-out exact, one clip: Hooktheory 65.0% → 68.8%, Billboard 69.9% → 74.0%, Beatles 73.3% → 76.7%, KeyFinder 60.4% → 59.3%. On the hand-labelled lists (audio only, both clips) it's a song worse on each, 16 → 15 of 26 and 13 → 12 of 20, though the old model had trained on some of those songs
- Tempo network unchanged

## 0.1.0 - 2026-12-12

First release.

- Reads the playing track from the Spotify desktop app
- Key and tempo from Deezer/iTunes preview clips, refined from Spotify's own audio while the song plays
- Scale suggestions, chords in the key, fretboard
- Key and half/double tempo corrections remembered per song

### Models

- Key network: octave-folding CNN on a log-frequency spectrogram, trained on Billboard, Beatles and KeyFinder (~1,700 songs). Held-out, both clips: 66.9% exact, MIREX 0.743, against 53.4% for the profile matching it replaced
- Tempo network: MLP over autocorrelation tempograms, trained on Billboard and Harmonix. Held-out: 79.3% right, up from 74.2% without it
