#!/bin/bash
#
# Builds AllowAnywhere.app (universal binary) without Xcode projects.
#
#   ./scripts/build.sh                # ad-hoc signed, for local use
#   CODESIGN_IDENTITY="Developer ID Application: ..." ./scripts/build.sh   # release-style signing
#
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="AllowAnywhere"
BUNDLE_ID="io.github.zyding123.allowanywhere"
VERSION="0.1.2"
BUILD_NUMBER="3"
MIN_MACOS="13.0"
BUILD_DIR="$ROOT/build"
APP="$BUILD_DIR/$APP_NAME.app"
SRC_DIR="$ROOT/Sources/AllowAnywhere"
RES_DIR="$ROOT/Resources"
ICON_DIR="$BUILD_DIR/icon"
SIGN_IDENTITY="${CODESIGN_IDENTITY:--}"
UNIVERSAL="${UNIVERSAL:-1}"

echo "==> Preparing build directory"
rm -rf "$APP" "$BUILD_DIR/bin" "$ICON_DIR"
mkdir -p "$BUILD_DIR/bin" "$ICON_DIR" "$APP/Contents/MacOS" "$APP/Contents/Resources"

SDK="${SDKROOT:-$(xcrun --show-sdk-path)}"
SWIFTC="${SWIFTC:-$(xcrun --find swiftc)}"

# --- Icon -------------------------------------------------------------------
echo "==> Generating app icon"
swift "$ROOT/Tools/make_icon.swift" "$ICON_DIR/icon_1024.png" >/dev/null
ICONSET="$ICON_DIR/AppIcon.iconset"
mkdir -p "$ICONSET"
while read -r pixels name; do
  sips -z "$pixels" "$pixels" "$ICON_DIR/icon_1024.png" --out "$ICONSET/icon_$name.png" >/dev/null
done <<'SPECS'
16 16x16
32 16x16@2x
32 32x32
64 32x32@2x
128 128x128
256 128x128@2x
256 256x256
512 256x256@2x
512 512x512
1024 512x512@2x
SPECS
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

# --- Compile ----------------------------------------------------------------
SOURCES=("$SRC_DIR"/*.swift)
compile_arch() {
  local arch="$1"
  "$SWIFTC" -O -swift-version 5 \
    -target "${arch}-apple-macos${MIN_MACOS}" -sdk "$SDK" \
    -module-name "$APP_NAME" \
    -o "$BUILD_DIR/bin/$APP_NAME-$arch" \
    "${SOURCES[@]}"
  # Drop local symbols: roughly halves the binary size (~620 KB -> ~300 KB per arch)
  # without touching Swift runtime metadata or dynamic symbols.
  strip -x "$BUILD_DIR/bin/$APP_NAME-$arch"
}

echo "==> Compiling Swift sources (SDK: $SDK)"
if [ "$UNIVERSAL" = "1" ]; then
  compile_arch arm64
  compile_arch x86_64
  lipo -create \
    "$BUILD_DIR/bin/$APP_NAME-arm64" \
    "$BUILD_DIR/bin/$APP_NAME-x86_64" \
    -output "$APP/Contents/MacOS/$APP_NAME"
else
  HOST_ARCH="$(uname -m)"
  compile_arch "$HOST_ARCH"
  cp "$BUILD_DIR/bin/$APP_NAME-$HOST_ARCH" "$APP/Contents/MacOS/$APP_NAME"
fi
chmod +x "$APP/Contents/MacOS/$APP_NAME"

# --- Info.plist & localizations --------------------------------------------
cp "$RES_DIR/Info.plist" "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"
for lproj in "$RES_DIR"/*.lproj; do
  cp -R "$lproj" "$APP/Contents/Resources/"
done

# --- Code signing -----------------------------------------------------------
if [ "$SIGN_IDENTITY" = "-" ]; then
  echo "==> Ad-hoc signing (local use / development only)"
  codesign --force --sign - --identifier "$BUNDLE_ID" "$APP" >/dev/null
else
  echo "==> Signing with $SIGN_IDENTITY (hardened runtime + secure timestamp)"
  codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" --identifier "$BUNDLE_ID" "$APP"
  codesign --verify --deep --strict --verbose=2 "$APP"
fi

echo "==> Built: $APP"
"$APP/Contents/MacOS/$APP_NAME" --version
