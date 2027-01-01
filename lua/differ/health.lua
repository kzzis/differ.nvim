--- :checkhealth differ — what differ needs, and whether it is there. Reads only: it runs no AI and
--- no auth command, and never shows a credential.
local M = {}

local h = vim.health

---@param cmd string
---@param args string[]?
---@return string? first line of `cmd --version`
local function version(cmd, args)
  local ok, res = pcall(function()
    return vim.system(vim.list_extend({ cmd }, args or { "--version" }), { text = true }):wait(5000)
  end)
  if ok and res.code == 0 then
    local line = vim.trim(((res.stdout ~= "" and res.stdout or res.stderr) or ""):match("[^\n]*") or "")
    line = line:match("[, ]version=([^,]+)") or line -- lazygit: commit=..., version=0.69.0, ...
    return #line > 48 and (line:match("^%S+ %S+") or line:sub(1, 48)) or line
  end
end

---@param cmd string
---@param what string
---@param advice string[]
---@param required boolean
local function executable(cmd, what, advice, required)
  if vim.fn.executable(cmd) == 1 then
    local v = version(cmd)
    h.ok(("%s: `%s`%s"):format(what, cmd, v and v ~= "" and (" (" .. v .. ")") or ""))
    return true
  end
  local report = required and h.error or h.warn
  report(("%s: `%s` is not on $PATH"):format(what, cmd), advice)
  return false
end

function M.check()
  local config = require("differ.config")
  local o = config.options or config.defaults -- setup() not called yet: the defaults

  h.start("differ: Neovim and git")
  if vim.fn.has("nvim-0.11") == 1 then
    h.ok("Neovim " .. tostring(vim.version()))
  else
    h.error("Neovim 0.11 or later is required (this is " .. tostring(vim.version()) .. ")")
  end
  executable("git", "git", { "Install git" }, true)
  local root = vim.fn.systemlist({ "git", "-C", vim.fn.getcwd(), "rev-parse", "--show-toplevel" })
  if vim.v.shell_error == 0 and root[1] then
    h.ok("The working directory is in the repository " .. root[1])
  else
    h.info("The working directory is not in a git repository (:Differ needs one; :Differ ask works in a file of one)")
  end

  local ai = o.ai or {}
  local provider = ai.provider or "claude"
  h.start("differ: AI (provider = " .. provider .. ")")
  if provider == "claude" then
    executable(ai.claude.cmd, "Claude Code CLI", {
      "Install Claude Code and log in: https://code.claude.com",
      'Or use another provider: ai.provider = "codex" | "api"',
    }, true)
  elseif provider == "codex" then
    executable(ai.codex.cmd, "Codex CLI", {
      "Install the Codex CLI and log in",
      'Or use another provider: ai.provider = "claude" | "api"',
    }, true)
  elseif provider == "api" then
    local api = ai.api or {}
    executable(api.curl or "curl", "curl", { "Install curl" }, true)
    local env = api.api_key_env or (api.format == "openai" and "OPENAI_API_KEY" or "ANTHROPIC_API_KEY")
    if vim.env[env] and vim.env[env] ~= "" then
      h.ok("$" .. env .. " is set")
    elseif api.format ~= "openai" and vim.env.ANTHROPIC_AUTH_TOKEN and vim.env.ANTHROPIC_AUTH_TOKEN ~= "" then
      h.ok("$ANTHROPIC_AUTH_TOKEN is set")
    elseif api.auth_cmd then
      if vim.fn.executable(api.auth_cmd[1]) == 1 then
        h.ok("ai.api.auth_cmd: `" .. api.auth_cmd[1] .. "` (not run here)")
      else
        h.error("ai.api.auth_cmd: `" .. tostring(api.auth_cmd[1]) .. "` is not on $PATH")
      end
    elseif api.format ~= "openai" and vim.fn.executable("ant") == 1 then
      h.ok("No key in the environment; the `ant` CLI is there (`ant auth login` provides one)")
    elseif api.format == "openai" then
      h.info("$" .. env .. " is not set (fine for a local server such as Ollama or LM Studio)")
    else
      h.error(
        "No credentials: $" .. env .. " is not set",
        { "Set $" .. env .. ", or run `ant auth login`, or set ai.api.auth_cmd" }
      )
    end
    if api.format == "openai" and not api.model then
      h.error('ai.api.model is required with format = "openai"')
    end
  elseif provider == "mock" then
    h.info("The mock provider answers without any AI (for trying the UI and demos)")
  else
    h.error("Unknown ai.provider: " .. tostring(provider), { 'Use "claude", "codex", "api" or "mock"' })
  end
  if ai.read_only == false then
    h.warn("ai.read_only = false: the AI may write files itself")
  end

  h.start("differ: optional")
  executable((o.lazygit or {}).cmd or "lazygit", "lazygit (:Differ lazygit)", {
    "https://github.com/jesseduffield/lazygit — only needed for :Differ lazygit",
  }, false)
  local ok_ts = pcall(vim.treesitter.language.inspect, "lua")
  if ok_ts then
    h.ok("Tree-sitter parsers are available (syntax highlighting in the diff)")
  else
    h.info("No Tree-sitter parser found; the diff falls back to regex syntax")
  end
end

return M
