--- Mock adapter: no process, no network. Used by tests and for trying the UI (ai.provider = "mock").
local M = {}

---@class DifferMockOptions
---@field words_per_tick integer?
---@field delay_ms integer? delay between chunks (0 = on the next loop iteration)
---@field fail string? when set, send() ends with this error
---@field tools DifferTool[]? tool calls reported before the answer
---@field tool_delay_ms integer? delay between tool calls (the answer starts after the last one)
---@field response (fun(request: DifferRequest): DifferResponse)? override the answer (it may carry `tools`, reported before it)

---@class DifferMockAdapter : DifferAdapter
---@field requests DifferRequest[] every request received (for assertions)
---@field resets integer
local Adapter = {}
Adapter.__index = Adapter

---@param opts DifferMockOptions?
function M.new(opts)
  return setmetatable({ opts = opts or {}, requests = {}, resets = 0 }, Adapter)
end

function Adapter:reset()
  self.resets = self.resets + 1
end

local function default_response(request)
  local meta = request.meta or {}
  local refs = {}
  if meta.path then
    refs[1] = { file = meta.path, line = meta.line or 1, side = "new", description = "mock reference" }
  end
  return {
    message = "Mock answer to: " .. request.question .. "\n\nThis is a canned reply from the mock adapter.",
    references = refs,
    session_id = "mock-session",
  }
end

---@param request DifferRequest
---@param cb DifferCallbacks
---@return DifferHandle
function Adapter:send(request, cb)
  table.insert(self.requests, request)
  local opts = self.opts
  local timers, cancelled = {}, false

  local function later(ms, fn)
    local t = vim.uv.new_timer()
    timers[#timers + 1] = t
    t:start(
      ms,
      0,
      vim.schedule_wrap(function()
        if not cancelled then
          fn()
        end
      end)
    )
  end

  local response = (opts.response or default_response)(request)
  local per = opts.words_per_tick or 3
  local delay = opts.delay_ms or 0

  if cb.on_status then
    later(0, function()
      cb.on_status("Thinking")
    end)
  end
  local tool_delay = opts.tool_delay_ms or 0
  local tools = response.tools or opts.tools or {}
  for i, tool in ipairs(tools) do
    later(tool_delay * (i - 1), function()
      if cb.on_status and tool.name == "Read" and tool.path then
        cb.on_status("Reading " .. vim.fs.basename(tool.path))
      end
      if cb.on_tool then
        cb.on_tool(vim.tbl_extend("force", { id = "mock" .. i }, tool))
      end
    end)
  end
  local start = tool_delay * #tools
  if opts.fail then
    later(start + delay, function()
      cb.on_error(opts.fail)
    end)
  else
    local tick = 1
    -- Chunks reproduce the message exactly (including whitespace) by slicing the original string.
    local pos = 1
    while pos <= #response.message do
      local stop = pos
      for _ = 1, per do
        local _, e = response.message:find("^%s*%S+", stop)
        if not e then
          stop = #response.message + 1
          break
        end
        stop = e + 1
      end
      local piece = response.message:sub(pos, stop - 1)
      pos = stop
      if piece == "" then
        break
      end
      later(start + delay * tick, function()
        if cb.on_chunk then
          cb.on_chunk(piece)
        end
      end)
      tick = tick + 1
    end
    later(start + delay * tick, function()
      cb.on_complete(response)
    end)
  end

  return {
    cancel = function()
      cancelled = true
      for _, t in ipairs(timers) do
        if not t:is_closing() then
          t:stop()
          t:close()
        end
      end
    end,
  }
end

return M
