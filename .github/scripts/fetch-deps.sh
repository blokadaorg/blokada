#!/usr/bin/env bash
# Fetches what the builds read from the submodules, without cloning
# landing-github-pages: that blocklist mirror is 700 MB, and its download was
# the checkout step most likely to be cut off. The builds read one file of
# it, the oisd small list the iOS Safari extension turns into rules (through
# the ios/BlockaWebExtension/Resources/oisd-small.txt symlink), so that file
# alone is downloaded, at the commit the submodule is pinned to.
set -euo pipefail

git submodule update --init --depth 1 deps/translate deps/wireguard-apple

list=mirror/v5/oisd/small/hosts.txt
sha=$(git rev-parse HEAD:deps/landing-github-pages)
mkdir -p "deps/landing-github-pages/$(dirname "$list")"
curl -fsSL --retry 3 -o "deps/landing-github-pages/$list" \
  "https://raw.githubusercontent.com/blokadaorg/landing-github-pages/$sha/$list"
test -s ios/BlockaWebExtension/Resources/oisd-small.txt
