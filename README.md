# differ.nvim

A tool for deep code reading with AI, inside Neovim. Read code together with Claude, Codex or any model behind an API — what changed, why it was written this way, how it fits the rest of the repository — and follow every answer straight back to the code it talks about.

Review code written by AI inside Neovim. See the changed files, a unified diff and a conversation with Claude side by side, ask about a hunk, a selection or a file, and jump from the answer straight to the code it talks about.

```
┌ Changes ──┬ diff ─────────────────────┬ Claude ─────────────┐
│ files     │ unified diff of the file  │ question / answer   │
│ + status  │ (word diff, syntax)       │ code under each ref │
└───────────┴───────────────────────────┴─────────────────────┘
```

- Git changes against `HEAD` (staged, unstaged and untracked), refreshed automatically.
- Ask the AI about the current hunk, selected diff lines, a file or all changes; follow-up questions keep the context.
- `K` on a hunk asks Claude why it was implemented this way and shows a short note right under the hunk header (virtual lines only: files, git and the diff are never changed; a note disappears when its hunk changes).
- `a` on a hunk (or selection) that has a note continues from it: the note's question and answer open the chat, and the AI gets them with the diff.
- Review comments: `c` on a line, then `S` sends them all as one change request. They follow their lines after a reload and are marked outdated when the lines change. Sending to Claude Code starts an interactive session that may edit files but asks before every edit. That session is remembered for the repository while Neovim runs: sending again offers to continue it (the conversation is stored by Claude Code), `gT` reopens it, and when it exits its output stays available with `gL`; the chat and Markdown options never edit anything.
- When an answer points at code, the diff moves there by itself (set `review.follow_references = false` to stop that).
- Answers show the referenced code underneath; `<CR>` opens it in the centre pane (also for `path:line` written in the text, and for the previous version of deleted lines).
- Not only the diff: select code in the source shown in the centre pane (`a` / visual `a`), or in any buffer of a file in the repository (`:'<,'>DifferAsk`), and ask about it or ask for a change. In an ordinary buffer the code stays where it is and only the chat opens beside it, even with no changes.
- Ask for a change in the chat ("add a nil check here", "rename this") and the AI proposes edits: each one is shown in the chat as a small diff, and nothing is written until you apply it (`ga` one, `gA` all of that answer, `gr` rejects one). differ writes the file itself; the diff pane refreshes, and the next question tells the AI which proposals you applied or rejected.
- Uses the **Claude Code CLI** or the **Codex CLI** (`ai.provider = "codex"`) with your subscription login. No API key. The AI can only read; it cannot edit anything itself (Claude Code: only the `Read`, `Grep`, `Glob` tools; Codex: its read-only sandbox).
- Or call a model **over HTTP** (`ai.provider = "api"`): the Anthropic Messages API, or any OpenAI-compatible API (OpenAI, OpenRouter, Ollama, LM Studio, ...). See [HTTP APIs](#http-apis).
- `:DifferTerminal` continues the same session in the real Claude Code or Codex UI. Wherever this README says Claude Code, Codex works the same way unless noted under [Codex](#codex).

## Requirements

- Neovim 0.11+
- `git`
- [Claude Code](https://claude.com/claude-code) logged in (`claude` on `$PATH`), or the [Codex CLI](https://github.com/openai/codex) logged in (`codex login`, `codex` on `$PATH`) — or use the `mock` provider to try the UI offline
- A [Nerd Font](https://www.nerdfonts.com) for the icons (or set your own in `ui.icons`)
- Optional: `nvim-web-devicons` or `mini.icons` (file icons), treesitter parsers (syntax colors)

## Install

lazy.nvim:

```lua
{
  "kzzis/differ.nvim",
  cmd = { "Differ", "DifferAsk", "DifferClose", "DifferRefresh", "DifferToggleChat",
          "DifferCancel", "DifferReset", "DifferTerminal", "DifferBack" },
  keys = { { "<leader>df", "<cmd>Differ<cr>", desc = "Differ" } },
  opts = {},
}
```

## Usage

`:Differ` opens the review tab. Keys (buffer-local, all configurable):

| Pane | Key | Action |
|---|---|---|
| any | `]c` `[c` | next / previous hunk (accepts a count) |
| any | `]f` `[f` | next / previous file |
| any | `R` | refresh now |
| any | `q` | close |
| files | `<CR>` | focus the diff |
| files | `t` | switch between the list and the tree view (`:DifferFilesView [list\|tree]`) |
| files (tree) | `<CR>` / click on a directory, `za` | open / close the directory (`za` on a file closes its directory) |
| files (tree) | `zM` / `zR` | close / open all directories |
| diff | `<CR>` | open the source at this line (deleted line: previous version) |
| diff | `a` / visual `a` | ask about the hunk / the selected lines |
| files | `a` | ask about the file |
| diff | `K` / `gK` | explain why the hunk was implemented this way, as a note under the hunk: `K` opens a question box (the default question is filled in; Enter sends it, or edit it first), `gK` asks the default question right away |
| diff | visual `K` / `gK` | the same for just the selected lines (the note sits under the last of them) |
| diff | `gh` | show / hide the notes |
| diff | `c` / visual `c` | comment on the line / the selected lines (the same key edits it; an empty text deletes it) |
| diff | `gC` | list the comments: jump, edit or delete |
| diff / chat | `gT` / `gL` | continue the Claude Code session that may edit files / show the output of the last Claude Code view again (`q` goes back) |
| diff | `S` | send the comments as a change request: to the read-only chat, to Claude Code (it asks before every edit), copy as Markdown, or save as a file |
| chat | `a` | follow-up question |
| chat | `<CR>` | show the code of the reference under the cursor (on a proposed change: its place in the file) |
| chat | `ga` / `gr` / `gA` | apply / reject the proposed change under the cursor / apply all pending changes of that answer (a failed one can be applied again) |
| chat | `]]` `[[` | next / previous turn (folds: `za`, `zM`, `zR`) |
| chat | `T` | continue in the real Claude Code UI |
| any | `<C-c>` | cancel the running request |
| any | `<leader>dl` / `<leader>dc` / `<leader>dd` | show / hide the file list / the chat / the diff (`:DifferToggleFiles`, `:DifferToggleChat`, `:DifferToggleDiff`) |
| any | `<leader>dz` | show the pane under the cursor full screen; again: back to the panes shown before (`:DifferZoom`) |
| any | `]w` `[w` | next / previous pane; while zoomed, show that pane full screen instead |
| shown source | `<BS>` `q` | back to the diff |
| shown source | `a` / visual `a` | ask about the line / the selected lines (the file as it is now, not the diff) |

Mouse: click a file to select it (double click: go to its diff), click a code location or a file in the chat to open it in the centre pane, click `Files` / `Chat` in the centre pane's top bar to show or hide those panes.

Panes: one, two or three. `<leader>dz` zooms the pane you are in to full screen (handy on a narrow terminal); while zoomed, `]w` / `[w` switch which pane fills the screen, and whatever needs another pane takes its place: `a` shows the chat with the question box, `]c` or opening a reference shows the diff. `<leader>dz` again brings back the panes shown before. `:DifferPanes diff chat` (any of `files`, `diff`, `chat`; none: all three) or the toggle keys pick the panes directly. A hidden pane comes back as it was: the diff at the same line, or the source that was shown in its place. Following references automatically (`review.follow_references`) never brings back a hidden diff.

Move between panes with your usual window keys (`<C-w>h/j/k/l`, AstroNvim's `<C-h/j/k/l>`).
The file list has two views: `list` (one row per file with its directory, the default) and `tree` (files grouped under their directories, directories first; a directory holding only one subdirectory shares its line, as in `src/app/`). `]f` / `[f` follow the order on screen. In the tree, directories can be closed (`▸`, with the number of files they hold at the right edge) and opened again (`▾`); `]f` / `[f` skip the files of a closed directory, and a file that has to be shown (a reference, for example) opens its directories. The view you pick and the closed directories of each repository are kept for the next `:Differ` while Neovim runs; set the starting view with `ui.files_view`.

Outside the diff — any buffer of a file in the repository — `:DifferAsk` asks about the code itself: with a range about those lines, without one about the cursor line, `:DifferAsk file` about the whole file. Map it if you use it often:

```lua
vim.keymap.set("n", "<leader>da", "<cmd>DifferAsk<cr>", { desc = "Differ: ask about this line" })
vim.keymap.set("x", "<leader>da", ":DifferAsk<cr>", { desc = "Differ: ask about the selection" })
```

The code stays on screen: only the chat and its question box open, on the right of the current tab. `<CR>` on a code location in the answer opens it in the code window, `q` hides the chat (the conversation is kept; asking again or `:DifferToggleChat` shows it), `:Differ` opens the full review with the same conversation, and `:DifferClose` ends it.

The buffer's text is sent as it is (unsaved changes included); save it before applying a proposed change to it.

**Guided tour:** `:DifferTour` asks for the flow of the selected lines (or the cursor line) as a tour. The code window jumps from step to step, across files, with the explanation right under the lines (virtual lines: files are never changed). `<CR>` goes to the next step, `<BS>` back and `q` ends it, only in the buffer of the current step; the chat lists all steps, and `<CR>` there jumps to one. `:DifferTour how is the token refreshed?` asks your own question, `:DifferTour repo in what order are mails sent?` asks about the whole repository wherever the cursor is (no file needs to be open), `gw` in the chat tours the code you have been asking about, and `:DifferTourNext` / `:DifferTourPrev` / `:DifferTourEnd` work from anywhere.

An ordinary question about the flow or order of the code ("in what order are mails sent?") gets a tour too, when the AI judges that it asks for one: beside the code it starts by itself, in the review tab the steps wait in the chat. `review.auto_tour = false` keeps tours to `:DifferTour`. Asked where no file is open, `:DifferAsk` and `:DifferTour` are about the repository.

`:DifferAsk repo` asks about the repository and its git history ("when and why did this change?"). Claude Code and the `api` provider read the history through four read-only tools that differ provides (log, show, blame, old versions of files), and Codex by running `git` in its read-only sandbox. Turn it off with `ai.history = false` (this removes the tools; Codex can still run `git`).

Commands: `:Differ`, `:DifferFilesView [list|tree]`, `:DifferComment`, `:DifferComments`, `:DifferCommentsClear`, `:DifferSubmit`, `:DifferEdit`, `:DifferTerminalLog`, `:DifferExplain [question]`, `:DifferExplainToggle`, `:DifferExplainClear`, `:DifferAsk [hunk|file|all|repo]`, `:DifferTour [repo] [question]`, `:DifferTourNext`, `:DifferTourPrev`, `:DifferTourEnd`, `:DifferCancel`, `:DifferReset`, `:DifferTerminal`, `:DifferBack`, `:DifferToggleChat`, `:DifferToggleFiles`, `:DifferToggleDiff`, `:DifferZoom`, `:DifferPanes [files] [diff] [chat]`, `:DifferRefresh`, `:DifferClose`, `:DifferNextHunk`, `:DifferPrevHunk`.

## Configuration

Defaults (see `lua/differ/config.lua`):

```lua
require("differ").setup({
  ai = {
    provider = "claude",          -- "claude" | "codex" | "api" | "mock"
    history = true,               -- the AI may read the git history (see :DifferAsk repo)
    max_context_chars = 60000,    -- upper bound for the diff sent with a question
    exclude = { ".env", ".env.*", "*.pem", "*.key", "id_rsa*", "secrets/**" }, -- never sent to the AI
    claude = { cmd = "claude", model = nil, extra_args = {}, timeout_ms = 300000 },
    codex = { cmd = "codex", model = nil, extra_args = {}, timeout_ms = 300000 },
    api = { format = "anthropic", url = nil, model = nil, api_key_env = nil, auth_cmd = nil,
            max_tokens = 16000, effort = "medium", fallbacks = "default", structured = true,
            max_steps = 25, headers = {}, curl = "curl", timeout_ms = 300000 },
  },
  git = { base = nil, include_untracked = true }, -- base nil = HEAD
  ui = { files_width = 38, files_view = "list", chat_width = 50, syntax = true, word_diff = true }, -- files_view: "list" | "tree"
  review = { auto_refresh = true, refresh_debounce_ms = 300, follow_references = true, auto_tour = true },
  keys = { ... },                 -- set any key to false to disable it
})
```

## Codex

```lua
require("differ").setup({ ai = { provider = "codex", codex = { model = nil } } })
```

Everything works as with Claude Code, with these differences:

- Codex reads the repository by running commands in its read-only sandbox (`rg`, `sed -n`, `git log`, ...). The chat lists them under Read, Search and Find; other commands are listed under Run.
- Answers arrive in one piece when Codex finishes, not word by word.
- The change request (`S` → Codex) opens Codex with a read-only sandbox where every write needs your approval (`--ask-for-approval on-request`). "Continue the earlier session" resumes the most recent interactive Codex session of the repository (`codex resume --last`), since Codex cannot be given a session id in advance.
- MCP servers in your Codex config are still loaded (Codex has no switch to turn them off per run); a call to one aborts the request.
- Flags were checked against the current Codex CLI (`exec --json`, `--output-schema`, `exec resume`); pass anything your version needs in `ai.codex.extra_args`.

## HTTP APIs

`ai.provider = "api"` talks to a model over HTTP with `curl`. The model cannot see your files, so differ gives it three read-only tools — `read_file`, `search` (`git grep`) and `list_files`, plus the git history tools with `ai.history` — and runs them itself, inside the repository: paths outside it, inside `.git` or matching `ai.exclude` are refused, and nothing is ever written. Answers, references and proposed changes work as with the CLI providers.

Anthropic (the default format):

```lua
require("differ").setup({ ai = { provider = "api" } }) -- model: claude-opus-5-6
```

```
ant auth login   # or set ANTHROPIC_API_KEY, ant CLI: https://platform.claude.com/docs/en/cli-sdks-libraries/cli/quickstart
```

differ reads `ANTHROPIC_API_KEY`, then `ANTHROPIC_AUTH_TOKEN`, then the profile of `ant auth login` (`ant auth print-credentials --access-token`); set `api.auth_cmd` to any command that prints a token. Claude Opus 5.6 needs 30-day data retention; under zero data retention set `api.model = "claude-opus-5-5"`. Requests use adaptive thinking at `effort = "medium"` and server-side refusal fallbacks (`fallbacks = "default"`; set `false` to turn them off, as for a proxy or an older model).

OpenAI-compatible:

```lua
-- OpenAI
ai = { provider = "api", api = { format = "openai", model = "<model>" } }            -- OPENAI_API_KEY
-- Ollama (no key)
ai = { provider = "api", api = { format = "openai", model = "qwen2.5-coder",
       url = "http://localhost:11434/v1/chat/completions", structured = false } }
-- OpenRouter
ai = { provider = "api", api = { format = "openai", model = "<model>",
       url = "https://openrouter.ai/api/v1/chat/completions", api_key_env = "OPENROUTER_API_KEY" } }
```

`structured = true` asks for the answer as JSON in differ's schema (`response_format` json_schema); turn it off for servers that do not support it — a plain-text answer is then shown as it is, without references. The model needs tool calling to read files; without it, it answers from the diff alone.

Differences from the CLI providers: the conversation is kept in Neovim's memory (`:DifferReset` forgets it); answers arrive in one piece; there is no terminal UI, so `T` and the edit session of the change request are not available (send the comments to the chat instead). Keys are taken from the environment or a command and passed to `curl` in a temporary file readable only by you, never on the command line.

## Safety

- Claude Code: every request passes `--tools Read,Grep,Glob --permission-mode dontAsk --strict-mcp-config`, also on resumed sessions. With `ai.history`, differ's own read-only git history tools are added; they never show files matching `ai.exclude`. The adapter checks the tool list Claude reports and aborts if it contains anything else.
- Codex: every request runs `codex exec --sandbox read-only -c approval_policy="never"`, also on resumed threads, so commands Codex runs can read but never write. The adapter aborts if Codex still reports a file change or an MCP tool call.
- Diffs of files matching `ai.exclude` are not sent.
- Paths returned by the AI are untrusted: they must resolve (symlinks included) to a file inside the repository, otherwise they are refused.
- Anything the AI reads or sees (diff text, files) is treated as data by the system prompt, but the tool restriction — not the prompt — is what keeps it read-only.
- Proposed changes are untrusted too, and are checked again when you apply them: the file must be inside the repository (symlinks included) and not inside `.git` or matching `ai.exclude`; its buffer must have no unsaved changes; the text to replace must occur exactly once in the file as it is now; a new file is only created where none exists. Anything else is refused and shown in the chat.
- Questions and the diff you ask about are sent to Anthropic through the Claude Code CLI, or to OpenAI through the Codex CLI; with `api`, to the configured URL, together with the contents of the files the model reads through its tools.

## Development

```
make test        # needs plenary.nvim (PLENARY=/path/to/plenary.nvim if not auto-detected)
```

Tests use fake `claude`, `codex` and `curl` scripts and the mock adapter, so they run offline.

## License

MIT
