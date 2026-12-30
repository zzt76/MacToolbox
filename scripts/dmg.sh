#!/bin/sh
# Makes the download: a disk image that opens to the app next to a link to
# Applications, ready to drag across. `make release` runs it:
#   scripts/dmg.sh <built app> <new disk image>
set -eu

app=$1
image=$2
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT

ditto "$app" "$stage/$(basename "$app")"
ln -s /Applications "$stage/Applications"
# A Finder .DS_Store: the window's size, and where the two icons go.
cp "$(dirname "$0")/../Config/dmg/window-layout" "$stage/.DS_Store"

hdiutil create -quiet -ov -volname "$(basename "$app" .app)" -srcfolder "$stage" \
    -fs HFS+ -format UDZO "$image"
hdiutil verify -quiet "$image"
