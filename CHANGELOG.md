# Changelog

All notable changes to differ.nvim. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and versions follow [Semantic Versioning](https://semver.org/). Before 1.0, a minor version may change options or
commands; such changes are listed under **Changed**.

## [Unreleased]

### Added

- Proposed changes are shown **in the code**: the lines a change replaces are marked and the new text sits under
  them. `ga` applies, `gr` rejects (both move on to the next one), `gu` undoes, `<CR>` / `<BS>` move between
  proposals and `q` stops. `<CR>` on a proposal in the chat, or `:Differ changes`, shows it. Option
  `review.preview_edits`.
- `gu` (`keys.undo_edit`) undoes an applied change, while the file is as applying left it.
- `:Differ <subcommand>` for every command, with `<Tab>` completion and `:Differ help`.
- `:Differ commit [all]`: the AI drafts the commit message from the staged diff and the review conversation
  (questions, applied / rejected / undone proposals, comments); `:w` commits (`keys.commit`, `<leader>dm`).
- `:Differ lazygit [args]`: lazygit in a floating window; the review is read again when it exits
  (`keys.lazygit`, `<leader>dg`, option `lazygit`).
- `:checkhealth differ`.
- StyLua formatting, checked in CI (`make format`, `make lint`).
- A demo of a change request applied in the code and committed (`demo/record.sh changes`).

### Changed

- Messages, the README and the help use `:Differ <subcommand>`. The older `:DifferAsk`, `:DifferTour`,
  `:DifferToggleChat`, ... remain as aliases.

## [0.1.0] - 2026-12-31

The first release.

### Added

- Review tab with three panes — changed files (list or tree), a unified diff with word-level changes and
  syntax highlighting, and a conversation with the AI — that follows the working tree as it changes.
- Providers: the Claude Code CLI, the Codex CLI, an HTTP API (Anthropic Messages API or OpenAI-compatible), and a
  mock for trying the UI offline. The AI only reads; it may read the git history (`ai.history`).
- Ask about a hunk, a file, all changes, the selected lines, any code in the repository, or the repository itself.
  Answers link to the code they mention.
- Notes under a hunk: why it was written this way (`:DifferExplain`).
- Guided tours through the flow of the code, step by step in the code window, from a selection, an ordinary
  question or the whole repository.
- Proposed changes in the chat, written only when applied (`ga`, `gr`, `gA`).
- Review comments on diff lines, sent as a change request to the chat, to Claude Code / Codex, or as Markdown.
- One, two or three panes, and a zoomed pane.
- Continue the same session in the real Claude Code or Codex UI.
- README in English and Japanese with demo recordings.

[Unreleased]: https://github.com/kzzis/differ.nvim/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/kzzis/differ.nvim/releases/tag/v0.1.0
