#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
CHECK_DIR=$(mktemp -d "${TMPDIR:-/tmp}/t2s-workspace.XXXXXX")
trap 'rm -rf "$CHECK_DIR"' EXIT
SOURCES=()
while IFS= read -r SOURCE; do SOURCES+=("$SOURCE"); done < <(rg --files T2SCameraApp Shared -g '*.swift' -g '!main.swift')
xcrun swiftc "${SOURCES[@]}" Tests/WorkspaceChecks.swift Tests/RGBChecks.swift Tests/PlaneChecks.swift Tests/MeasurementChecks.swift Tests/EnhancementChecks.swift Tests/BuildingChecks.swift -o "$CHECK_DIR/workspace-checks"
mkdir "$CHECK_DIR/models"
for MODEL in T2SCameraApp/Models/*.mlpackage; do xcrun coremlcompiler compile "$MODEL" "$CHECK_DIR/models" >/dev/null; done
T2S_MODELS="$CHECK_DIR/models" "$CHECK_DIR/workspace-checks"
