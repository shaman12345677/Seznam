#!/bin/bash
# Podepíše a notarizuje Seznam.app + DMG (Developer ID + notarytool).
# Výstup mimo Documents: /tmp/seznam-dist/
#
# Credentials: tool/.env.notarize (gitignored) — viz tool/.env.notarize.example
#
# Usage:
#   ./tool/notarize_macos.sh
#   ./tool/notarize_macos.sh --skip-build   # použije už sestavené Release.app
#   ./tool/notarize_macos.sh --upload       # nahraje na GitHub release tag v$VER

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

SKIP_BUILD=0
DO_UPLOAD=0
for arg in "$@"; do
  case "$arg" in
    --skip-build) SKIP_BUILD=1 ;;
    --upload) DO_UPLOAD=1 ;;
  esac
done

if [[ -f "$ROOT/tool/.env.notarize" ]]; then
  # shellcheck disable=SC1091
  set -a
  # shellcheck source=/dev/null
  source "$ROOT/tool/.env.notarize"
  set +a
fi

: "${PODPIS_DIR:?Nastav PODPIS_DIR v tool/.env.notarize}"
: "${APPLE_API_KEY:?Nastav APPLE_API_KEY (cesta k .p8)}"
: "${APPLE_API_KEY_ID:?Nastav APPLE_API_KEY_ID}"
: "${APPLE_API_ISSUER_ID:?Nastav APPLE_API_ISSUER_ID}"
: "${APPLE_TEAM_ID:?Nastav APPLE_TEAM_ID}"
: "${CODESIGN_IDENTITY:?Nastav CODESIGN_IDENTITY (SHA identity)}"

ENTITLEMENTS="$ROOT/macos/Runner/Release.entitlements"
DIST="/tmp/seznam-dist"
BUILT_APP="$ROOT/build/macos/Build/Products/Release/Seznam.app"

if [[ ! -f "$APPLE_API_KEY" ]]; then
  echo "ERROR: chybí API klíč: $APPLE_API_KEY" >&2
  exit 1
fi
if [[ ! -f "$ENTITLEMENTS" ]]; then
  echo "ERROR: chybí entitlements: $ENTITLEMENTS" >&2
  exit 1
fi

VER="$(grep -E '^version:' "$ROOT/pubspec.yaml" | head -1 | sed -E 's/version:[[:space:]]*([0-9]+\.[0-9]+\.[0-9]+).*/\1/')"
if [[ -z "$VER" ]]; then
  echo "ERROR: nepřečetl jsem version z pubspec.yaml" >&2
  exit 1
fi

echo "==> Verze $VER"
rm -rf "$DIST"
mkdir -p "$DIST"

if [[ "$SKIP_BUILD" -eq 0 ]]; then
  echo "==> flutter build macos --release"
  flutter build macos --release
fi

if [[ ! -d "$BUILT_APP" ]]; then
  echo "ERROR: nenalezeno $BUILT_APP" >&2
  exit 1
fi

APP="$DIST/Seznam.app"
echo "==> Kopíruji app do $DIST (mimo Documents)"
ditto "$BUILT_APP" "$APP"
xattr -cr "$APP" || true

echo "==> codesign (Hardened Runtime)"
# Vnitřní frameworky / dyliby nejdřív, pak bundle
find "$APP" -type f \( -name "*.dylib" -o -name "*.so" -o -perm +111 \) 2>/dev/null \
  | while read -r f; do
      # skip non-mach-o
      if file "$f" | grep -q 'Mach-O'; then
        codesign --force --options runtime --timestamp \
          --sign "$CODESIGN_IDENTITY" \
          --entitlements "$ENTITLEMENTS" \
          "$f" 2>/dev/null || true
      fi
    done

# Frameworky a helper apps
find "$APP/Contents" -name "*.framework" -type d 2>/dev/null | while read -r fw; do
  codesign --force --options runtime --timestamp \
    --sign "$CODESIGN_IDENTITY" \
    --entitlements "$ENTITLEMENTS" \
    "$fw" || true
done

codesign --deep --force --options runtime --timestamp \
  --sign "$CODESIGN_IDENTITY" \
  --entitlements "$ENTITLEMENTS" \
  "$APP"

codesign --verify --deep --strict --verbose=2 "$APP"
echo "==> Podpis OK"

NOTARY_ZIP="$DIST/Seznam-notary.zip"
echo "==> Notarizace app (zip)"
rm -f "$NOTARY_ZIP"
ditto -c -k --keepParent "$APP" "$NOTARY_ZIP"

xcrun notarytool submit "$NOTARY_ZIP" \
  --key "$APPLE_API_KEY" \
  --key-id "$APPLE_API_KEY_ID" \
  --issuer "$APPLE_API_ISSUER_ID" \
  --wait

xcrun stapler staple "$APP"
xcrun stapler validate "$APP"
rm -f "$NOTARY_ZIP"

echo "==> Volume ikona"
ICONSET="$DIST/Seznam.iconset"
rm -rf "$ICONSET"
mkdir -p "$ICONSET"
for s in 16 32 128 256 512; do
  sips -z "$s" "$s" "$ROOT/assets/icon/seznam.png" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s * 2)) $((s * 2)) "$ROOT/assets/icon/seznam.png" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$DIST/Seznam.icns"
rm -rf "$ICONSET"

echo "==> DMG"
DMG_STAGE="$DIST/dmg"
DMG="$DIST/Seznam-${VER}-macos.dmg"
rm -rf "$DMG_STAGE" "$DMG" "$DIST/pack.dmg"
mkdir -p "$DMG_STAGE"
ditto "$APP" "$DMG_STAGE/Seznam.app"
ln -sf /Applications "$DMG_STAGE/Applications"

# Unique volume name avoids clash with an already-mounted Seznam-*.dmg
# (hdiutil would otherwise attach as "/Volumes/Seznam 1" while we write to RO /Volumes/Seznam).
VOLNAME="Seznam ${VER}"
ATTACH_OUT="$(mktemp)"
hdiutil create -volname "$VOLNAME" -srcfolder "$DMG_STAGE" -ov -format UDRW "$DIST/pack.dmg"
hdiutil attach -readwrite -noverify "$DIST/pack.dmg" >"$ATTACH_OUT"
DEVICE="$(awk '/\/dev\// {print $1; exit}' "$ATTACH_OUT")"
MOUNT="$(awk -F'\t' '/\/Volumes\//{print $NF; exit}' "$ATTACH_OUT")"
rm -f "$ATTACH_OUT"
if [[ -z "$MOUNT" || ! -d "$MOUNT" ]]; then
  echo "ERROR: nepodařilo se připojit $DIST/pack.dmg" >&2
  exit 1
fi
echo "==> DMG mount: $MOUNT ($DEVICE)"
cp "$DIST/Seznam.icns" "$MOUNT/.VolumeIcon.icns"
SetFile -c icnC "$MOUNT/.VolumeIcon.icns" 2>/dev/null || true
SetFile -a C "$MOUNT" 2>/dev/null || true
sync
hdiutil detach "$DEVICE" || hdiutil detach "$MOUNT" -force
hdiutil convert "$DIST/pack.dmg" -format UDZO -imagekey zlib-level=9 -o "$DMG"
rm -f "$DIST/pack.dmg"
rm -rf "$DMG_STAGE"

echo "==> Notarizace DMG"
xcrun notarytool submit "$DMG" \
  --key "$APPLE_API_KEY" \
  --key-id "$APPLE_API_KEY_ID" \
  --issuer "$APPLE_API_ISSUER_ID" \
  --wait
xcrun stapler staple "$DMG"
xcrun stapler validate "$DMG"

echo "==> Update ZIP (app + aktualizace.sh)"
ZIP="$DIST/Seznam-${VER}-macos.zip"
ZIP_STAGE="$DIST/zip"
rm -rf "$ZIP_STAGE" "$ZIP"
mkdir -p "$ZIP_STAGE"
ditto "$APP" "$ZIP_STAGE/Seznam.app"
cp "$ROOT/tool/aktualizace.sh" "$ZIP_STAGE/"
chmod +x "$ZIP_STAGE/aktualizace.sh"
(
  cd "$ZIP_STAGE"
  zip -ry "$ZIP" Seznam.app aktualizace.sh
)
rm -rf "$ZIP_STAGE"

echo "==> SHA256SUMS (povinné pro auto-update)"
SUMS="$DIST/SHA256SUMS"
{
  shasum -a 256 "$ZIP" | awk '{print $1"  "FILENAME}' FILENAME="$(basename "$ZIP")"
  shasum -a 256 "$DMG" | awk '{print $1"  "FILENAME}' FILENAME="$(basename "$DMG")"
} >"$SUMS"
# Sidecar kvůli starším klientům (volitelné)
shasum -a 256 "$ZIP" | awk '{print $1}' >"${ZIP}.sha256"

echo "==> Ověření Gatekeeper"
spctl --assess --verbose=4 --type execute "$APP" || true

echo ""
echo "Hotovo:"
echo "  $DMG"
echo "  $ZIP"
echo "  $SUMS"
echo "  ${ZIP}.sha256"

if [[ "$DO_UPLOAD" -eq 1 ]]; then
  TAG="v${VER}"
  echo "==> gh release upload $TAG (clobber assetů — tag se nepřesouvá)"
  unset GITHUB_TOKEN GH_TOKEN
  # Merge SHA256SUMS s případným Windows řádkem už na release
  if gh release download "$TAG" --repo shaman12345677/Seznam --pattern SHA256SUMS --dir "$DIST/remote-sums" 2>/dev/null; then
    REMOTE="$DIST/remote-sums/SHA256SUMS"
    if [[ -f "$REMOTE" ]]; then
      echo "==> Merge existujícího SHA256SUMS z release"
      MERGED="$DIST/SHA256SUMS.merged"
      # Zachovej remote řádky, které nejsou macOS assety této verze; přepiš naše.
      awk -v zip="$(basename "$ZIP")" -v dmg="$(basename "$DMG")" '
        NF>=2 {
          name=$2; sub(/^\*/,"",name); n=split(name,a,"/"); name=a[n];
          if (name!=zip && name!=dmg) print
        }
      ' "$REMOTE" >"$MERGED"
      cat "$SUMS" >>"$MERGED"
      mv "$MERGED" "$SUMS"
    fi
  fi
  gh release upload "$TAG" "$DMG" "$ZIP" "$SUMS" "${ZIP}.sha256" \
    --repo shaman12345677/Seznam \
    --clobber
  echo "Nahráno na https://github.com/shaman12345677/Seznam/releases/tag/$TAG"
fi
