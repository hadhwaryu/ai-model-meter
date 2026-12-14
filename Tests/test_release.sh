#!/bin/bash
# Run in a private fixture with no real signing, Apple submissions or project builds.
set -euo pipefail
cd "$(dirname "$0")/.."
fixture=$(mktemp -d)
trap 'rm -rf "$fixture"' EXIT
cp release.sh "$fixture/"
cd "$fixture"
export PATH="$fixture:$PATH" TRACE="$fixture/trace"
unset APPLE_SIGNING_IDENTITY APPLE_NOTARY_PROFILE
cat > build.sh <<'BUILD'
mkdir -p "$1/AI Model Meter.app/Contents/PlugIns/AIModelMeterWidget.appex"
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
sed -n '2p' "$TRACE" | grep -q 'codesign .*--options runtime .*--timestamp .*app$'
grep -q 'notarytool submit .*--keychain-profile example .*--wait' "$TRACE"
grep -q 'stapler validate' "$TRACE"
grep -q 'spctl --assess' "$TRACE"
[[ $(find build -name 'AI-Model-Meter-*.zip' | wc -l) -eq 1 ]]
echo "Release checks passed"
