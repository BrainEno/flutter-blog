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
record a baseline is one that has a Flutter SDK: the CI job
`structural-goldens` in `.github/workflows/ci.yml`. It compares the
baselines that are committed here, records a fresh set, uploads both as an
artifact, and writes a changed baseline back to the branch.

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
