--- MCP server (stdio, one JSON-RPC message per line) that lets the AI read the git history.
--- Claude Code starts it as `nvim -l history_server.lua <root> <exclude patterns as JSON>`: it runs in its
--- own process, needs nothing but Neovim and git, and offers only the read-only tools of git/history.lua.
local here = debug.getinfo(1, "S").source:sub(2)
vim.opt.runtimepath:prepend(vim.fn.fnamemodify(here, ":p:h:h:h:h"))

local history = require("differ.git.history")

local exclude = assert(_G.arg[2], "exclude list missing") -- on its own: assert also returns the message, which decode() would take as options
local ctx = { root = assert(_G.arg[1], "repository root missing"), exclude = vim.json.decode(exclude) }

local handlers = {
  initialize = function(params)
    return {
      protocolVersion = params.protocolVersion or "2025-06-18",
      capabilities = { tools = vim.empty_dict() },
      serverInfo = { name = "differ", version = "1" },
    }
  end,
  ping = function()
    return vim.empty_dict()
  end,
  ["tools/list"] = function()
    return { tools = history.tools }
  end,
  ["tools/call"] = function(params)
    local text, ok = history.call(ctx, params.name, params.arguments)
    return { content = { { type = "text", text = text } }, isError = not ok }
  end,
}

local function reply(msg)
  msg.jsonrpc = "2.0"
  io.stdout:write(vim.json.encode(msg), "\n")
  io.stdout:flush()
end

for line in io.stdin:lines() do
  local ok, msg = pcall(vim.json.decode, line, { luanil = { object = true, array = true } })
  if not ok or type(msg) ~= "table" then
    reply({ id = vim.NIL, error = { code = -32700, message = "Parse error" } })
  elseif msg.id ~= nil and msg.method then -- anything without an id is a notification
    local handler = handlers[msg.method]
    if handler then
      reply({ id = msg.id, result = handler(type(msg.params) == "table" and msg.params or {}) })
    else
      reply({ id = msg.id, error = { code = -32601, message = "Method not found" } })
    end
  end
end
