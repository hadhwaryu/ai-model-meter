#!/bin/bash
set -eu
mkdir -p build
swiftc -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker App-Info.plist -parse-as-library -D WIDGET_PREVIEW -D SWITCH_TEST UsageSnapshot.swift QuotaRing.swift ProviderChoices.swift CursorUsage.swift AIModelMeter.swift UsageWidget.swift Tests/switching/main.swift -o build/switch-tests
build/switch-tests
