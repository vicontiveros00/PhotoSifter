#!/bin/zsh
# Rebuilds PhotoSifter-iOS and reinstalls it on the connected iPhone,
# refreshing the free-personal-team signing certificate (7-day expiry).
set -euo pipefail
cd "$(dirname "$0")"

DEVICE_ID="${PHOTOSIFTER_DEVICE:-}"

if [[ -z "$DEVICE_ID" ]]; then
  # Pick the first connected physical device automatically (identifier looks like a UDID).
  DEVICE_ID="$(xcrun devicectl list devices 2>/dev/null \
    | grep 'physical' \
    | grep -oE '[0-9A-Fa-f]{8}-[0-9A-Fa-f]{16}' \
    | head -1)" || true
fi

if [[ -z "$DEVICE_ID" ]]; then
  echo "No physical iOS device found. Connect your iPhone and trust this Mac." >&2
  exit 1
fi

echo "==> Device: $DEVICE_ID"
echo "==> Building (signing refreshed automatically)…"
xcodebuild \
  -project PhotoSifter.xcodeproj \
  -scheme PhotoSifter-iOS \
  -destination "id=$DEVICE_ID" \
  -allowProvisioningUpdates \
  -derivedDataPath build/dd \
  build

APP="build/dd/Build/Products/Debug-iphoneos/PhotoSifter-iOS.app"
echo "==> Installing on device…"
xcrun devicectl device install app --device "$DEVICE_ID" "$APP" >/dev/null

echo "==> Done. PhotoSifter is up to date with a fresh certificate (valid ~7 days)."
