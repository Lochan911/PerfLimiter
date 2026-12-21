#!/bin/bash
# Runs the unit tests. With the Command Line Tools (no Xcode) a build right after a source
# change sometimes cannot find the swift-testing macro plugin; running again fixes it.
cd "$(dirname "$0")/.."
for attempt in 1 2 3 4; do
  out=$(swift test 2>&1); code=$?
  echo "$out" | grep -q "TestingMacros' not found" || break
  [ $attempt = 4 ] && { echo "swift-testing macro plugin not found after 4 attempts"; exit 2; }
done
echo "$out" | grep -E "✘|Test run with|error:" | sed -E 's/\x1b\[[0-9;]*m//g' | cut -c1-220 | head -40
exit $code
