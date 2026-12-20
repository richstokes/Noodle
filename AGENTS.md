# Notes for agents

Noodle is a SwiftPM Mac app: `NoodleCore` (analysis), `Noodle` (SwiftUI app), `analyze` (CLI and eval harness). Training code is in `eval/`. See `docs/MODELS.md` for how detection works.

## Rules

- Push to `main`. No feature branches
- Add a line to `CHANGELOG.md` under "Unreleased" for anything a user would notice
- Log every change to the models in `CHANGELOG.md` under "Models". That means new weights (`KeyNetWeights.swift`, `TempoNetWeights.swift`), training data, the training recipe, the audio features, or the lookup table (`KnownKeysData.swift`). Say what changed and give before/after numbers on the held-out sets and on `eval/guitar.tsv` and `eval/pop.tsv`. If the numbers in `docs/MODELS.md` moved, update them too
- Don't ship new weights without scoring them first (commands are in `docs/MODELS.md`). A model that's worse on held-out songs doesn't go in
- After committing and pushing changes to `main`, run `scripts/release.sh` to publish a new build (patch bump by default). Docs-only changes don't need a release. It moves the "Unreleased" changelog entries under the new version itself, so don't do that by hand. The script also updates the Homebrew cask in `richstokes/homebrew-tap`; if that step warns, run `scripts/update-cask.sh <version>`

## Checking your work

- `swift test` checks every chord shape in `Chords.swift` for right notes and playable fingers. Run it after touching the shapes
- `./build-app.sh` builds and relaunches the app
- `swift build -c release --product analyze && .build/release/analyze --eval eval/guitar.tsv --clips both --known` scores the hand-labelled guitar list the way the app behaves. Needs the clips fetched first
- `open -n --env NOODLE_SKIP_CLIPS=1 dist/Noodle.app` runs the app as if no song had a preview clip, to see the listening-only path. Hit Re-analyse if the song is already cached
- The weights and lookup table files are generated. Don't edit them by hand
