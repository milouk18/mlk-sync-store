#!/usr/bin/env bash
# Makes shop data with older releases (their own code), for the upgrade
# tests: build/old_data/<commit>/{computer,phone}.sqlite + meta.json.
# Usage: bash tool/make_old_data.sh <commit> [<commit>…]
set -euo pipefail
ROOT=$(pwd)
for SHA in "$@"; do
  S=${SHA:0:7}
  W=/tmp/mlk-old-$S
  git fetch -q --depth=1 origin "$SHA"
  rm -rf "$W"
  git worktree add -f --detach "$W" "$SHA" >/dev/null
  cp "$ROOT/tool/old_data/make_old_data_test.dart" "$W/test/"
  (
    cd "$W"
    flutter pub get >/dev/null
    dart run build_runner build --delete-conflicting-outputs >/dev/null
    MLK_OLD_DATA_OUT="$ROOT/build/old_data/$S" MLK_OLD_COMMIT="$SHA" \
      flutter test --no-pub test/make_old_data_test.dart
  )
  git worktree remove --force "$W"
  ls -la "$ROOT/build/old_data/$S"
done
