#!/usr/bin/env bash
# Build an unsigned iPhone archive or install directly with personal signing.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $(uname -s) != Darwin ]]; then
  echo "The native iOS build requires a Mac with Xcode." >&2
  exit 1
fi
for program in xcodebuild flutter pod; do
  command -v "$program" >/dev/null || { echo "Missing $program" >&2; exit 1; }
done
case "${1:-archive}" in
  install)
    : "${TEAM_ID:?Provide TEAM_ID from your Apple Developer account}"
    : "${BUNDLE_ID:?Provide a personal BUNDLE_ID such as com.yourname.rhythm}"
    : "${DEVICE_ID:?Choose an iPhone ID from flutter devices}"
    [[ "$TEAM_ID" =~ ^[A-Z0-9]{10}$ && "$BUNDLE_ID" =~ ^[a-zA-Z0-9-]+(\.[a-zA-Z0-9-]+)+$ ]] ||
      { echo "Check the Apple team and bundle identifiers." >&2; exit 1; }
    signing=ios/Config/Signing.xcconfig
    if [[ ! -e $signing ]]; then
      cat > "$signing" <<CONFIG
APP_BUNDLE_IDENTIFIER = $BUNDLE_ID
APP_WIDGET_BUNDLE_IDENTIFIER = \$(APP_BUNDLE_IDENTIFIER).OpenStrapWidget
APP_GROUP_IDENTIFIER = group.$BUNDLE_ID
APPLE_DEVELOPMENT_TEAM = $TEAM_ID
CONFIG
    else
      echo "Using the existing $signing. Its identifiers take precedence."
    fi
    flutter pub get
    flutter run --release -d "$DEVICE_ID"
    ;;
  archive)
    flutter pub get
    flutter build ios --release --no-codesign --no-pub
    app=build/ios/iphoneos/Runner.app
    plutil -lint "$app/Info.plist"
    staging=$(mktemp -d "$PWD/build/ios/rhythm.XXXXXX")
    mkdir "$staging/Payload"
    # Per-user resigning changes the bundle ID, which breaks the embedded
    # Watch companion. Leave the original build untouched for direct signing.
    rsync -a --exclude='/Watch/' "$app" "$staging/Payload/Runner.app/"
    (cd "$staging" && zip -qry Rhythm-unsigned.ipa Payload)
    mv "$staging/Rhythm-unsigned.ipa" build/ios/
    unzip -tq build/ios/Rhythm-unsigned.ipa
    echo "Created build/ios/Rhythm-unsigned.ipa. Sign before installing."
    ;;
  *) echo "Usage: bash tool/iphone.sh [archive|install]" >&2; exit 2 ;;
esac
