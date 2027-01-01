---@class DifferConfig
---@field ai { provider: string, read_only: boolean, history: boolean, max_context_chars: integer, exclude: string[], claude: { cmd: string, model: string?, extra_args: string[], timeout_ms: integer }, codex: { cmd: string, model: string?, extra_args: string[], timeout_ms: integer }, mock: DifferMockOptions?, api: DifferApiOptions }
---@field git { base: string?, include_untracked: boolean }
---@field lazygit { cmd: string, width: number, height: number, border: string|string[] }
---@field ui { layout: string, files_width: integer, files_view: "list"|"tree", chat_width: integer, syntax: boolean, word_diff: boolean, icons: table<string, string> }
---@field review { persist: boolean, auto_refresh: boolean, refresh_debounce_ms: integer, follow_references: boolean, auto_tour: boolean, preview_edits: boolean }
---@field keys table<string, string|false> buffer-local keymaps of the review UI (false disables)

local M = {}

---@type DifferConfig
M.defaults = {
  ai = {
    provider = "claude", -- "claude" | "codex" | "api" | "mock"
    read_only = true, -- the AI only reads; changes it proposes are written by differ when you apply them
    history = true, -- the AI may read the git history (log, show, blame, old versions of files)
    max_context_chars = 60000, -- upper bound for the diff sent with a question
    -- files whose diffs are never sent to the AI (matched against the path and the file name)
    exclude = {
      ".env",
      ".env.*",
      "*.pem",
      "*.key",
      "*.p12",
      "*.pfx",
      "id_rsa*",
      "id_ed25519*",
      "*.keystore",
      "secrets/**",
    },
    claude = { cmd = "claude", model = nil, extra_args = {}, timeout_ms = 300000 },
    codex = { cmd = "codex", model = nil, extra_args = {}, timeout_ms = 300000 },
    -- provider "mock": no AI at all, for trying the UI offline and for demos (see DifferMockOptions)
    mock = { words_per_tick = 3, delay_ms = 0, tool_delay_ms = 0 },
    -- HTTP API: the Anthropic Messages API, or an OpenAI-compatible chat completions API
    api = {
      format = "anthropic", -- "anthropic" | "openai" (OpenAI, OpenRouter, Ollama, LM Studio, ...)
      url = nil, -- nil: https://api.anthropic.com/v1/messages or https://api.openai.com/v1/chat/completions
      model = nil, -- nil: claude-opus-5-6 (anthropic); required for openai
      api_key_env = nil, -- nil: ANTHROPIC_API_KEY / OPENAI_API_KEY (anthropic also: ANTHROPIC_AUTH_TOKEN, then `ant auth login`)
      auth_cmd = nil, -- argv that prints a bearer token, e.g. { "pass", "show", "openai" }
      max_tokens = 16000,
      effort = "medium", -- anthropic output_config.effort ("low" | "medium" | "high" | "xhigh" | "max"; nil: the API's default)
      fallbacks = "default", -- anthropic server-side fallbacks when a model declines (false: off)
      structured = true, -- ask for the answer as JSON in the schema (structured outputs)
      max_steps = 25, -- tool rounds before the model has to answer
      headers = {},
      curl = "curl",
      timeout_ms = 300000,
    },
  },
  git = { base = nil, include_untracked = true }, -- nil: HEAD (or the empty tree before the first commit)
  -- :Differ lazygit — lazygit in a floating window (size: fraction of the editor)
  lazygit = { cmd = "lazygit", width = 0.9, height = 0.9, border = "rounded" },
  -- files_view: "list" (name + directory per row) or "tree" (grouped by directory); `t` switches
  ui = {
    layout = "three-pane",
    files_width = 38,
    files_view = "list",
    chat_width = 50,
    syntax = true,
    word_diff = true,
    -- Nerd Font icons; set your own text for a font without them
    icons = {
      user = "󰌢", -- nf-md-laptop
      ai = "󰚩", -- nf-md-robot
      tour = "󰆋", -- nf-md-compass
      note = "󰌵", -- nf-md-lightbulb
    },
  },
  -- auto_tour: a question about the flow or order of the code gets a guided tour too (:Differ tour always does)
  -- preview_edits: proposed changes are shown in the code (beside the chat) as soon as they arrive
  review = {
    persist = false,
    auto_refresh = true,
    refresh_debounce_ms = 300,
    follow_references = true,
    auto_tour = true,
    preview_edits = true,
  },
  -- Buffer-local keys. Pane movement is left to Vim (<C-w>...) and your own window mappings.
  keys = {
    open = "<CR>", -- file list: focus the diff (tree view, on a directory: open / close it) / diff: jump to source
    files_view = "t", -- file list: switch between the list and the tree view (:Differ files list|tree)
    toggle_dir = "za", -- file list, tree view: open / close the directory (on a file: close its directory)
    close_dirs = "zM", -- file list, tree view: close all directories
    open_dirs = "zR", -- file list, tree view: open all directories
    next_hunk = "]c", -- accepts a count, like Vim's diff-mode motion
    prev_hunk = "[c",
    next_file = "]f",
    prev_file = "[f",
    refresh = "R",
    close = "q",
    ask = "a", -- normal: current hunk (file list: current file); visual: selected lines; chat pane: follow-up
    cancel = "<C-c>", -- cancel the running AI request
    open_ref = "<CR>", -- chat pane: show the code of the reference under the cursor in the centre pane
    apply_edit = "ga", -- chat pane: apply the change the AI proposed under the cursor (a failed one: try again); also on a change shown in the code
    reject_edit = "gr", -- chat pane: reject the proposed change under the cursor (also on a change shown in the code)
    apply_all_edits = "gA", -- chat pane: apply every pending change of that answer
    undo_edit = "gu", -- chat pane or a change shown in the code: undo an applied change
    back = "<BS>", -- centre pane: return from a shown source to the diff
    next_turn = "]]", -- chat pane: next / previous question (folds: za, zM, zR)
    prev_turn = "[[",
    input_submit = "<CR>", -- question box: send (insert and normal mode)
    input_newline = "<C-j>", -- question box: new line
    tour = "gw", -- chat pane: walk through the code the conversation is about, step by step (:Differ tour)
    tour_next = "<CR>", -- code window, only while a tour is shown there: next step
    tour_prev = "<BS>", -- previous step
    tour_end = "q", -- end the tour
    explain = "K", -- diff: ask why this hunk was implemented this way (a box with the default question; Enter sends it, or edit it first)
    explain_quick = "gK", -- diff: same, with the default question and no box
    explain_toggle = "gh", -- diff: show / hide the notes
    comment = "c", -- diff: comment on the line (visual: on the selected lines); the same key edits it, an empty text deletes it
    comments = "gC", -- diff: list the comments
    comment_submit = "S", -- diff: send the comments as a change request (chat / Claude Code / Markdown)
    terminal_edit = "gT", -- continue the Claude Code session that may edit files (started from a change request)
    terminal_log = "gL", -- show the output of the last Claude Code view again (q goes back)
    terminal = "T", -- continue the conversation in the real Claude Code UI (:Differ terminal)
    zoom = "<leader>dz", -- show the pane under the cursor full screen; again: the panes shown before (:Differ zoom)
    next_pane = "]w", -- next / previous pane; while zoomed, show it full screen instead
    prev_pane = "[w",
    toggle_chat = "<leader>dc", -- show / hide the conversation pane (:Differ chat)
    toggle_files = "<leader>dl", -- show / hide the file list (:Differ files)
    toggle_diff = "<leader>dd", -- show / hide the diff pane (:Differ diff)
    commit = "<leader>dm", -- the AI drafts the commit message for the staged changes (:Differ commit); :w commits
    lazygit = "<leader>dg", -- open lazygit in a floating window (:Differ lazygit); the review is read again when it exits
  },
}

---@type DifferConfig
M.options = vim.deepcopy(M.defaults)

---@param opts table?
---@return DifferConfig
function M.setup(opts)
  M.options = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), opts or {})
  return M.options
end

return M
