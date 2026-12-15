#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
build_dir="${1:-$PWD/build}"
app="$build_dir/AI Model Meter.app"
mac="$app/Contents/MacOS"
resources="$app/Contents/Resources"
mkdir -p "$mac" "$resources" "$build_dir/modules"
cp App-Info.plist "$app/Contents/Info.plist"
cp Assets/Meter.icns monthly.py "$resources/"
/usr/bin/python3 -I -S Dashboard/package.py "$resources"
cp Dashboard/install.py "$resources/"
bash Runtime/build.sh "$app/Contents"
for binary in "$app/Contents/Frameworks/"* "$mac/MeterHelper"; do
    codesign --force --sign - "$binary"
done
arch="$(uname -m)"
swiftc -target "$arch-apple-macos14.0" -module-cache-path "$build_dir/modules" \
    UsageSnapshot.swift QuotaRing.swift ProviderChoices.swift CursorUsage.swift AIModelMeter.swift -o "$mac/AIModelMeter"
widget="$app/Contents/PlugIns/AIModelMeterWidget.appex"
mkdir -p "$widget/Contents/MacOS"
cp Widget-Info.plist "$widget/Contents/Info.plist"
swiftc -target "$arch-apple-macos14.0" -module-cache-path "$build_dir/modules" \
    -application-extension -parse-as-library -Xlinker -e -Xlinker _NSExtensionMain \
    UsageSnapshot.swift QuotaRing.swift UsageWidget.swift \
    -o "$widget/Contents/MacOS/AIModelMeterWidget"
codesign --force --sign - --entitlements Widget.entitlements "$widget"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
/usr/bin/python3 -I -S Tests/runtime.py "$app"
printf '%s\n' "$app"
