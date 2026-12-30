#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app=build/CodexLBMenu.app
runtime="$app/Contents/Resources/Engine"
python="$runtime/bin/python3.13"
codesign --verify --deep --strict "$app"
mkdir -p .build
swiftc StatusBarLogic.swift StatusBarLogicTests.swift -o .build/logic
.build/logic
sed '/^@main/,$d' CodexLBStatusBar.swift >.build/settings-smoke.swift
cat tests/SettingsSmoke.swift >>.build/settings-smoke.swift
swiftc -parse-as-library .build/settings-smoke.swift StatusBarLogic.swift EmbeddedEngine.swift GlobalHotKey.swift -o .build/settings-smoke
.build/settings-smoke --preview
"$python" -IB engine/tests/run.py
codesign --verify --deep --strict "$app"
