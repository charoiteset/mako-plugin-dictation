#!/bin/sh
# Makes Dictation.app from the sources beside it, for both kinds of Mac. Only needed after changing them: the app comes with the plugin.
set -e
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
cp "$here/listener.swift" "$work/main.swift"; cp "$here/apple-speech.swift" "$here/wake.swift" "$work/"; cd "$work"
for arch in arm64 x86_64; do
  swiftc -O -swift-version 5 -target "$arch-apple-macos13.0" main.swift -o "app-$arch" &
  swiftc -O -parse-as-library -target "$arch-apple-macos26.0" apple-speech.swift -o "speech-$arch" &
  swiftc -O -parse-as-library -target "$arch-apple-macos26.0" wake.swift -o "wake-$arch" &
done
wait
app="$here/Dictation.app"
rm -rf "$app"; mkdir -p "$app/Contents/MacOS" "$app/Contents/Helpers" "$app/Contents/Resources"
cp "$here/Info.plist" "$app/Contents/"; cp "$here/listening.m4a" "$app/Contents/Resources/"
lipo -create app-* -output "$app/Contents/MacOS/Dictation"; lipo -create speech-* -output "$app/Contents/Helpers/apple-speech"; lipo -create wake-* -output "$app/Contents/Helpers/wake"
strip -x "$app/Contents/MacOS/Dictation" "$app/Contents/Helpers/"* 2>/dev/null
codesign --force --sign - "$app/Contents/Helpers/apple-speech" "$app/Contents/Helpers/wake"; codesign --force --sign - "$app"
