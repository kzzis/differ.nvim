#!/usr/bin/env bash
# Stand-in for the `claude` CLI used by the adapter tests. Behaviour: $FAKE_SCENARIO.
# Records its arguments (one per line) in $FAKE_ARGS_FILE when set.
scenario="${FAKE_SCENARIO:-ok}"
if [ -n "${FAKE_ARGS_FILE:-}" ]; then
  printf '%s\n' "$@" >> "$FAKE_ARGS_FILE"
  printf -- '---\n' >> "$FAKE_ARGS_FILE"
fi

if [ "$scenario" = "bad_tools" ]; then
  cat <<'JSON'
{"type":"system","subtype":"init","session_id":"fake-session","tools":["Glob","Grep","Read","Bash","StructuredOutput"]}
JSON
  sleep 30
  exit 0
fi

cat <<'JSON'
{"type":"system","subtype":"init","session_id":"fake-session","tools":["Glob","Grep","Read","StructuredOutput"]}
JSON

case "$scenario" in
  slow)
    sleep 30
    ;;
  crash)
    echo "boom" >&2
    exit 3
    ;;
  error_result)
    cat <<'JSON'
{"type":"result","subtype":"success","is_error":true,"result":"Not logged in. Run /login","session_id":"fake-session"}
JSON
    ;;
  *)
    cat <<'JSON'
{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Read","input":{"file_path":"/repo/svc.py"}}]}}
{"type":"stream_event","event":{"type":"content_block_start","index":1,"content_block":{"type":"tool_use","name":"StructuredOutput"}}}
{"type":"stream_event","event":{"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"{\"message\": \"Hel"}}}
{"type":"stream_event","event":{"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"lo wor"}}}
{"type":"stream_event","event":{"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"ld\\n\", \"references\": [{\"file\": \"svc.py\", \"line\": 2}]}"}}}
{"type":"result","subtype":"success","is_error":false,"result":"{}","session_id":"fake-session","total_cost_usd":0.01,"structured_output":{"message":"Hello world\n","references":[{"file":"svc.py","line":2,"side":"new"}]}}
JSON
    ;;
esac
