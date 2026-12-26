#!/bin/bash
# Checks the gesture and layout rules.
set -euo pipefail
cd "$(dirname "$0")"
BUILD="$(mktemp -d)"
trap 'rm -rf "$BUILD"' EXIT
swiftc -swift-version 5 Sources/Engine.swift Tests/main.swift -o "$BUILD/tests"
"$BUILD/tests"
