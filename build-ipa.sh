#!/bin/zsh
# Builds PhotoSifter for iOS and produces an unsigned IPA on the Desktop,
# ready to sideload via AltStore (AltStore signs it on-device).
set -euo pipefail
cd "$(dirname "$0")"

ARCHIVE="build/PhotoSifter-iOS.xcarchive"
IPADIR="build/ipa"
OUT="$HOME/Desktop/PhotoSifter.ipa"

echo "==> Archiving PhotoSifter-iOS (unsigned)…"
rm -rf "$ARCHIVE" "$IPADIR"
xcodebuild \
  -project PhotoSifter.xcodeproj \
  -scheme PhotoSifter-iOS \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -archivePath "$ARCHIVE" \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY= \
  archive

APP="$ARCHIVE/Products/Applications/PhotoSifter-iOS.app"
if [[ ! -d "$APP" ]]; then
  echo "Archive does not contain the app bundle:" >&2
  ls -R "$ARCHIVE/Products" || true
  exit 1
fi

echo "==> Packaging IPA…"
mkdir -p "$IPADIR/Payload"
cp -R "$APP" "$IPADIR/Payload/"
(cd "$IPADIR" && zip -qry PhotoSifter.ipa Payload)

cp "$IPADIR/PhotoSifter.ipa" "$OUT"
echo "==> Done: $OUT"
lipo -info "$APP/PhotoSifter-iOS" 2>/dev/null || true
