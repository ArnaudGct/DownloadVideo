#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Library/Developer/CommandLineTools}"
scratch=$(mktemp -d)
trap 'rm -r "$scratch"' EXIT
xcrun swiftc -parse-as-library Sources/DownloadVideo/{Models,AppUpdates,EngineUpdates}.swift tests/DownloadVideoTests/SourceTests.swift -o "$scratch/models-test"
"$scratch/models-test"
cargo test --manifest-path engine/Cargo.toml --locked
