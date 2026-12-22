#!/bin/sh
# Build the site exactly as .github/workflows/pages.yml does, under the real /PerfLimiter/ path.
# Usage: web/stage.sh [folder]     (default: build/site)
set -eu
cd "$(dirname "$0")/.."
out="${1:-build/site}/PerfLimiter"
rm -rf "$out"
mkdir -p "$out/donate/qr" "$out/images"
cp -R site/. "$out/"
cp Resources/donate/wallets.json "$out/donate/wallets.json"
cp Resources/donate/qr/* "$out/donate/qr/"
cp docs/images/*.png "$out/images/"
echo "Staged in $out"
