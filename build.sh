#!/bin/zsh
# Builds Wavesnap.app with the Swift compiler alone and installs it.
# Usage: ./build.sh [install folder]   (default: /Applications)
#
# The app is assembled and signed in a temporary folder, not here: this project sits in an
# iCloud-synced folder, and iCloud's file attributes make code signing fail on a bundle built
# in place. An unsigned bundle can't hold the Screen Recording permission.
set -euo pipefail

here="${0:A:h}"
dest="${1:-/Applications}"
work="$(mktemp -d)"
app="$work/Wavesnap.app"
trap 'rm -rf "$work"' EXIT

mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"

swiftc -O -parse-as-library -swift-version 5 \
    -target "$(uname -m)-apple-macos14.0" \
    -o "$app/Contents/MacOS/Wavesnap" \
    "$here"/Wavesnap/*.swift

# The app draws its own icon (AppIcon.swift). Kept in the bundle so the Dock and Finder show it
# while Wavesnap isn't running.
if "$app/Contents/MacOS/Wavesnap" --iconset "$work/AppIcon.iconset"; then
    iconutil --convert icns --output "$app/Contents/Resources/AppIcon.icns" "$work/AppIcon.iconset"
else
    echo "warning: couldn't draw the icon; the app will draw it when it opens" >&2
fi

cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>Wavesnap</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleIdentifier</key><string>local.wavesnap.Wavesnap</string>
    <key>CFBundleName</key><string>Wavesnap</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.graphics-design</string>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

xattr -cr "$app"
# Signed with this Mac's own certificate, so every build is the same app to macOS and keeps its
# Screen Recording permission. Without the certificate the build is signed with no identity
# ("ad hoc"): it runs, but macOS treats each build as a new app and the permission must be given
# again. The certificate was made on 18 Dec 2026 (self-signed, login keychain, code signing only).
identity="Wavesnap Local Signing"
if security find-certificate -c "$identity" >/dev/null 2>&1; then
    codesign --force --sign "$identity" "$app"
else
    echo "warning: no \"$identity\" certificate in the keychain; signing ad hoc, so Screen Recording will need re-adding" >&2
    codesign --force --sign - "$app"
fi
codesign --verify --strict "$app"

mkdir -p "$dest"
rm -rf "$dest/Wavesnap.app"
ditto "$app" "$dest/Wavesnap.app"
echo "$dest/Wavesnap.app"
