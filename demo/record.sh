#!/usr/bin/env bash
# Record the guided-tour demo: demo/record.sh [en|ja] [output path without extension]
# Writes <output>.gif and <output>.mp4 (default: assets/tour-<lang>.*).
# Needs vhs (https://github.com/charmbracelet/vhs), ttyd, ffmpeg, nvim 0.11+ and a Nerd Font
# (JetBrainsMono Nerd Font Mono; plus a CJK font such as Noto Sans CJK for ja).
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
lang="${1:-en}"
out="$(realpath -m "${2:-$here/../assets/tour-$lang}")"
mkdir -p "$(dirname "$out")"
repo="$("$here/setup.sh" "${TMPDIR:-/tmp}/differ-demo-$lang/shop-api")"
if [ "$lang" = ja ]; then
  question='Sleep 1.5s'   # the default question (Japanese) is already in the box
else
  question='Type@45ms "How does an order get placed, step by step?"'
fi
tape="$(mktemp --suffix .tape)"
sed -e "s|{{OUT}}|$out|" -e "s|{{REPO}}|$repo|" -e "s|{{INIT}}|$here/init.lua|" \
    -e "s|{{QUESTION}}|$question|" "$here/tour.tape" > "$tape"
DEMO_LANG="$lang" vhs "$tape"
rm -f "$tape"
echo "$out.gif" "$out.mp4"
