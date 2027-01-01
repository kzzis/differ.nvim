local M = {}

--- Create the adapter for the configured provider.
---@param cfg DifferConfig
---@param root string? repository root; needed to let the AI read the git history
---@return DifferAdapter
function M.new(cfg, root)
  local provider = cfg.ai.provider
  if provider == "claude" then
    local opts = vim.tbl_extend("force", {}, cfg.ai.claude)
    if cfg.ai.history and root then
      opts.history = { root = root, exclude = cfg.ai.exclude }
    end
    return require("differ.ai.adapters.claude").new(opts)
  elseif provider == "api" then
    return require("differ.ai.adapters.api").new(
      vim.tbl_extend("force", cfg.ai.api or {}, { exclude = cfg.ai.exclude, history = cfg.ai.history })
    )
  elseif provider == "codex" then
    return require("differ.ai.adapters.codex").new(cfg.ai.codex)
  elseif provider == "mock" then
    return require("differ.ai.adapters.mock").new(cfg.ai.mock)
  end
  error("differ: unknown ai.provider '" .. tostring(provider) .. "'")
end

return M
