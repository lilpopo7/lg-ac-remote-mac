#!/bin/bash
# Builds AC Remote (Release) and installs it to /Applications.
#
#   ./scripts/install.sh
#
# Needs Xcode and a filled-in Local.xcconfig (see docs/SETUP.md).
set -euo pipefail
cd "$(dirname "$0")/.."

if [ ! -f Local.xcconfig ]; then
  echo "✗ Local.xcconfig is missing. Copy Local.xcconfig.example to Local.xcconfig and fill it in (docs/SETUP.md, step 2)." >&2
  exit 1
fi

# Use full Xcode even if the command-line tools are selected.
if [ -d /Applications/Xcode.app ]; then export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer; fi

BUILD_DIR="$(mktemp -d -t acremote-build)"
APP="$BUILD_DIR/Build/Products/Release/AC Remote.app"
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
trap 'rm -rf "$BUILD_DIR"' EXIT

echo "Building… (the first build takes a minute or two)"
if ! xcodebuild -project ACWidget.xcodeproj -scheme ACWidget -configuration Release \
      -derivedDataPath "$BUILD_DIR" -allowProvisioningUpdates build > "$BUILD_DIR/build.log" 2>&1; then
  grep -E "error:" "$BUILD_DIR/build.log" | sort -u | head -20 >&2
  echo "✗ Build failed; nothing was installed. Full log: run the xcodebuild command above without '> build.log'." >&2
  trap - EXIT
  exit 1
fi
[ -x "$APP/Contents/MacOS/AC Remote" ] || { echo "✗ Build produced no app; nothing was installed." >&2; exit 1; }

echo "Installing to /Applications…"
osascript -e 'tell application "AC Remote" to quit' >/dev/null 2>&1 || true
sleep 1
rm -rf "/Applications/AC Remote.app"
ditto "$APP" "/Applications/AC Remote.app"

# Make sure macOS only knows about the installed copy (a second registered copy can keep an old widget on screen).
"$LSREGISTER" -u "$APP" >/dev/null 2>&1 || true
"$LSREGISTER" -f "/Applications/AC Remote.app"
pkill -f ACWidgetExtension >/dev/null 2>&1 || true

open "/Applications/AC Remote.app"
echo "✓ Installed and opened AC Remote. Look for the AC icon in the menu bar."
