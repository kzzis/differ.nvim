#!/usr/bin/env bash
# Stand-in for `curl` used by the API adapter tests.
# Call N answers with $FAKE_DIR/N.json and the HTTP status in $FAKE_DIR/N.status (default 200).
# It records the request body in $FAKE_DIR/N.body, its argv in N.args and its curl config (headers) in N.cfg.
n=$(( $(cat "$FAKE_DIR/count" 2>/dev/null || echo 0) + 1 ))
echo "$n" > "$FAKE_DIR/count"
printf '%s\n' "$@" > "$FAKE_DIR/$n.args"
cfg=""
prev=""
for a in "$@"; do
  [ "$prev" = "-K" ] && cfg="$a"
  prev="$a"
done
[ -n "$cfg" ] && cp "$cfg" "$FAKE_DIR/$n.cfg"
cat > "$FAKE_DIR/$n.body"
[ -f "$FAKE_DIR/$n.sleep" ] && sleep "$(cat "$FAKE_DIR/$n.sleep")"
if [ -f "$FAKE_DIR/$n.json" ]; then
  cat "$FAKE_DIR/$n.json"
else
  echo '{"error":{"message":"no canned response"}}'
fi
printf '\n%s' "$(cat "$FAKE_DIR/$n.status" 2>/dev/null || echo 200)"
