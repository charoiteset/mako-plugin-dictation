#!/bin/sh
# Makes Dictation.app from the sources beside it, for both kinds of Mac. Only needed after changing them: the app comes with the plugin.
set -e
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
cp "$here/listener.swift" "$work/main.swift"; cp "$here/apple-speech.swift" "$work/"; cd "$work"
for arch in arm64 x86_64; do
  swiftc -O -swift-version 5 -target "$arch-apple-macos13.0" main.swift -o "app-$arch" &
  swiftc -O -parse-as-library -target "$arch-apple-macos26.0" apple-speech.swift -o "speech-$arch" &
done
wait
app="$here/Dictation.app"
rm -rf "$app"; mkdir -p "$app/Contents/MacOS" "$app/Contents/Helpers"
cp "$here/Info.plist" "$app/Contents/"
lipo -create app-* -output "$app/Contents/MacOS/Dictation"; lipo -create speech-* -output "$app/Contents/Helpers/apple-speech"
strip -x "$app/Contents/MacOS/Dictation" "$app/Contents/Helpers/apple-speech" 2>/dev/null
codesign --force --sign - "$app/Contents/Helpers/apple-speech"; codesign --force --sign - "$app"
