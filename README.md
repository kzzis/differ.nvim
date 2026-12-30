<div align="center">

<img src="assets/banner.svg" alt="differ.nvim — read code with AI, step by step" width="100%">

<p>
<a href="https://github.com/kzzis/differ.nvim/actions/workflows/test.yml"><img src="https://img.shields.io/github/actions/workflow/status/kzzis/differ.nvim/test.yml?branch=main&style=flat-square&label=tests" alt="tests"></a>
<img src="https://img.shields.io/badge/Neovim-0.11%2B-57A143?style=flat-square&logo=neovim&logoColor=white" alt="Neovim 0.11+">
<img src="https://img.shields.io/badge/Lua-2C2D72?style=flat-square&logo=lua&logoColor=white" alt="Lua">
<img src="https://img.shields.io/badge/Claude_Code-D97757?style=flat-square&logo=claude&logoColor=white" alt="Claude Code">
<img src="https://img.shields.io/badge/Codex-412991?style=flat-square&logo=openai&logoColor=white" alt="Codex">
<a href="LICENSE"><img src="https://img.shields.io/github/license/kzzis/differ.nvim?style=flat-square" alt="MIT"></a>
</p>

**English** · [日本語](README.ja.md)

[Guided tours](#guided-tours) · [Install](#install) · [Quick start](#quick-start) · [Features](#features) · [Configuration](#configuration) · [Providers](#providers) · [Safety](#safety)

</div>

<br>

<p align="center">
<b>Ask “how does this work?” — then walk through the answer in your own code.</b><br>
differ.nvim reads code with Claude, Codex or any model behind an API, and shows every answer where it belongs: next to the lines it talks about.
</p>

<p align="center">
  <img src="assets/tour-en.gif" alt="Guided tour: select a function, ask, and step through the flow across files" width="100%">
  <br>
  <sub>The demo runs on the <a href="demo/sample">sample repository</a> with a scripted answer (<code>ai.provider = "mock"</code>) — see <a href="#demo">Demo</a> · <a href="assets/tour-en.mp4">MP4</a></sub>
</p>

<br>

<table>
<tr>
<td width="33%" valign="top">

### 🧭 Guided tours
Ask how it works and get a path through the code. The window jumps step by step, across files, with each explanation under its lines.

</td>
<td width="33%" valign="top">

### 🔍 Review AI-written changes
Changed files, a unified diff with word diff and syntax colours, and the conversation — side by side.

</td>
<td width="33%" valign="top">

### 📍 Answers point back to the code
References open in place, the diff follows the answer, and <code>path:line</code> in the text is clickable.

</td>
</tr>
<tr>
<td width="33%" valign="top">

### 🔒 Read-only by design
The AI can only read. Proposed changes are diffs that differ writes only when you apply them.

</td>
<td width="33%" valign="top">

### 💬 Ask about any code
Not just the diff: any line, selection, file or the whole repository and its git history.

</td>
<td width="33%" valign="top">

### 🔌 Bring your own AI
Claude Code or Codex with your subscription (no API key), or any model over HTTP — Anthropic, OpenAI, OpenRouter, Ollama, LM Studio.

</td>
</tr>
</table>

<p align="center"><i>AI writes code faster than we can read it. differ.nvim is built for the reading part.</i></p>

## Guided tours

A tour is an answer given as ordered steps through the code: "the request lands here, then this is called, then that is written". differ shows each step **in the code itself** — the lines are highlighted and the explanation is drawn under them as virtual lines, so your files are never changed.

```
  12 export async function placeOrder(body: OrderRequest) {
  13   if (!body.customerId || !body.items?.length) {
  14     return { status: 400, json: { error: "customerId and items are required" } };
  15   }
     ╭─ 󰆋 1/7
     │ POST /orders lands here (server.ts routes it by method and path). Without
     │ customerId or items the request ends with 400 before anything is touched.
     ╰─ <CR> next · q end
```

### Start a tour

| From | How |
|---|---|
| Any buffer of a file in the repository | Select the lines and run `:'<,'>DifferTour` (or `:DifferTour` for the cursor line). The question box opens; type your question, or press `<CR>` to send the default one (it is in Japanese, so the answer will be too — type your own for English). |
| With your own question | `:DifferTour how is the token refreshed?` asks it right away. |
| The whole repository | `:DifferTour repo in what order are mails sent?` asks about the whole repository, wherever the cursor is. Where no file is open, `:DifferTour` (and `:DifferAsk`) are about the repository anyway. |
| An ordinary question | Ask about the flow or order of the code with `:DifferAsk` or `a` ("in what order are mails sent?") and the answer is a tour when the AI judges that the question asks for one. Beside the code it starts by itself; in the review tab the steps wait in the chat. `review.auto_tour = false` keeps tours to `:DifferTour`. |
| The chat | `gw` tours the code the conversation is about — ask first, then say "show me". |
| The review tab (`:Differ`) | Select lines in the diff or the shown source and run `:DifferTour`; the tour opens in an ordinary tab page so the code has the whole screen. |

Map it if you use it often:

```lua
vim.keymap.set("n", "<leader>dt", "<cmd>DifferTour<cr>", { desc = "Differ: tour from this line" })
vim.keymap.set("x", "<leader>dt", ":DifferTour<cr>", { desc = "Differ: tour of the selection" })
```

### Walk through it

While the AI answers, the chat shows what it reads and searches. When the answer arrives the code window jumps to step 1.

| Where | Key | Action |
|---|---|---|
| buffer of the current step | `<CR>` | next step (opens the next file if needed) |
| buffer of the current step | `<BS>` | previous step |
| buffer of the current step | `q` | end the tour: the highlights and notes disappear |
| chat | `<CR>` on a step | jump to that step |
| anywhere | `:DifferTourNext` / `:DifferTourPrev` / `:DifferTourEnd` | the same from any window (`:DifferTourNext` after the end starts the last tour again) |

The step keys exist **only in the buffer of the current step and only while the tour is on**; your own mappings on `<CR>`, `<BS>` and `q` come back when the tour moves on or ends. Change them with `keys.tour_next`, `keys.tour_prev`, `keys.tour_end` (and `keys.tour` for `gw`).

The chat keeps the whole tour: a one-to-three sentence summary, then every step with its location and explanation, the current one marked `▶`. Ask a follow-up (`a`) about any step — the conversation goes on as usual.

<details>
<summary><b>How it works</b></summary>

- The question is sent with the selected code (or the cursor line) and an instruction to answer as a tour: 3 to 12 steps in the order the code runs, each pointing at a short range of current lines, with at most five lines of text.
- The AI reads the repository with its read-only tools and follows calls into other files.
- Steps are untrusted like any reference: a path must resolve inside the repository (symlinks included), or the step is refused with a warning and you can go on to the next one.
- If the answer arrives while you are typing elsewhere, differ does not steal the cursor: "The tour is ready: `:DifferTourNext` starts it".

</details>

## Requirements

- Neovim 0.11+
- `git`
- One AI provider:
  - [Claude Code](https://claude.com/claude-code) logged in (`claude` on `$PATH`), or
  - the [Codex CLI](https://github.com/openai/codex) logged in (`codex login`, `codex` on `$PATH`), or
  - `curl` and an API key (or a local server such as Ollama) for the [HTTP provider](#http-apis), or
  - nothing at all: the [`mock` provider](#mock) tries the UI offline
- A [Nerd Font](https://www.nerdfonts.com) for the icons (or set your own in `ui.icons`)
- Optional: `nvim-web-devicons` or `mini.icons` (file icons), treesitter parsers (syntax colours)

## Install

[lazy.nvim](https://github.com/folke/lazy.nvim):

```lua
{
  "kzzis/differ.nvim",
  cmd = { "Differ", "DifferAsk", "DifferTour", "DifferClose", "DifferRefresh", "DifferToggleChat",
          "DifferCancel", "DifferReset", "DifferTerminal", "DifferBack" },
  keys = {
    { "<leader>df", "<cmd>Differ<cr>", desc = "Differ: review changes" },
    { "<leader>dt", "<cmd>DifferTour<cr>", desc = "Differ: tour from this line" },
    { "<leader>dt", ":DifferTour<cr>", mode = "x", desc = "Differ: tour of the selection" },
    { "<leader>da", "<cmd>DifferAsk<cr>", desc = "Differ: ask about this line" },
    { "<leader>da", ":DifferAsk<cr>", mode = "x", desc = "Differ: ask about the selection" },
  },
  opts = {},
}
```

Other plugin managers: add the repository and call `require("differ").setup({})`.

## Quick start

1. Open any file of a git repository, select a function and run `:'<,'>DifferTour`. Press `<CR>` to send the default question, then `<CR>` to step through the answer.
2. After the AI has written some code, run `:Differ` to review the changes: `]c` / `[c` move between hunks, `K` explains why a hunk was written this way, `a` asks about it.

## Features

### Review the diff

`:Differ` opens a tab with three panes:

```
┌ Changes ──┬ diff ─────────────────────┬ Claude ─────────────┐
│ files     │ unified diff of the file  │ question / answer   │
│ + status  │ (word diff, syntax)       │ code under each ref │
└───────────┴───────────────────────────┴─────────────────────┘
```

- Git changes against `HEAD` (staged, unstaged and untracked), refreshed automatically when files change. Set `git.base` to compare with another revision.
- The file list has two views: `list` (one row per file with its directory) and `tree` (files grouped under directories; a directory holding only one subdirectory shares its line, as in `src/app/`). `t` switches. In the tree, directories close (`▸`, with the number of files they hold) and open (`▾`); `]f` / `[f` follow the order on screen and skip closed directories. The view and the closed directories of each repository are kept for the next `:Differ` while Neovim runs; `ui.files_view` sets the starting view.
- Ask about the current hunk, selected diff lines (`a`), a file (`a` in the file list) or all changes (`:DifferAsk all`). Follow-up questions keep the context.
- When an answer points at code, the diff moves there by itself (`review.follow_references = false` stops that). Answers show the referenced code underneath; `<CR>` opens it in the centre pane — also for `path:line` written in the text, and for the previous version of deleted lines.

### "Why was it written this way?" notes

`K` on a hunk asks the AI why it was implemented this way and shows a short note right under the hunk header. `K` opens a question box with the default question filled in (Enter sends it, or edit it first); `gK` asks right away; in visual mode both work on just the selected lines. Notes are virtual lines only — files, git and the diff are never changed — and disappear when their hunk changes. `gh` shows / hides them. `a` on a hunk with a note continues from it: the note's question and answer open the chat and the AI gets them with the diff.

### Ask about any code

Not only the diff. Select code in the source shown in the centre pane (`a` / visual `a`), or in **any buffer of a file in the repository** (`:'<,'>DifferAsk`), and ask about it or ask for a change. With a range it asks about those lines, without one about the cursor line, and `:DifferAsk file` about the whole file.

In an ordinary buffer the code stays on screen: only the chat and its question box open on the right of the current tab, even with no changes. `<CR>` on a code location in the answer opens it in the code window, `q` hides the chat (the conversation is kept; asking again or `:DifferToggleChat` shows it), `:Differ` opens the full review with the same conversation and `:DifferClose` ends it. The buffer's text is sent as it is, unsaved changes included.

### Proposed changes

Ask for a change in the chat ("add a nil check here", "rename this") and the AI proposes edits. Each one is shown in the chat as a small diff, and nothing is written until you apply it: `ga` applies one, `gA` all of that answer, `gr` rejects one (a failed one can be applied again). differ writes the file itself, the diff pane refreshes, and the next question tells the AI which proposals you applied or rejected. Save a buffer before applying a change to it.

### Review comments and change requests

`c` on a line (or a selection) adds a review comment; the same key edits it and an empty text deletes it. `gC` lists the comments. Comments follow their lines after a reload and are marked outdated when the lines change.

`S` sends them all as one change request:

- to the **read-only chat**,
- to **Claude Code**: an interactive session that may edit files but asks before every edit. The session is remembered for the repository while Neovim runs — sending again offers to continue it, `gT` reopens it, and when it exits its output stays available with `gL`,
- **copied as Markdown**, or **saved as a file**.

Only the Claude Code option edits anything.

### Git history

`:DifferAsk repo` asks about the repository and its history ("when and why did this change?"); so does `:DifferAsk` where no file is open. Claude Code and the HTTP provider read the history through four read-only tools that differ provides (log, show, blame, old versions of files); Codex runs `git` in its read-only sandbox. Turn it off with `ai.history = false` (this removes the tools; Codex can still run `git`).

### Panes and layout

- One, two or three panes. `<leader>dz` shows the pane you are in full screen (handy on a narrow terminal); while zoomed, `]w` / `[w` switch which pane fills the screen, and whatever needs another pane takes its place (`a` shows the chat with the question box, `]c` or opening a reference shows the diff). `<leader>dz` again brings back the panes shown before.
- `:DifferPanes diff chat` (any of `files`, `diff`, `chat`; none: all three) or `<leader>dl` / `<leader>dc` / `<leader>dd` pick the panes directly. A hidden pane comes back as it was. Following references never brings back a hidden diff.
- Move between panes with your usual window keys (`<C-w>h/j/k/l`, AstroNvim's `<C-h/j/k/l>`), or `]w` / `[w`.
- Mouse: click a file to select it (double click: go to its diff), click a code location or a file in the chat to open it, click `Files` / `Chat` in the centre pane's top bar to show or hide those panes.
- `:DifferTerminal` (`T` in the chat) continues the same session in the real Claude Code or Codex UI.

## Keys

<details>
<summary>All keys — buffer-local, every one configurable in <code>keys</code></summary>

Buffer-local, all configurable in `keys` (set one to `false` to disable it).

| Pane | Key | Action |
|---|---|---|
| any | `]c` `[c` | next / previous hunk (accepts a count) |
| any | `]f` `[f` | next / previous file |
| any | `R` | refresh now |
| any | `q` | close |
| any | `<C-c>` | cancel the running request |
| any | `<leader>dl` / `<leader>dc` / `<leader>dd` | show / hide the file list / the chat / the diff |
| any | `<leader>dz` | zoom the pane under the cursor; again: back to the panes shown before |
| any | `]w` `[w` | next / previous pane (while zoomed: show that pane full screen) |
| files | `<CR>` | focus the diff (tree view, on a directory: open / close it) |
| files | `a` | ask about the file |
| files | `t` | switch between the list and the tree view |
| files (tree) | `za` / `zM` / `zR` | open or close the directory / close all / open all |
| diff | `<CR>` | open the source at this line (deleted line: previous version) |
| diff | `a` / visual `a` | ask about the hunk / the selected lines |
| diff | `K` / `gK` (also visual) | explain why the hunk was written this way: with a question box / right away |
| diff | `gh` | show / hide the notes |
| diff | `c` / visual `c` | comment on the line / the selected lines |
| diff | `gC` | list the comments |
| diff | `S` | send the comments as a change request |
| diff / chat | `gT` / `gL` | continue the Claude Code edit session / show its last output again |
| chat | `a` | follow-up question |
| chat | `<CR>` | open the reference or the tour step under the cursor |
| chat | `gw` | guided tour of the code the conversation is about |
| chat | `ga` / `gr` / `gA` | apply / reject the proposed change under the cursor / apply all of that answer |
| chat | `]]` `[[` | next / previous turn (folds: `za`, `zM`, `zR`) |
| chat | `T` | continue in the real Claude Code UI |
| tour step | `<CR>` / `<BS>` / `q` | next / previous step / end the tour |
| shown source | `<BS>` `q` | back to the diff |
| shown source | `a` / visual `a` | ask about the line / the selected lines (the file as it is now) |
| question box | `<CR>` / `<C-j>` | send / new line |

</details>

## Commands

<details>
<summary>All commands</summary>

| Command | Action |
|---|---|
| `:Differ` | open the review tab |
| `:DifferTour [repo] [question]` | guided tour from the range or the cursor line, or with `repo` of the whole repository |
| `:DifferTourNext` / `:DifferTourPrev` / `:DifferTourEnd` | move through the tour / end it |
| `:DifferAsk [hunk\|file\|all\|repo]` | ask about the code, the diff or the repository |
| `:DifferExplain [question]` / `:DifferExplainToggle` / `:DifferExplainClear` | note under the hunk / show or hide notes / clear them |
| `:DifferComment` / `:DifferComments` / `:DifferCommentsClear` / `:DifferSubmit` | review comments and the change request |
| `:DifferEdit` / `:DifferTerminalLog` | continue the edit session / show its output |
| `:DifferTerminal` | continue in the real Claude Code or Codex UI |
| `:DifferCancel` / `:DifferReset` | cancel the request / forget the conversation |
| `:DifferFilesView [list\|tree]` | file list view |
| `:DifferToggleFiles` / `:DifferToggleChat` / `:DifferToggleDiff` | show / hide a pane |
| `:DifferZoom` / `:DifferPanes [files] [diff] [chat]` | zoom / choose the panes |
| `:DifferNextHunk` / `:DifferPrevHunk` / `:DifferBack` | navigation |
| `:DifferRefresh` / `:DifferClose` | refresh / close |

See `:help differ` for the details.

</details>

## Configuration

<details>
<summary>Defaults</summary>

Defaults (see [`lua/differ/config.lua`](lua/differ/config.lua)):

```lua
require("differ").setup({
  ai = {
    provider = "claude",          -- "claude" | "codex" | "api" | "mock"
    history = true,               -- the AI may read the git history (see :DifferAsk repo)
    max_context_chars = 60000,    -- upper bound for the diff sent with a question
    exclude = { ".env", ".env.*", "*.pem", "*.key", "id_rsa*", "secrets/**" }, -- never sent to the AI
    claude = { cmd = "claude", model = nil, extra_args = {}, timeout_ms = 300000 },
    codex = { cmd = "codex", model = nil, extra_args = {}, timeout_ms = 300000 },
    mock = { words_per_tick = 3, delay_ms = 0, tool_delay_ms = 0 }, -- response = function(request) ... end
    api = { format = "anthropic", url = nil, model = nil, api_key_env = nil, auth_cmd = nil,
            max_tokens = 16000, effort = "medium", fallbacks = "default", structured = true,
            max_steps = 25, headers = {}, curl = "curl", timeout_ms = 300000 },
  },
  git = { base = nil, include_untracked = true }, -- base nil = HEAD
  ui = { files_width = 38, files_view = "list", chat_width = 50, syntax = true, word_diff = true,
         icons = { user = "󰌢", ai = "󰚩", tour = "󰆋", note = "󰌵" } },
  review = { auto_refresh = true, refresh_debounce_ms = 300, follow_references = true,
             auto_tour = true }, -- a question about the flow of the code gets a tour too
  keys = { tour = "gw", tour_next = "<CR>", tour_prev = "<BS>", tour_end = "q", ... },
})
```

</details>

## Providers

| Provider | Set | Needs |
|---|---|---|
| **Claude Code** (default) | — | `claude` CLI, logged in with your subscription |
| **Codex** | `ai.provider = "codex"` | `codex` CLI, `codex login` |
| **HTTP API** | `ai.provider = "api"` | `curl` + an API key, or a local server (Ollama, LM Studio) |
| **mock** | `ai.provider = "mock"` | nothing — try the UI offline, or script a demo |

### Claude Code

The default. Uses the `claude` CLI with your subscription login — no API key. Every request runs with only the `Read`, `Grep` and `Glob` tools (plus differ's read-only git history tools), so the AI can read but never edit.

### Codex

<details>
<summary>Details</summary>

```lua
require("differ").setup({ ai = { provider = "codex", codex = { model = nil } } })
```

Everything works as with Claude Code, with these differences:

- Codex reads the repository by running commands in its read-only sandbox (`rg`, `sed -n`, `git log`, ...). The chat lists them under Read, Search and Find; other commands are listed under Run.
- Answers arrive in one piece when Codex finishes, not word by word.
- The change request (`S` → Codex) opens Codex with a read-only sandbox where every write needs your approval (`--ask-for-approval on-request`). "Continue the earlier session" resumes the most recent interactive Codex session of the repository (`codex resume --last`), since Codex cannot be given a session id in advance.
- MCP servers in your Codex config are still loaded (Codex has no switch to turn them off per run); a call to one aborts the request.
- Flags were checked against the current Codex CLI (`exec --json`, `--output-schema`, `exec resume`); pass anything your version needs in `ai.codex.extra_args`.

</details>

### HTTP APIs

<details>
<summary>Details</summary>

`ai.provider = "api"` talks to a model over HTTP with `curl`. The model cannot see your files, so differ gives it three read-only tools — `read_file`, `search` (`git grep`) and `list_files`, plus the git history tools with `ai.history` — and runs them itself, inside the repository: paths outside it, inside `.git` or matching `ai.exclude` are refused, and nothing is ever written. Answers, references, tours and proposed changes work as with the CLI providers.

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

`structured = true` asks for the answer as JSON in differ's schema (`response_format` json_schema); turn it off for servers that do not support it — a plain-text answer is then shown as it is, without references or tour steps. The model needs tool calling to read files; without it, it answers from the diff alone.

Differences from the CLI providers: the conversation is kept in Neovim's memory (`:DifferReset` forgets it); answers arrive in one piece; there is no terminal UI, so `T` and the edit session of the change request are not available (send the comments to the chat instead). Keys are taken from the environment or a command and passed to `curl` in a temporary file readable only by you, never on the command line.

</details>

### mock

`ai.provider = "mock"` needs no AI: it answers with a canned reply, so you can try the UI offline. Give `ai.mock.response` a function of the request to script the answer (message, references, tour steps and the tools to show first); [`demo/init.lua`](demo/init.lua) does this for the recordings.

## Safety

The AI is kept read-only by **tool restrictions and sandboxes**, not by the prompt, and everything it returns is checked before it is used.

<details>
<summary>What exactly is enforced</summary>

- Claude Code: every request passes `--tools Read,Grep,Glob --permission-mode dontAsk --strict-mcp-config`, also on resumed sessions. With `ai.history`, differ's own read-only git history tools are added; they never show files matching `ai.exclude`. The adapter checks the tool list Claude reports and aborts if it contains anything else.
- Codex: every request runs `codex exec --sandbox read-only -c approval_policy="never"`, also on resumed threads, so commands Codex runs can read but never write. The adapter aborts if Codex still reports a file change or an MCP tool call.
- Diffs of files matching `ai.exclude` are not sent.
- Paths returned by the AI — references and tour steps — are untrusted: they must resolve (symlinks included) to a file inside the repository, otherwise they are refused.
- Anything the AI reads or sees (diff text, files) is treated as data by the system prompt, but the tool restriction — not the prompt — is what keeps it read-only.
- Proposed changes are untrusted too, and are checked again when you apply them: the file must be inside the repository (symlinks included) and not inside `.git` or matching `ai.exclude`; its buffer must have no unsaved changes; the text to replace must occur exactly once in the file as it is now; a new file is only created where none exists. Anything else is refused and shown in the chat.
- Questions and the code you ask about are sent to Anthropic through the Claude Code CLI, or to OpenAI through the Codex CLI; with `api`, to the configured URL, together with the contents of the files the model reads through its tools.

</details>

## Demo

The recordings above use [`demo/sample`](demo/sample), a small TypeScript order API (`POST /orders` → stock reservation → payment → order → event). They run differ with the `mock` provider and a scripted answer, so they are reproducible and need no login:

```sh
demo/setup.sh /tmp/shop-api          # copy the sample to /tmp/shop-api as a git repository
cd /tmp/shop-api && nvim -u /path/to/differ.nvim/demo/init.lua src/routes/orders.ts
# then: 12GV36G:DifferTour<CR><CR>  and <CR> / <BS> / q
```

`DEMO_LANG=ja` switches the scripted answer to Japanese. To record the GIFs again you need [VHS](https://github.com/charmbracelet/vhs), `ttyd`, `ffmpeg` and a Nerd Font:

```sh
demo/record.sh en    # assets/tour-en.gif and .mp4
demo/record.sh ja    # assets/tour-ja.gif and .mp4
```

With a real provider, try the same in the sample: the answers will be the AI's own.

## Development

```
make test        # needs plenary.nvim (PLENARY=/path/to/plenary.nvim if not auto-detected)
```

Tests use fake `claude`, `codex` and `curl` scripts and the mock adapter, so they run offline.

## License

MIT

---

<p align="center"><sub>If differ.nvim helps you read code, a ⭐ helps others find it.</sub></p>
