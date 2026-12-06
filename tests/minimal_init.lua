local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
vim.opt.runtimepath:prepend(root)
local candidates = {
  root .. "/.deps/plenary.nvim",
  vim.fn.stdpath("data") .. "/lazy/plenary.nvim",
  vim.fn.expand("~/.local/share/nvim/lazy/plenary.nvim"),
}
if vim.env.PLENARY then
  table.insert(candidates, 1, vim.env.PLENARY)
end
local found = false
for _, p in ipairs(candidates) do
  if vim.uv.fs_stat(p) then
    vim.opt.runtimepath:append(p)
    found = true
    break
  end
end
if not found then
  io.stderr:write("plenary.nvim not found; set PLENARY=/path/to/plenary.nvim\n")
  vim.cmd("cquit 1")
end
vim.cmd("runtime plugin/plenary.vim")
