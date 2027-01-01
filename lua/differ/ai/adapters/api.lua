--- HTTP API adapter: the Anthropic Messages API, or any OpenAI-compatible chat completions API
--- (OpenAI, OpenRouter, Ollama, LM Studio, vLLM, ...). Requests go through `curl`.
---
--- The model cannot see the repository, so differ runs the conversation loop itself: the model asks
--- for files through read-only tools (differ.ai.tools), differ answers them, and the final answer
--- comes back in the same JSON shape as with the CLI providers. The conversation is kept here, in
--- memory, and sent again with every request.
local instructions = require("differ.ai.instructions")
local tools = require("differ.ai.tools")

local M = {}

M.name = "API"

M.ANTHROPIC_URL = "https://api.anthropic.com/v1/messages"
M.OPENAI_URL = "https://api.openai.com/v1/chat/completions"
M.ANTHROPIC_MODEL = "claude-opus-5-6"
M.ANTHROPIC_VERSION = "2026-10-21"
M.FALLBACK_BETA = "server-side-fallback-2026-07-01"

M.INSTRUCTIONS = instructions.text(
  "You can look at the repository only through the tools read_file, search and list_files; you cannot run commands or modify anything."
    .. " Use them whenever the diff alone does not answer the question."
)

---@class DifferApiOptions
---@field format "anthropic"|"openai"
---@field url string?
---@field model string?
---@field api_key_env string?
---@field auth_cmd string[]? prints a bearer token (e.g. { "ant", "auth", "print-credentials", "--access-token" })
---@field max_tokens integer?
---@field effort string? Anthropic `output_config.effort`
---@field fallbacks string|false|nil Anthropic server-side refusal fallbacks ("default"; false = off)
---@field structured boolean? ask for the answer in the JSON schema (structured outputs)
---@field max_steps integer? tool rounds before the model must answer
---@field headers table<string, string>?
---@field curl string?
---@field timeout_ms integer?
---@field history boolean? offer the git history tools (ai.history)
---@field exclude string[]? files the tools never show (ai.exclude)

--- Neutral tool definitions in the API's format.
---@param format string
---@param with_history boolean?
function M.tool_defs(format, with_history)
  local out = {}
  for _, t in ipairs(tools.defs(with_history)) do
    if format == "openai" then
      out[#out + 1] =
        { type = "function", ["function"] = { name = t.name, description = t.description, parameters = t.schema } }
    else
      out[#out + 1] = { name = t.name, description = t.description, input_schema = t.schema }
    end
  end
  return out
end

--- Request body. `final = true` takes the tools away: the model must answer now.
---@param o DifferApiOptions
---@param messages table[]
---@param final boolean?
---@return table
function M.body(o, messages, final)
  local schema = instructions.schema(true)
  local system = o.history and (M.INSTRUCTIONS .. " " .. instructions.HISTORY) or M.INSTRUCTIONS
  if o.format == "openai" then
    local msgs = { { role = "system", content = system } }
    vim.list_extend(msgs, messages)
    local b = { model = o.model, messages = msgs, tools = M.tool_defs("openai", o.history) }
    if final then
      b.tool_choice = "none"
    end
    if o.structured ~= false then
      b.response_format =
        { type = "json_schema", json_schema = { name = "differ_answer", schema = schema, strict = true } }
    end
    if o.max_tokens then
      b.max_tokens = o.max_tokens
    end
    return b
  end
  local b = {
    model = o.model or M.ANTHROPIC_MODEL,
    max_tokens = o.max_tokens or 16000,
    system = system,
    messages = messages,
    tools = M.tool_defs("anthropic", o.history),
    cache_control = { type = "ephemeral" }, -- the conversation grows by appending: cache its prefix
  }
  if final then
    b.tool_choice = { type = "none" }
  end
  local oc = {}
  if o.effort then
    oc.effort = o.effort
  end
  if o.structured ~= false then
    oc.format = { type = "json_schema", schema = schema }
  end
  if next(oc) then
    b.output_config = oc
  end
  if M.uses_fallbacks(o) then
    b.fallbacks = o.fallbacks
  end
  return b
end

--- Server-side fallbacks are only sent to Anthropic's own endpoint (proxies may reject them).
---@param o DifferApiOptions
function M.uses_fallbacks(o)
  return o.format ~= "openai" and o.fallbacks and (o.url == nil or o.url == M.ANTHROPIC_URL) or false
end

--- The credential to send, from the environment or a command. Never stored in the config.
---@param o DifferApiOptions
---@return { header: string, value: string }?
---@return string? error
function M.credential(o)
  local env = o.api_key_env or (o.format == "openai" and "OPENAI_API_KEY" or "ANTHROPIC_API_KEY")
  local key = vim.env[env]
  if key and key ~= "" then
    if o.format == "openai" then
      return { header = "Authorization", value = "Bearer " .. key }
    end
    return { header = "x-api-key", value = key }
  end
  if o.format ~= "openai" and vim.env.ANTHROPIC_AUTH_TOKEN and vim.env.ANTHROPIC_AUTH_TOKEN ~= "" then
    return { header = "Authorization", value = "Bearer " .. vim.env.ANTHROPIC_AUTH_TOKEN }
  end
  local cmd = o.auth_cmd
  if not cmd and o.format ~= "openai" and vim.fn.executable("ant") == 1 then
    cmd = { "ant", "auth", "print-credentials", "--access-token" } -- a profile from `ant auth login`
  end
  if cmd then
    local ok, res = pcall(function()
      return vim.system(cmd, { text = true }):wait(15000)
    end)
    local token = ok and res.code == 0 and vim.trim(res.stdout or "") or ""
    if token ~= "" then
      return { header = "Authorization", value = "Bearer " .. token }
    end
    if o.auth_cmd then
      return nil,
        "ai.api.auth_cmd failed" .. (ok and res.stderr and res.stderr ~= "" and (": " .. vim.trim(res.stderr)) or "")
    end
  end
  if o.format == "openai" then
    return nil -- a local server (Ollama, LM Studio) needs no key
  end
  return nil, "No Anthropic credentials: run `ant auth login`, or set " .. env
end

--- Header lines for curl's config file (kept out of argv, where other users could see them).
---@param o DifferApiOptions
---@param cred { header: string, value: string }?
---@return string[]
function M.headers(o, cred)
  local h = { "content-type: application/json" }
  if o.format ~= "openai" then
    h[#h + 1] = "anthropic-version: " .. M.ANTHROPIC_VERSION
    if M.uses_fallbacks(o) then
      h[#h + 1] = "anthropic-beta: " .. M.FALLBACK_BETA
    end
  end
  if cred then
    h[#h + 1] = cred.header .. ": " .. cred.value
  end
  for k, v in pairs(o.headers or {}) do
    h[#h + 1] = k .. ": " .. v
  end
  return h
end

--- curl config file syntax: header = "…" with backslashes and quotes escaped.
local function curl_config(headers)
  local out = {}
  for _, h in ipairs(headers) do
    out[#out + 1] = 'header = "' .. h:gsub("\\", "\\\\"):gsub('"', '\\"') .. '"'
  end
  return out
end

--- Error text from an API error body.
---@param status integer
---@param body string
function M.error_text(status, body)
  local ok, d = pcall(vim.json.decode, body or "", { luanil = { object = true, array = true } })
  local msg = ok and type(d) == "table" and type(d.error) == "table" and d.error.message
    or (ok and type(d) == "table" and type(d.error) == "string" and d.error)
    or vim.trim((body or ""):sub(1, 300))
  return ("API error %d%s"):format(status, msg ~= "" and (": " .. msg) or "")
end

---@class DifferApiAdapter : DifferAdapter
local Adapter = {}
Adapter.__index = Adapter

---@param opts DifferApiOptions?
function M.new(opts)
  opts = vim.tbl_extend("force", { format = "anthropic", effort = "medium", fallbacks = "default" }, opts or {})
  if opts.format ~= "anthropic" and opts.format ~= "openai" then
    error("differ: ai.api.format must be 'anthropic' or 'openai'")
  end
  if opts.format == "openai" and not opts.model then
    error("differ: set ai.api.model for the openai format")
  end
  return setmetatable({ name = M.name, opts = opts, messages = {} }, Adapter)
end

function Adapter:reset()
  self.messages = {}
end

---@param request DifferRequest
---@param cb DifferCallbacks
---@return DifferHandle
function Adapter:send(request, cb)
  local o = self.opts
  local finished, proc, cfg_file = false, nil, nil
  local keep = #self.messages -- on failure the conversation goes back to this point
  local curl = o.curl or "curl"
  local ctx = { root = request.cwd or vim.uv.cwd(), exclude = o.exclude or {}, history = o.history }

  local function cleanup()
    if cfg_file then
      os.remove(cfg_file)
      cfg_file = nil
    end
  end
  local function rollback()
    finished = true
    cleanup()
    for i = #self.messages, keep + 1, -1 do
      self.messages[i] = nil
    end
  end
  local function fail(msg)
    if not finished then
      rollback()
      cb.on_error(msg)
    end
  end
  local function complete(text)
    if not finished then
      finished = true
      cleanup()
      cb.on_complete(instructions.parse(text))
    end
  end

  if vim.fn.executable(curl) ~= 1 then
    vim.schedule(function()
      fail("`" .. curl .. "` was not found (ai.api.curl)")
    end)
    return {
      cancel = function()
        finished = true
      end,
    }
  end
  local cred, cerr = M.credential(o)
  if cerr then
    vim.schedule(function()
      fail(cerr)
    end)
    return {
      cancel = function()
        finished = true
      end,
    }
  end
  cfg_file = vim.fn.tempname()
  vim.fn.writefile(curl_config(M.headers(o, cred)), cfg_file)
  vim.uv.fs_chmod(cfg_file, tonumber("600", 8))

  self.messages[#self.messages + 1] = { role = "user", content = request.prompt }

  local step, max_steps, retried = 0, o.max_steps or 25, false
  local request_once

  --- Run the tool calls of one turn, then send their results back in one message.
  ---@param calls { id: string, name: string, input: table }[]
  local function run_tools(calls)
    local results, left = {}, #calls
    for i, c in ipairs(calls) do
      local t = tools.describe(c.name, c.input)
      t.id = c.id
      if cb.on_tool then
        cb.on_tool(t)
      end
      if cb.on_status then
        cb.on_status(
          t.name == "Read" and t.path and ("Reading " .. vim.fs.basename(t.path))
            or t.name == "Grep" and ("Searching" .. (t.pattern and (": " .. t.pattern) or ""))
            or t.name == "Glob" and "Listing files"
            or "Reading the git history"
        )
      end
      tools.run(c.name, c.input, ctx, function(text, is_error)
        if finished then
          return
        end
        results[i] = { id = c.id, text = text, is_error = is_error }
        left = left - 1
        if left == 0 then
          if o.format == "openai" then
            for _, r in ipairs(results) do
              self.messages[#self.messages + 1] = { role = "tool", tool_call_id = r.id, content = r.text }
            end
          else
            local blocks = {}
            for _, r in ipairs(results) do
              blocks[#blocks + 1] =
                { type = "tool_result", tool_use_id = r.id, content = r.text, is_error = r.is_error or nil }
            end
            self.messages[#self.messages + 1] = { role = "user", content = blocks }
          end
          request_once()
        end
      end)
    end
  end

  ---@param data table decoded response
  local function on_anthropic(data)
    local reason = data.stop_reason
    if reason == "schema_enforcement_failed" and not retried then
      retried = true -- discarded; sending again can succeed
      return request_once()
    end
    if reason == "refusal" then
      return fail("The model declined this request (refusal)")
    elseif reason == "max_tokens" then
      return fail("The answer was cut off (raise ai.api.max_tokens)")
    elseif reason == "schema_enforcement_failed" then
      return fail("The model could not produce an answer in the expected shape")
    end
    local content = data.content or {}
    -- the whole content goes back unchanged (thinking blocks included): the history stays append-only
    self.messages[#self.messages + 1] = { role = "assistant", content = content }
    if reason == "tool_use" then
      local calls = {}
      for _, b in ipairs(content) do
        if b.type == "tool_use" then
          calls[#calls + 1] = { id = b.id, name = b.name, input = b.input }
        end
      end
      if #calls > 0 then
        return run_tools(calls)
      end
    end
    local text
    for _, b in ipairs(content) do
      if b.type == "text" then
        text = b.text -- the last text block holds the answer
      end
    end
    complete(text or "")
  end

  ---@param data table decoded response
  local function on_openai(data)
    local choice = type(data.choices) == "table" and data.choices[1]
    local msg = choice and choice.message
    if type(msg) ~= "table" then
      return fail("Unexpected API response")
    end
    if choice.finish_reason == "length" then
      return fail("The answer was cut off (raise ai.api.max_tokens)")
    end
    local calls = {}
    for _, tc in ipairs(msg.tool_calls or {}) do
      local fn = tc["function"] or {}
      local ok, input = pcall(vim.json.decode, fn.arguments or "{}", { luanil = { object = true, array = true } })
      calls[#calls + 1] = { id = tc.id, name = fn.name, input = ok and input or {} }
    end
    self.messages[#self.messages + 1] =
      { role = "assistant", content = msg.content or vim.NIL, tool_calls = msg.tool_calls }
    if #calls > 0 then
      return run_tools(calls)
    end
    if msg.refusal and msg.refusal ~= vim.NIL then
      return fail("The model declined this request: " .. tostring(msg.refusal))
    end
    complete(type(msg.content) == "string" and msg.content or "")
  end

  request_once = function()
    if finished then
      return
    end
    step = step + 1
    local body = vim.json.encode(M.body(o, self.messages, step > max_steps))
    local out = {}
    local ok, err = pcall(function()
      proc = vim.system({
        curl,
        "-sS",
        "--max-time",
        tostring(math.floor((o.timeout_ms or 300000) / 1000)),
        "-K",
        cfg_file,
        "-X",
        "POST",
        "--data-binary",
        "@-",
        "-w",
        "\n%{http_code}",
        o.url or (o.format == "openai" and M.OPENAI_URL or M.ANTHROPIC_URL),
      }, {
        text = true,
        stdin = body,
        stdout = function(_, data)
          if data then
            out[#out + 1] = data
          end
        end,
      }, function(res)
        vim.schedule(function()
          if finished then
            return
          end
          if res.code ~= 0 then
            return fail(
              ("curl failed (%d)%s"):format(
                res.code,
                res.stderr and res.stderr ~= "" and (": " .. vim.trim(res.stderr)) or ""
              )
            )
          end
          local raw = table.concat(out)
          local text, status = raw:match("^(.*)\n(%d+)$")
          status = tonumber(status) or 0
          if status < 200 or status >= 300 then
            return fail(M.error_text(status, text))
          end
          local dok, data = pcall(vim.json.decode, text, { luanil = { object = true, array = true } })
          if not dok or type(data) ~= "table" then
            return fail("Unexpected API response")
          end
          if o.format == "openai" then
            on_openai(data)
          else
            on_anthropic(data)
          end
        end)
      end)
    end)
    if not ok then
      fail("could not start curl: " .. tostring(err))
    end
  end

  vim.schedule(request_once)

  return {
    cancel = function()
      if finished then
        return
      end
      rollback() -- no callback, as with the other adapters; the question is dropped from the history
      if proc then
        pcall(proc.kill, proc, 15)
      end
    end,
  }
end

return M
