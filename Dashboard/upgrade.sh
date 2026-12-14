#!/bin/bash
# Assemble an upgrade using the already signed, dashboard-enabled AI Usage bundle.
set -euo pipefail
cd "$(dirname "$0")/.."
old="${1:-$HOME/Applications/AI Usage.app}"
out="${2:-$PWD/build/AI Usage.app}"
src="$PWD/build/Codex Usage.app"
ext=Contents/PlugIns/CodexUsageWidget.appex
[[ ! -e "$out" && "$(plutil -extract CFBundleIdentifier raw "$old/Contents/Info.plist")" == local.codex-usage-monitor ]]
codesign --verify --deep --strict "$old"
codesign --verify --deep --strict "$src"
ditto "$old" "$out"
for item in Contents/MacOS/CodexUsage "$ext/Contents/MacOS/CodexUsageWidget"; do
    cp "$src/$item" "$out/$item"
done
version="$(plutil -extract CFBundleVersion raw "$src/Contents/Info.plist")"
for item in Contents/Info.plist "$ext/Contents/Info.plist"; do
    plutil -replace CFBundleVersion -string "$version" "$out/$item"
done
resources="$out/Contents/Resources"
cp monthly.py Dashboard/host.py "$resources/"
cp Dashboard/{worker,reader,claude}.js "$resources/extension/"
# Retain the installed Grok and Claude readers without replacing upstream helpers.
if ! grep -q 'tokenMonth=data.get("month")' "$resources/check-usage.py"; then
    sed -i '' 's/cursorTokens=data\["cursor"\],/cursorTokens=data["cursor"], tokenMonth=data.get("month"),/' "$resources/check-usage.py"
fi
grep -q 'tokenMonth=data.get("month")' "$resources/check-usage.py"
# Dashboard quotas can belong to a different account. Keep CLI tiers separate.
reader="$resources/check-usage.py"
sed -i '' 's/^        row.pop("plan", None)/        row["cliPlan"] = row.pop("plan", None)/' "$reader"
if ! grep -q 'cursorTokens=data.*plan=data.get("plan")' "$reader"; then
    sed -i '' 's/cursorTokens=data\["cursor"\],/cursorTokens=data["cursor"], plan=data.get("plan") if data.get("plan") in ("Free","Hobby","Pro","Pro+","Super","Ultra","Teams","Business","Enterprise") else None,/' "$reader"
fi
grep -q 'cursorTokens=data.*plan=data.get("plan")' "$reader"
sed -i '' 's/quotas=quotas, source="Brave")/quotas=quotas, source="Brave", plan=data.get("plan") if data.get("plan") in ("Free","Pro","Max","Max 5x","Max 20x","Team","Enterprise") else None)/' "$reader"
grep -q 'source="Brave", plan=data.get("plan")' "$reader"
codesign --force --sign - --entitlements Widget.entitlements "$out/$ext"
codesign --force --sign - "$out"
codesign --verify --deep --strict "$out"
