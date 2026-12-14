#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if [[ $# != 1 || ( ${1:-} != --notarize && ${1:-} != --check ) ]]; then
    echo "Usage: bash release.sh --check (offline) or --notarize (uploads the signed app to Apple)" >&2
    exit 2
fi
if [[ $1 == --notarize ]] && [[ ${APPLE_SIGNING_IDENTITY:-} != "Developer ID Application: "?* || -z ${APPLE_NOTARY_PROFILE:-} ]]; then
    echo "Set APPLE_SIGNING_IDENTITY and APPLE_NOTARY_PROFILE as described in docs/release.md" >&2
    exit 2
fi

mkdir -p build
stage=$(mktemp -d "$PWD/build/release.XXXXXXXX")
app="$stage/AI Model Meter.app"
widget="$app/Contents/PlugIns/AIModelMeterWidget.appex"
bash build.sh "$stage"
for key in CFBundleShortVersionString CFBundleVersion; do
    version=$(plutil -extract "$key" raw "$app/Contents/Info.plist")
    widget_version=$(plutil -extract "$key" raw "$widget/Contents/Info.plist")
    if [[ -z $version || $version != "$widget_version" ]]; then
        echo "App and widget must have matching $key" >&2
        exit 1
    fi
done
if [[ $1 == --check ]]; then
    echo "Local build checks passed. No Apple submission. Do not distribute this build."
    exit 0
fi

sign=(codesign --force --sign "$APPLE_SIGNING_IDENTITY" --options runtime --timestamp)
"${sign[@]}" --entitlements Widget.entitlements "$widget"
for binary in "$app/Contents/Frameworks/"* "$app/Contents/MacOS/MeterHelper"; do
    "${sign[@]}" "$binary"
done
"${sign[@]}" "$app"
codesign --verify --deep --strict "$app"

ditto -c -k --keepParent "$app" "$stage/submission.zip"
xcrun notarytool submit "$stage/submission.zip" --keychain-profile "$APPLE_NOTARY_PROFILE" \
    --wait --timeout 30m --output-format json > "$stage/notary.json"
if [[ $(plutil -extract status raw "$stage/notary.json") != Accepted ]]; then
    echo "Notarization failed. Check $stage/notary.json" >&2
    exit 1
fi
xcrun stapler staple "$app"
xcrun stapler validate "$app"
codesign --verify --deep --strict "$app"
spctl --assess --type execute --verbose "$app"
archive="$stage/AI-Model-Meter-$(uname -m).zip"
ditto -c -k --keepParent "$app" "$stage/stapled.zip"
mv "$stage/stapled.zip" "$archive"
shasum -a 256 "$archive"
