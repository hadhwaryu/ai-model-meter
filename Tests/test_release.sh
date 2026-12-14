#!/bin/bash
# Run in a private fixture with no real signing, Apple submissions or project builds.
set -euo pipefail
cd "$(dirname "$0")/.."
fixture=$(mktemp -d)
trap 'rm -rf "$fixture"' EXIT
cp App-Info.plist Widget-Info.plist release.sh "$fixture/"
cd "$fixture"
export PATH="$fixture:$PATH" TRACE="$fixture/trace"
unset APPLE_SIGNING_IDENTITY APPLE_NOTARY_PROFILE
cat > build.sh <<'BUILD'
mkdir -p "$1/AI Model Meter.app/Contents/PlugIns/AIModelMeterWidget.appex"
app="$1/AI Model Meter.app/Contents"
mkdir -p "$app/Frameworks" "$app/MacOS"
touch "$app/Frameworks/libpython.dylib" "$app/MacOS/MeterHelper"
cp App-Info.plist "$app/Info.plist"
mkdir -p "$app/PlugIns/AIModelMeterWidget.appex/Contents"
cp Widget-Info.plist "$app/PlugIns/AIModelMeterWidget.appex/Contents/Info.plist"
BUILD
cat > mock <<'MOCK'
#!/bin/bash
echo "${0##*/} $*" >> "$TRACE"
case "${0##*/}" in
    xcrun) if [[ $1 == notarytool ]]; then printf '{"status":"%s"}\n' "${STATUS:-Accepted}"; fi ;;
    ditto) touch "${!#}" ;;
    spctl) exit "${GATEKEEPER:-0}" ;;
esac
MOCK
chmod +x mock
for tool in xcrun codesign ditto spctl; do ln -s mock "$tool"; done

reject() {
    if bash release.sh "$@" >/dev/null 2>&1; then echo "Expected rejection" >&2; exit 1; fi
    [[ -z "$(find . -name 'AI-Model-Meter-*.zip' -print)" ]]
}

bash release.sh --check
[[ ! -e $TRACE ]]
cp Widget-Info.plist original.plist
plutil -replace CFBundleVersion -string mismatch Widget-Info.plist
reject --check
mv original.plist Widget-Info.plist
reject --notarize
export APPLE_SIGNING_IDENTITY='Developer ID Application: Example (TEST)'
reject --notarize
export APPLE_NOTARY_PROFILE=example
reject
APPLE_SIGNING_IDENTITY=- reject --notarize
[[ ! -e $TRACE ]]
STATUS=Invalid reject --notarize
if grep -q 'stapler' "$TRACE"; then exit 1; fi
GATEKEEPER=1 reject --notarize
: > "$TRACE"
bash release.sh --notarize
sed -n '1p' "$TRACE" | grep -q 'codesign .*--options runtime .*--timestamp .*--entitlements Widget.entitlements .*appex$'
sed -n '2p' "$TRACE" | grep -q 'codesign .*--options runtime .*--timestamp .*libpython.dylib$'
sed -n '3p' "$TRACE" | grep -q 'codesign .*--options runtime .*--timestamp .*MeterHelper$'
sed -n '4p' "$TRACE" | grep -q 'codesign .*--options runtime .*--timestamp .*app$'
grep -q 'notarytool submit .*--keychain-profile example .*--wait' "$TRACE"
grep -q 'stapler validate' "$TRACE"
grep -q 'spctl --assess' "$TRACE"
[[ $(find build -name 'AI-Model-Meter-*.zip' | wc -l) -eq 1 ]]
echo "Release checks passed"
