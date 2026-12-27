#!/bin/bash
# Build one Universal 2 app with the macOS command line tools (no Xcode project).
set -euo pipefail
cd "$(dirname "$0")/.."
name=CodexQuotaFloat
app=".build/$name.app"
zip=".build/$name.zip"
bins=()
for arch in x86_64 arm64; do
    triple="$arch-apple-macosx14.0"
    swift build -c release --product CodexQuotaBar --triple "$triple" -debug-info-format none \
        -Xswiftc -file-prefix-map -Xswiftc "$PWD=."
    bins+=("$(swift build -c release --triple "$triple" --show-bin-path)/CodexQuotaBar")
done
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp -X Resources/Info.plist "$app/Contents/"
cp -X LICENSE Resources/AppIcon.icns scripts/open-with-codex.sh "$app/Contents/Resources/"
bin="$app/Contents/MacOS/$name"
lipo -create "${bins[@]}" -output "$bin"
lipo "$bin" -verify_arch arm64 x86_64
chmod 755 "$bin"
codesign --force --timestamp=none --sign - "$app"
codesign --verify --deep --strict --all-architectures "$app"
rm -f "$zip"
ditto -c -k --norsrc --noextattr --keepParent "$app" "$zip"
(cd .build && shasum -a 256 "$name.zip" | tee SHA256SUMS)
