--- Helpers for Claude Code's `--output-format stream-json` output (pure, no I/O).
local M = {}

--- Split a byte stream into JSON events, one per line. Invalid lines are ignored.
---@param on_event fun(ev: table)
function M.new_splitter(on_event)
  local buf = ""
  local function emit(line)
    if line == "" then
      return
    end
    local ok, ev = pcall(vim.json.decode, line, { luanil = { object = true, array = true } })
    if ok and type(ev) == "table" then
      on_event(ev)
    end
  end
  return {
    feed = function(data)
      buf = buf .. data
      while true do
        local i = buf:find("\n", 1, true)
        if not i then
          break
        end
        emit(buf:sub(1, i - 1))
        buf = buf:sub(i + 1)
      end
    end,
    finish = function()
      emit(buf)
      buf = ""
    end,
  }
end

local ESCAPES = { n = "\n", t = "\t", r = "\r", b = "\b", f = "\f", ['"'] = '"', ["\\"] = "\\", ["/"] = "/" }

--- Number of bytes at the end of `s` that form an incomplete UTF-8 sequence.
local function incomplete_tail(s)
  for back = 1, math.min(3, #s) do
    local b = s:byte(#s - back + 1)
    if b >= 0xC0 then
      local need = b >= 0xF0 and 4 or (b >= 0xE0 and 3 or 2)
      return back < need and back or 0
    elseif b < 0x80 then
      return 0
    end
  end
  return 0
end

--- Incrementally extract the JSON string value of the top-level "message" key from the
--- partial JSON of a StructuredOutput tool call (`input_json_delta` fragments).
--- `feed(fragment)` returns the newly available, fully decoded text.
function M.new_message_stream()
  local raw = ""
  local cursor -- index in `raw` of the next undecoded byte (set once the value has started)
  local done = false
  local held = "" -- incomplete UTF-8 bytes kept back until the next call

  local function decode()
    local out = {}
    local i = cursor
    while i <= #raw do
      local c = raw:sub(i, i)
      if c == '"' then
        done = true
        break
      elseif c == "\\" then
        local n = raw:sub(i + 1, i + 1)
        if n == "" then
          break
        elseif n == "u" then
          local hex = raw:match("^%x%x%x%x", i + 2)
          if not hex then
            break
          end
          local code = tonumber(hex, 16)
          local used = 6
          if code >= 0xD800 and code <= 0xDBFF then
            local lo = raw:match("^\\u(%x%x%x%x)", i + 6)
            if not lo then
              if #raw < i + 11 then
                break -- the low surrogate has not arrived yet
              end
              code = 0xFFFD
            else
              code = 0x10000 + (code - 0xD800) * 0x400 + (tonumber(lo, 16) - 0xDC00)
              used = 12
            end
          end
          out[#out + 1] = vim.fn.nr2char(code)
          i = i + used
        else
          out[#out + 1] = ESCAPES[n] or n
          i = i + 2
        end
      else
        local j = raw:find('[\\"]', i) or (#raw + 1)
        out[#out + 1] = raw:sub(i, j - 1)
        i = j
      end
    end
    cursor = i
    return table.concat(out)
  end

  return {
    ---@param fragment string
    ---@return string
    feed = function(fragment)
      if done then
        return ""
      end
      raw = raw .. fragment
      if not cursor then
        local _, e = raw:find('"message"%s*:%s*"')
        if not e then
          return ""
        end
        cursor = e + 1
      end
      local text = held .. decode()
      local tail = done and 0 or incomplete_tail(text)
      held = tail > 0 and text:sub(-tail) or ""
      return tail > 0 and text:sub(1, #text - tail) or text
    end,
  }
end

return M
