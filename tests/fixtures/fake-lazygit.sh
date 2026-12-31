#!/usr/bin/env bash
# Stand-in for lazygit used by the tests: records where it ran and its arguments, commits
# everything (as a user would in lazygit), then exits.
if [ -n "${FAKE_ARGS_FILE:-}" ]; then
  { pwd; printf '%s\n' "$@"; } > "$FAKE_ARGS_FILE"
fi
git add -A >/dev/null 2>&1
git -c user.name=t -c user.email=t@example.com commit -q -m "from lazygit" >/dev/null 2>&1
exit 0
