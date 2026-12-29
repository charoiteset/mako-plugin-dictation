#!/bin/sh
# Puts the app where it can run: Mako unpacks a plugin's files without the right to. macOS keeps what you allowed it for as long as the app itself is the same.
here=$(cd "$(dirname "$0")" && pwd)
from="$here/Dictation.app"
app="$HOME/Library/Application Support/mako/plugin-data/dictation/Dictation for Mako.app"
cmp -s "$from/Contents/_CodeSignature/CodeResources" "$app/Contents/_CodeSignature/CodeResources" && cmp -s "$from/Contents/MacOS/Dictation" "$app/Contents/MacOS/Dictation" && exit 0
rm -rf "$app"
mkdir -p "$(dirname "$app")"
cp -R "$from" "$app"
chmod +x "$app/Contents/MacOS/Dictation" "$app/Contents/Helpers/apple-speech" "$app/Contents/Helpers/wake"
