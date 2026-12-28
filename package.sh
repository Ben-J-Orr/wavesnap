#!/bin/zsh
# Makes the download for people who don't build Wavesnap themselves: a disk image with an app for
# both Intel and Apple Macs. The keys in .env.sharing go into the app, as with build.sh.
# Usage: ./package.sh [folder for Wavesnap.dmg]   (default: the Desktop)
set -euo pipefail

here="${0:A:h}"
dest="${1:-$HOME/Desktop}"
work="$(mktemp -d)"
volume="/Volumes/Wavesnap"
mounted=""
trap '[[ -z "$mounted" ]] || hdiutil detach -quiet "$volume" || true; rm -rf "$work"' EXIT
if [[ -e "$volume" ]]; then echo "A disk called Wavesnap is open. Eject it first." >&2; exit 1; fi

# The picture and the app are made at the same time.
(for scale in 1 2; do swift "$here/packaging/background.swift" "$work/background$scale.png" $scale; done
 tiffutil -cathidpicheck "$work/background1.png" "$work/background2.png" -out "$work/background.tiff" 2>/dev/null) &
picture=$!
WAVESNAP_ARCHS="arm64 x86_64" "$here/build.sh" "$work/disk"
wait $picture

ln -s /Applications "$work/disk/Applications"
mkdir "$work/disk/.background"
cp "$work/background.tiff" "$work/disk/.background/"
hdiutil create -quiet -volname Wavesnap -srcfolder "$work/disk" -fs HFS+ -format UDRW -ov "$work/open.dmg"
hdiutil attach -quiet -nobrowse -noautoopen "$work/open.dmg"
mounted=yes
python3 "$here/packaging/layout.py" "$volume"
rm -rf "$volume/.fseventsd" "$volume/.Trashes"
hdiutil detach -quiet "$volume"
mounted=""
mkdir -p "$dest"
hdiutil convert -quiet "$work/open.dmg" -format UDZO -imagekey zlib-level=9 -ov -o "$dest/Wavesnap.dmg"
echo "$dest/Wavesnap.dmg"
