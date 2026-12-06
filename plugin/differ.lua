if vim.g.loaded_differ then
  return
end
vim.g.loaded_differ = true
require("differ.commands").register()
