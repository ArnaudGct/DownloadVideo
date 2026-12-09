#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Library/Developer/CommandLineTools}"
scratch=$(mktemp -d)
trap 'rm -r "$scratch"' EXIT
xcrun swiftc -module-cache-path "$scratch/ModuleCache" -parse-as-library Sources/DownloadVideo/{Models,AppUpdates,EngineUpdates,BrowserURL,WidgetSettings}.swift tests/DownloadVideoTests/SourceTests.swift -o "$scratch/models-test"
"$scratch/models-test"
node tests/extension.cjs
cargo test --manifest-path engine/Cargo.toml --locked
