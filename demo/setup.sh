#!/usr/bin/env bash
# Copy the sample repository to $1 (default: /tmp/shop-api) and make it a git repository.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
dest="${1:-/tmp/shop-api}"
rm -rf "$dest"
mkdir -p "$(dirname "$dest")"
cp -r "$here/sample" "$dest"
cd "$dest"
git init -q -b main
git -c user.name=demo -c user.email=demo@example.com add -A
git -c user.name=demo -c user.email=demo@example.com commit -q -m "shop-api: place orders"
echo "$dest"
