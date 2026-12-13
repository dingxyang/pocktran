#!/bin/bash
set -eu
cd "$(dirname "$0")"
dir="PockTran.app/Contents"
mkdir -p "$dir/MacOS" "$dir/Resources" .build
swiftc -target arm64-apple-macosx15.0 -module-cache-path .build/cache App.swift API.swift main.swift -o "$dir/MacOS/PockTran"
cp AppIcon.icns "$dir/Resources/"
cp LICENSE "$dir/Resources/LICENSE"
cat > "$dir/Info.plist" <<'PLIST'
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>PockTran</string>
<key>CFBundleIdentifier</key><string>app.pocktran.desktop</string>
<key>CFBundleName</key><string>PockTran</string>
<key>CFBundleIconFile</key><string>AppIcon.icns</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>6</string>
<key>CFBundleShortVersionString</key><string>0.8</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "PockTran.app"
codesign --verify --strict "PockTran.app"
