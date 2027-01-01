#!/bin/zsh
# Compila ed esegue i test sul simulatore; argomenti: nomi di suite (nessuno = tutte).
cd "$(dirname "$0")"; xcodegen generate --quiet || exit 1
mkdir -p build; xcodebuild test -project Tipmark.xcodeproj -scheme Tipmark -destination 'platform=iOS Simulator,name=iPhone Duo' -derivedDataPath build ${@/#/-only-testing:TipmarkTests/} > build/test.log 2>&1; r=$?
grep -E "error:|✘|failed:|Test run with|TEST (SUCC|FAIL)|BUILD FAILED|Fatal|Crash" build/test.log | sort -u | head -${LINES_MAX:-40}; exit $r
