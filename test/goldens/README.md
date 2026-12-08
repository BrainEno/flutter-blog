# test/goldens

The committed structural goldens of the app's core screens (#443).

Each file is the **structure** of one screen: the controls a screen reader
can reach, the words on the screen, the type those words are set in and the
boxes they occupy. The second line of every file says how the screen was set
up - the surface, the text size, the language, the theme, the platform - so a
baseline compared against another setup says so in the first difference
instead of failing with a hundred unrelated lines.

These files are **recorded**, not written by hand. The capture lives in
`test/support/structural_golden.dart` and the list of screens it is taken on
lives in `test/support/structural_golden_screens.dart`; the capture itself is
compared against the file with the same name in this directory.

## Where they come from

This repository's sandbox has no Flutter SDK, so the only machine that can
record a baseline is one that has a Flutter SDK. There are two workflows,
and they are deliberately separate:

- **`.github/workflows/ci.yml`** - the `structural-goldens` job *compares*.
  It reads the baselines committed here and checks them against the
  screens, with `--dart-define=GOLDEN_STRICT=true` so a missing baseline
  is a failure rather than a silence. It holds `contents: read` and
  writes nothing: the thing that judges a baseline should not also be
  able to rewrite it.
- **`.github/workflows/update-goldens.yml`** - the *writer*. It is manual
  (`workflow_dispatch`) and has three stages: `goldens / record` records
  the baselines and uploads them, `goldens / update` is the only stage
  that holds `contents: write` and is the only stage that pushes, and
  `goldens / verify` runs `ci.yml` on the commit the write produced and
  waits for that run. Every step fails hard - a rejected push is an
  error, not a warning.

To record them locally:

```sh
flutter test --dart-define=GOLDEN_UPDATE=true test/widget/structural_golden_test.dart
```

and commit the changes under this directory with the change that caused
them.

## Why not pixels

A pixel golden asks whether the screen still *looks* the same, and the
machine answers: another runner rasterises a glyph a fraction of a pixel
differently and the comparison fails for a reason nobody can act on. A
structural golden asks what is on the screen, and every number in it comes
out of the widget tree, so the same code writes the same file on every
machine. What the pixel layer would still be needed for - gradients,
shadows, the exact arc of a corner, the shape of a glyph - is written down
in `docs/visual-acceptance.md`, together with the three things that have to
be true before that layer can be switched on.
