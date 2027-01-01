# Requires plenary.nvim. Set PLENARY=/path/to/plenary.nvim if not auto-detected.
.PHONY: test format lint typecheck
test:
	nvim --headless --noplugin -u tests/minimal_init.lua \
	  -c "PlenaryBustedDirectory tests/ {minimal_init = 'tests/minimal_init.lua', sequential = true}"

format:
	stylua lua tests plugin demo/init.lua

lint:
	stylua --check lua tests plugin demo/init.lua

# lua-language-server (LUALS=/path/to/lua-language-server if it is not on $PATH); settings in .luarc.json
LUALS ?= lua-language-server
typecheck:
	VIMRUNTIME="$$(nvim --clean --headless -c 'lua io.write(vim.env.VIMRUNTIME)' +qa)" \
	  $(LUALS) --check . --configpath .luarc.json --checklevel=Warning --check_format=pretty
