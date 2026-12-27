#!/usr/bin/env bash
# Stand-in for the `codex` CLI used by the adapter tests. Behaviour: $FAKE_SCENARIO.
# Records its arguments (one per line) in $FAKE_ARGS_FILE and its stdin in $FAKE_STDIN_FILE when set.
scenario="${FAKE_SCENARIO:-ok}"
if [ -n "${FAKE_ARGS_FILE:-}" ]; then
  printf '%s\n' "$@" >> "$FAKE_ARGS_FILE"
  printf -- '---\n' >> "$FAKE_ARGS_FILE"
fi
input="$(cat)"
if [ -n "${FAKE_STDIN_FILE:-}" ]; then
  printf '%s\n---\n' "$input" >> "$FAKE_STDIN_FILE"
fi

echo '{"type":"thread.started","thread_id":"fake-thread"}'
echo '{"type":"turn.started"}'
case "$scenario" in
  slow)
    sleep 30
    ;;
  crash)
    echo "boom" >&2
    exit 3
    ;;
  failed)
    echo '{"type":"turn.failed","error":{"message":"You are not logged in"}}'
    exit 1
    ;;
  writes)
    echo '{"type":"item.started","item":{"id":"item_1","type":"file_change","changes":[{"path":"a.lua","kind":"update"}],"status":"in_progress"}}'
    sleep 30
    ;;
  plain)
    echo '{"type":"item.completed","item":{"id":"item_2","type":"agent_message","text":"just text"}}'
    echo '{"type":"turn.completed","usage":{"input_tokens":1,"cached_input_tokens":0,"output_tokens":1}}'
    ;;
  *)
    cat <<'JSON'
{"type":"item.started","item":{"id":"item_0","type":"command_execution","command":"bash -lc 'sed -n 1,40p svc.py'","aggregated_output":"","exit_code":null,"status":"in_progress"}}
{"type":"item.completed","item":{"id":"item_0","type":"command_execution","command":"bash -lc 'sed -n 1,40p svc.py'","aggregated_output":"x","exit_code":0,"status":"completed"}}
{"type":"item.started","item":{"id":"item_1","type":"command_execution","command":"bash -lc \"rg -n 'def load' src\"","aggregated_output":"","exit_code":null,"status":"in_progress"}}
{"type":"item.completed","item":{"id":"item_2","type":"agent_message","text":"{\"message\":\"Hello world\\n\",\"references\":[{\"file\":\"svc.py\",\"line\":2,\"end_line\":null,\"side\":\"new\",\"description\":null}],\"edits\":[]}"}}
{"type":"turn.completed","usage":{"input_tokens":10,"cached_input_tokens":0,"output_tokens":5}}
JSON
    ;;
esac
