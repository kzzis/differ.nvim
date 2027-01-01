--- Conversation state: entries shown in the chat pane and the running request.
local edits = require("differ.review.edits")
local tour = require("differ.review.tour")

local M = {}

---@class DifferEntry
---@field role "user"|"ai"
---@field text string
---@field label string? what the question was about (user entries)
---@field references DifferReference[]?
---@field done boolean? (ai entries)
---@field error string?
---@field cancelled boolean?
---@field cost number?
---@field tools DifferTool[]? what the AI read or searched while answering
---@field snips table<integer, { first: integer, text: string[], hit_from: integer, hit_to: integer, lang: string? }>? code shown under each reference
---@field sig string? signature of the changes when the answer arrived
---@field edits DifferEdit[]? changes the AI proposed (applied only when the user says so)
---@field wants_tour boolean|"auto"|nil the question asked for a guided tour ("auto": the AI may give one)
---@field tour DifferTourStep[]? its steps
---@field tour_at integer? the step shown now

---@class DifferConversation
---@field adapter DifferAdapter
---@field entries DifferEntry[]
---@field busy boolean
---@field root string? repository root (tool paths are shown relative to it)
---@field status string? progress text while busy
---@field handle DifferHandle?
---@field on_change fun()
---@field on_done fun(entry: DifferEntry)? called with a completed answer before the final redraw
local C = {}
C.__index = C

---@param adapter DifferAdapter
---@param on_change fun()?
---@return DifferConversation
function M.new(adapter, on_change)
  return setmetatable({ adapter = adapter, entries = {}, busy = false, on_change = on_change or function() end }, C)
end

---@param args { question: string, prompt: string, label: string?, meta: table?, tour: boolean|"auto"|nil }
---@return boolean started
function C:ask(args)
  if self.busy then
    return false
  end
  self.entries[#self.entries + 1] = { role = "user", text = args.question, label = args.label }
  ---@type DifferEntry
  local ai = { role = "ai", text = "", done = false, wants_tour = args.tour }
  self.entries[#self.entries + 1] = ai
  self.busy, self.status = true, "Thinking"

  local function finish()
    ai.done = true
    self.busy, self.status, self.handle = false, nil, nil
    self.on_change()
  end

  self.on_change()
  self.handle = self.adapter:send(
    { prompt = args.prompt, question = args.question, meta = args.meta, cwd = self.root },
    {
      on_status = function(text)
        if not ai.done then
          self.status = text
          self.on_change()
        end
      end,
      on_tool = function(tool)
        if not ai.done then
          ai.tools = ai.tools or {}
          ai.tools[#ai.tools + 1] = tool
          self.on_change()
        end
      end,
      on_chunk = function(text)
        if not ai.done then
          ai.text = ai.text .. text
          self.on_change()
        end
      end,
      on_complete = function(resp)
        if not ai.done then
          ai.text, ai.references, ai.cost = resp.message, resp.references or {}, resp.cost_usd
          local proposed = edits.normalize(resp.edits)
          ai.edits = #proposed > 0 and proposed or nil
          local steps = ai.wants_tour and tour.normalize(resp.tour) or {}
          if ai.wants_tour == "auto" and (#steps < 2 or ai.edits) then
            steps = {} -- a single place is a reference, and proposed edits come first
          end
          ai.tour = #steps > 0 and steps or nil
          if self.on_done then
            pcall(self.on_done, ai)
          end
          finish()
        end
      end,
      on_error = function(msg)
        if not ai.done then
          ai.error = msg
          finish()
        end
      end,
    }
  )
  return true
end

--- Cancel the running request, if any.
---@return boolean cancelled
function C:cancel()
  if not self.busy then
    return false
  end
  local last = self.entries[#self.entries]
  if self.handle then
    self.handle.cancel()
  end
  last.cancelled, last.done = true, true
  self.busy, self.status, self.handle = false, nil, nil
  self.on_change()
  return true
end

--- Forget everything and start a new conversation.
function C:reset()
  self:cancel()
  self.entries = {}
  self.adapter:reset()
  self.on_change()
end

return M
