#!/usr/bin/env bash
# Record a demo: demo/record.sh [tour|changes] [en|ja] [output path without extension]
#   tour: the guided tour; changes: a change request applied in the code, then committed.
# Writes <output>.gif and <output>.mp4 (default: assets/<scene>-<lang>.*).
# Needs vhs (https://github.com/charmbracelet/vhs), ttyd, ffmpeg, nvim 0.11+ and a Nerd Font
# (JetBrainsMono Nerd Font Mono; plus a CJK font such as Noto Sans CJK for ja).
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
scene=tour
case "${1:-}" in tour | changes) scene="$1"; shift ;; esac
lang="${1:-en}"
out="$(realpath -m "${2:-$here/../assets/$scene-$lang}")"
mkdir -p "$(dirname "$out")"
repo="$("$here/setup.sh" "${TMPDIR:-/tmp}/differ-demo-$lang/shop-api")"
if [ "$scene" = changes ]; then
  if [ "$lang" = ja ]; then
    question='Type@60ms "後の処理が失敗したらカードを返金して"'
  else
    question='Type@45ms "Refund the card when a later step fails"'
  fi
elif [ "$lang" = ja ]; then
  question='Sleep 1.5s'   # the default question (Japanese) is already in the box
else
  question='Type@45ms "How does an order get placed, step by step?"'
fi
tape="$(mktemp --suffix .tape)"
sed -e "s|{{OUT}}|$out|" -e "s|{{REPO}}|$repo|" -e "s|{{INIT}}|$here/init.lua|" \
    -e "s|{{QUESTION}}|$question|" "$here/$scene.tape" > "$tape"
DEMO_LANG="$lang" vhs "$tape"
rm -f "$tape"
echo "$out.gif" "$out.mp4"
