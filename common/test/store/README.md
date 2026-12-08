# Store screenshots

App Store screenshots for Blokada 6 (`ios-six`) and Blokada Family
(`ios-family`) at the iPhone Duo sizes, rendered from the real app.

- `sets.dart`: the shots of each listing, in store order: what to seed, what to
  open, and the caption keys.
- `capture.dart`: renders one screen of the app on a Duo screen (outer or inner).
- `frame.dart`: composes a capture with its caption into a store image.
- `captions.dart`: reads the captions from `deps/translate/v6/Store.strings`.

## What is committed

- Committed: the app captures, as goldens in `goldens/` (`capture_test.dart`).
  They are how a UI change shows up in review.
- Not committed: the framed store images. They are rendered on demand.

Family `link` and `lock` are skipped on the outer screen (`overflowsOnDuoOuter`
in `sets.dart`): the app's layout overflows the 678 pt screen.

## Add a shot

1. Add a `StoreShot` row to `sixSet` or `familySet` in `sets.dart`.
2. Add its caption keys (`store six <id> title`, `store six <id> subtitle`,
   `store family <id> title`) to `v6/Store.strings` in the translate repo and
   bump the `deps/translate` submodule.
3. Regenerate the goldens on Linux (below) and review the new PNGs in the PR.

## Goldens

Goldens are compared on Linux only and must be generated on x64 Linux, CI's
architecture: arm64 renders differ by a few pixels. Either run the tests in an
x64 container with the Flutter version from `common/.fvmrc`, from the repo
root:

```bash
docker run --rm --platform linux/amd64 -v "$PWD":/repo -w /repo/common <flutter-image> \
  sh -c 'flutter pub get && flutter test test/store/capture_test.dart --update-goldens'
```

or push without the new golden and commit the test image from the failed CI
run's `golden-failures-*` artifact.

## Render the store images

```bash
make -C common store-screenshots   # PNGs in common/build/store_screenshots/
```

The output is `<app>/en-US/<NN>_<id>_<device>.png`, where `NN` is the shot's
position in its set. Set `STORE_OUT` to write elsewhere. The frames test is
tagged `store` and skipped in a plain `flutter test` (`dart_test.yaml`).
macOS renders text slightly differently from Linux; for the images that go to
the store, run the **Store screenshots** workflow (manual) and download its
`store-screenshots-<run id>` artifact.
