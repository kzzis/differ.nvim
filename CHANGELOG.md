# Changelog

All notable changes to differ.nvim. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and versions follow [Semantic Versioning](https://semver.org/). Before 1.0, a minor version may change options or
commands; such changes are listed under **Changed**.

## [Unreleased]

### Added

- Issue templates (bug report with `:checkhealth differ`, feature request), a pull request template,
  `CONTRIBUTING.md` and `SECURITY.md`.
- CI: a type check with lua-language-server (`make typecheck`), and the tests on macOS too.
- Dependabot keeps the GitHub Actions up to date.
- A release badge in the README, and a social preview image (`assets/social-preview.png`).

### Fixed

- Type annotations that did not match the code (the chat's `apply`, `:Differ commit`, the search tool).
- No deprecated APIs on newer Neovim: `vim.text.diff` (0.12+) and `nvim_win_resize` (0.13+) are used where they
  exist, `vim.diff` and `nvim_win_set_width` on 0.11.

## [0.1.0] - 2027-01-01

The first release.

### Added

- One command, `:Differ <subcommand>`, with `<Tab>` completion and `:Differ help` (`:DifferAsk`, `:DifferTour`, ...
  also work).
- Review tab with three panes — changed files (list or tree), a unified diff with word-level changes and
  syntax highlighting, and a conversation with the AI — that follows the working tree as it changes.
- Providers: the Claude Code CLI, the Codex CLI, an HTTP API (Anthropic Messages API or OpenAI-compatible), and a
  mock for trying the UI offline. The AI only reads; it may read the git history (`ai.history`).
- Ask about a hunk, a file, all changes, the selected lines, any code in the repository, or the repository itself.
  Answers link to the code they mention.
- Notes under a hunk: why it was written this way (`:Differ explain`).
- Guided tours through the flow of the code, step by step in the code window, from a selection, an ordinary
  question or the whole repository.
- Review comments on diff lines, sent as a change request to the chat, to Claude Code / Codex, or as Markdown.
- One, two or three panes, and a zoomed pane.
- Continue the same session in the real Claude Code or Codex UI.
- Proposed changes, written only when applied: in the chat (`ga`, `gr`, `gA`) and **in the code**, where the
  lines a change replaces are marked and the new text sits under them. There `ga` applies, `gr` rejects (both
  move on to the next one), `<CR>` / `<BS>` move between proposals and `q` stops; `<CR>` on a proposal in the
  chat, or `:Differ changes`, shows it there (`review.preview_edits`).
- `gu` (`keys.undo_edit`) undoes an applied change, while the file is as applying left it.
- `:Differ commit [all]`: the AI drafts the commit message from the staged diff and the review conversation
  (questions, applied / rejected / undone proposals, comments); `:w` commits (`keys.commit`, `<leader>dm`) — only
  what the message was written for: changes made meanwhile stop the commit until you look again.
- `:Differ lazygit [args]`: lazygit in a floating window; the review is read again when it exits
  (`keys.lazygit`, `<leader>dg`, option `lazygit`).
- `:checkhealth differ`.
- README in English and Japanese with demo recordings (`demo/record.sh`).

[Unreleased]: https://github.com/kzzis/differ.nvim/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/kzzis/differ.nvim/releases/tag/v0.1.0
