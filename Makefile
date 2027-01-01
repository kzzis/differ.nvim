# Requires plenary.nvim. Set PLENARY=/path/to/plenary.nvim if not auto-detected.
.PHONY: test format lint
test:
	nvim --headless --noplugin -u tests/minimal_init.lua \
	  -c "PlenaryBustedDirectory tests/ {minimal_init = 'tests/minimal_init.lua', sequential = true}"

format:
	stylua lua tests plugin demo/init.lua

lint:
	stylua --check lua tests plugin demo/init.lua
