local M = {}

--- Create the adapter for the configured provider.
---@param cfg DifferConfig
---@return DifferAdapter
function M.new(cfg)
  local provider = cfg.ai.provider
  if provider == "claude" then
    return require("differ.ai.adapters.claude").new(cfg.ai.claude)
  elseif provider == "api" then
    return require("differ.ai.adapters.api").new(vim.tbl_extend("force", cfg.ai.api or {}, { exclude = cfg.ai.exclude }))
  elseif provider == "codex" then
    return require("differ.ai.adapters.codex").new(cfg.ai.codex)
  elseif provider == "mock" then
    return require("differ.ai.adapters.mock").new()
  end
  error("differ: unknown ai.provider '" .. tostring(provider) .. "'")
end

return M
