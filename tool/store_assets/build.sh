#!/usr/bin/env bash
# Rebuilds the Play Store artwork: real Flutter widgets -> UI PNGs -> composed assets.
# Needs: flutter on PATH, node with `playwright` resolvable.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../.." && pwd)"
export FLUTTER_ROOT="${FLUTTER_ROOT:-$(dirname "$(dirname "$(readlink -f "$(command -v flutter)")")")}"
export STORE_UI_OUT="$here/ui"
cd "$repo"
flutter test --no-pub tool/store_assets/render_ui_test.dart
node "$here/compose.js" "$repo/assets/store"
