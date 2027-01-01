# Contributing

Thanks for helping. Bug reports, ideas and pull requests are all welcome — for a larger change, open an issue first
so we can agree on the shape before you spend time on it.

## Setup

- Neovim 0.11+, git, [plenary.nvim](https://github.com/nvim-lua/plenary.nvim) for the tests
- [StyLua](https://github.com/JohnnyMorganz/StyLua) 2.x for formatting
- Optional: [lua-language-server](https://github.com/LuaLS/lua-language-server) for the type check

No AI login is needed: the tests use fake `claude`, `codex`, `curl` and `lazygit` scripts (`tests/fixtures/`) and
the `mock` provider. To try the UI by hand without an AI, set `ai = { provider = "mock" }`, or use the demo
setup (`demo/`).

## Checks

```sh
make test        # PLENARY=/path/to/plenary.nvim if it is not found
make lint        # StyLua check; `make format` formats
make typecheck   # lua-language-server; LUALS=/path/to/lua-language-server if it is not on $PATH
```

CI runs all three, with Neovim 0.11.0, stable and nightly on Linux and stable on macOS.

The type check leaves five diagnostics off for now (`diagnostics.disable` in `.luarc.json`: nil checks, undefined
or injected fields, argument and assignment types) — the code's annotations are not precise enough for them yet. A
pull request that makes one of them pass and turns it on is welcome.

## Writing a change

- **Tests:** every behaviour change comes with a test. UI behaviour is tested headless in `tests/ui/session_spec.lua`
  (see how the existing tests open a session with the mock provider and wait for it).
- **Safety:** the AI stays read-only by tool restrictions, not by the prompt, and everything it returns is untrusted.
  Keep both true; see *Safety* in the README and [SECURITY.md](SECURITY.md).
- **Docs:** a user-facing change updates README.md, README.ja.md (Japanese; write English if you cannot, and say so
  in the pull request) and `doc/differ.txt`, and gets a line in `CHANGELOG.md` under **Unreleased**.
- **Commits:** the history uses [Conventional Commits](https://www.conventionalcommits.org/) (`feat:`, `fix:`,
  `docs:`, `style:`, …) with a body that says why.

## Demo recordings

`demo/record.sh [tour|changes] [en|ja]` records the GIFs and MP4s in `assets/` with
[VHS](https://github.com/charmbracelet/vhs). They run on `demo/sample` with a scripted answer (`demo/init.lua`), so
they are the same every time. Record them again when the UI they show changes.

## Releases

Maintainers: move the **Unreleased** notes in `CHANGELOG.md` under a new version heading, merge, then push a tag
such as `v0.2.0`. The release workflow creates the GitHub release from that section.
