#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DERIVED_DATA_PATH="${DERIVED_DATA_PATH:-$ROOT_DIR/DerivedData}"
PROJECT_PATH="$ROOT_DIR/MacCleaner.xcodeproj"
SCHEME_NAME="${SCHEME_NAME:-MacCleaner}"
DESTINATION="${DESTINATION:-platform=macOS}"
CONFIGURATION="${CONFIGURATION:-Debug}"
APP_NAME="MacCleaner.app"
BUILT_APP="$DERIVED_DATA_PATH/Build/Products/$CONFIGURATION/$APP_NAME"
INSTALLED_APP="${INSTALLED_APP_PATH:-/Applications/$APP_NAME}"

echo "Building $SCHEME_NAME..."
xcodebuild \
  -scheme "$SCHEME_NAME" \
  -project "$PROJECT_PATH" \
  -destination "$DESTINATION" \
  -configuration "$CONFIGURATION" \
  -derivedDataPath "$DERIVED_DATA_PATH" \
  build

if [[ ! -d "$BUILT_APP" ]]; then
  echo "error: built app was not found at $BUILT_APP" >&2
  exit 1
fi

echo "Installing stable Full Disk Access test copy..."
/usr/bin/ditto "$BUILT_APP" "$INSTALLED_APP"
/usr/bin/xattr -dr com.apple.quarantine "$INSTALLED_APP" 2>/dev/null || true

echo "Installed: $INSTALLED_APP"
if /usr/bin/pgrep -x MacCleaner >/dev/null 2>&1; then
  echo "MacCleaner is already running. Quit and reopen /Applications/MacCleaner.app before testing this build."
else
  echo "Launch with: open /Applications/MacCleaner.app"
fi
