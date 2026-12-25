# BlockaWeb Safari extension

- Checks: `make test` (popup logic) and `make e2e` (Playwright, WebKit). Look at the screenshots in `tests/ui/screenshots/` after UI changes.
- Status rules live in `Resources/popup-logic.js`. The product rules are in `docs/domain/v6/browser-extension.md`.
- Blocking rules are generated: never edit `Resources/oisd-small.json`, run `make gen-rules`. Its input is a symlink into `deps/landing-github-pages`, so initialize submodules first.
- `Resources/_locales/en/messages.json` is the source. Add, rename or remove a key in every language file in the same change.
- The popup uses ES modules, so open it through an HTTP server, not from disk.
