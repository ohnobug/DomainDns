#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
version="${1:-1.1.0}"
project="DomainDns"
swift test
swift build -c release
binary_dir="$(swift build -c release --show-bin-path)"
architecture="$(uname -m)"
if [[ "$architecture" == "x86_64" ]]; then architecture="x64"; fi
output="../dist/macos-$architecture"
app="$output/$project.app"
mkdir -p "$app/Contents/MacOS" "$output/screenshots"
cp "$binary_dir/$project" "$app/Contents/MacOS/$project"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>$project</string>
<key>CFBundleIdentifier</key><string>io.github.ohnobug.$project</string>
<key>CFBundleName</key><string>$project</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>$version</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>NSHighResolutionCapable</key><true/>

</dict></plist>
PLIST
codesign --force --deep --sign - "$app"
"$app/Contents/MacOS/$project" --screenshot "$output/screenshots/macos-main.png"

cp ../README.md ../README.en.md ../RELEASE_NOTES.md ../LICENSE "$output/"
if [[ -d ../docs ]]; then ditto ../docs "$output/docs"; fi
mkdir -p "$output/docs/images"
cp "$output/screenshots/"*.png "$output/docs/images/"
zip_name="$project-v$version-macos-$architecture.zip"
(cd "$output" && /usr/bin/zip -qry "$zip_name" "$project.app" README.md README.en.md RELEASE_NOTES.md LICENSE docs)
(cd "$output" && shasum -a 256 "$zip_name" > "SHA256SUMS-macos-$architecture.txt")
file "$app/Contents/MacOS/$project"
echo "Created $output/$zip_name"

