#!/bin/bash
set -eu
mkdir -p build
swiftc -parse-as-library -D WIDGET_PREVIEW -D SWITCH_TEST UsageSnapshot.swift QuotaRing.swift CodexUsage.swift UsageWidget.swift Tests/switching/main.swift -o build/switch-tests
build/switch-tests
