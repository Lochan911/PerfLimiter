#!/bin/bash
# Runs the unit tests. With the Command Line Tools (no Xcode) the first build after a source
# change sometimes cannot find the swift-testing macro plugin; a second run always can.
cd "$(dirname "$0")/.."
out=$(swift test 2>&1); code=$?
if [ $code -ne 0 ] && echo "$out" | grep -q "TestingMacros' not found"; then out=$(swift test 2>&1); code=$?; fi
echo "$out" | grep -E "✘|✔ Test run|Test run with|error:" | sed -E 's/\x1b\[[0-9;]*m//g' | cut -c1-220
exit $code
