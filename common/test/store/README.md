# Store screenshots

App Store screenshots for Blokada 6 (`ios-six`) and Blokada Family
(`ios-family`) at the iPhone Duo sizes, rendered from the real app.

- `sets.dart`: the shots of each listing, in store order: what to seed, what to
  open, and the caption keys.
- `capture.dart`: renders one screen of the app on a Duo screen (outer or inner).
- `frame.dart`: composes a capture with its caption into a store image.
- `showcase.dart`: the example data the shots show.
- `captions.dart`: reads the captions from `deps/translate/v6/Store.strings`.

## What is committed

- Committed: the app captures, as goldens in `goldens/` (`capture_test.dart`).
  They are how a UI change shows up in review.
- Not committed: the framed store images. They are rendered on demand.

Targets: the Duo outer screen, the inner screen in portrait, and the inner
screen in landscape (`duo_inner_land`, 867 pt wide for the app), where the app
shows two panes: shots open a detail beside its list where one exists.
`make store-screenshots` renders only the outer and portrait inner screens
(`publishedTargets` in `frame.dart`); landscape waits for a wide Home layout,
and its captures are still checked as goldens.

Shots the app's layout overflows are skipped (`appOverflows` in `sets.dart`):
Family `link` and `lock` on the outer and landscape inner screens (too short),
and Family `home` on the landscape inner screen (its two device columns need
1000 pt).

The shots use store-only showcase data (`showcase.dart`, served by
`ShowcaseHttpChannel`): a busier, brand-free day than the golden fixtures in
`test/golden/`, which stay as they are.

## Add a shot

1. Add a `StoreShot` row to `sixSet` or `familySet` in `sets.dart`.
2. Add its caption keys (`store six <id> title`, `store six <id> subtitle`,
   `store family <id> title`) to `v6/Store.strings` in the translate repo and
   bump the `deps/translate` submodule.
3. Regenerate the goldens on Linux (below) and review the new PNGs in the PR.

## Goldens

Goldens are compared on Linux only and must be generated on x64 Linux, CI's
architecture: arm64 renders differ by a few pixels. No official image for the
Flutter version in `common/.fvmrc` (3.44.6) is published: run an x64 Flutter
image (`docker run --platform linux/amd64`) and check out that Flutter version
inside it, then `flutter test test/store/capture_test.dart --update-goldens`,
or push without the new golden and commit the test image from the failed CI
run's `golden-failures-*` artifact (it includes store failures).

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
