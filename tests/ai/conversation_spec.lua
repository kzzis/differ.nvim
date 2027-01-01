local conversation = require("differ.review.conversation")
local mock = require("differ.ai.adapters.mock")

local function wait(cond)
  assert(vim.wait(5000, cond, 5), "timeout")
end

describe("conversation with the mock adapter", function()
  it("streams chunks into the AI entry and completes with references", function()
    local adapter = mock.new({ delay_ms = 1 })
    local changes = 0
    local conv = conversation.new(adapter, function()
      changes = changes + 1
    end)
    assert.is_true(
      conv:ask({ question = "why?", prompt = "P", label = "a.lua:1", meta = { path = "a.lua", line = 7 } })
    )
    assert.is_true(conv.busy)
    assert.are.equal(2, #conv.entries)
    wait(function()
      return not conv.busy
    end)
    local ai = conv.entries[2]
    assert.is_true(ai.done)
    assert.are.equal("Mock answer to: why?\n\nThis is a canned reply from the mock adapter.", ai.text)
    assert.are.same({ { file = "a.lua", line = 7, side = "new", description = "mock reference" } }, ai.references)
    assert.is_true(changes >= 3)
    assert.are.equal("P", adapter.requests[1].prompt)
  end)

  it("calls on_done with the completed answer before the final redraw", function()
    local conv = conversation.new(mock.new({ delay_ms = 1 }))
    local seen
    conv.on_done = function(entry)
      seen = { text = entry.text, refs = #entry.references, busy = conv.busy }
      entry.sig = "marker"
    end
    conv:ask({ question = "q", prompt = "p", meta = { path = "a.lua" } })
    wait(function()
      return not conv.busy
    end)
    assert.are.same({ text = conv.entries[2].text, refs = 1, busy = true }, seen)
    assert.are.equal("marker", conv.entries[2].sig)
  end)

  it("records the tools the AI used", function()
    local conv =
      conversation.new(mock.new({ tools = { { name = "Read", path = "/r/a.lua" }, { name = "Grep", pattern = "x" } } }))
    conv:ask({ question = "q", prompt = "p" })
    wait(function()
      return not conv.busy
    end)
    assert.are.same(
      { { id = "mock1", name = "Read", path = "/r/a.lua" }, { id = "mock2", name = "Grep", pattern = "x" } },
      conv.entries[2].tools
    )
  end)

  it("plays the tools of a scripted answer one after another, then the answer", function()
    local adapter = mock.new({
      tool_delay_ms = 10,
      response = function()
        return {
          message = "done",
          references = {},
          tools = { { name = "Read", path = "/r/a.lua" }, { name = "Grep", pattern = "x" } },
        }
      end,
    })
    local order = {}
    adapter:send({ question = "q", prompt = "p" }, {
      on_status = function(text)
        order[#order + 1] = text
      end,
      on_tool = function(t)
        order[#order + 1] = t.name
      end,
      on_chunk = function(text)
        order[#order + 1] = "chunk " .. text
      end,
      on_complete = function()
        order[#order + 1] = "complete"
      end,
      on_error = function() end,
    })
    wait(function()
      return order[#order] == "complete"
    end)
    assert.are.same({ "Thinking", "Reading a.lua", "Read", "Grep", "chunk done", "complete" }, order)
  end)

  it("survives an on_done hook that fails", function()
    local conv = conversation.new(mock.new())
    conv.on_done = function()
      error("boom")
    end
    conv:ask({ question = "q", prompt = "p" })
    wait(function()
      return not conv.busy
    end)
    assert.is_true(conv.entries[2].done)
  end)

  it("rejects a second question while busy", function()
    local conv = conversation.new(mock.new({ delay_ms = 20 }))
    assert.is_true(conv:ask({ question = "1", prompt = "p" }))
    assert.is_false(conv:ask({ question = "2", prompt = "p" }))
    wait(function()
      return not conv.busy
    end)
    assert.is_true(conv:ask({ question = "3", prompt = "p" })) -- follow-up after completion
    wait(function()
      return not conv.busy
    end)
    assert.are.equal(4, #conv.entries)
  end)

  it("records errors on the AI entry", function()
    local conv = conversation.new(mock.new({ fail = "Not logged in" }))
    conv:ask({ question = "q", prompt = "p" })
    wait(function()
      return not conv.busy
    end)
    assert.are.equal("Not logged in", conv.entries[2].error)
    assert.is_true(conv.entries[2].done)
  end)

  it("cancels: stops streaming and marks the entry", function()
    local conv = conversation.new(mock.new({ delay_ms = 30 }))
    conv:ask({ question = "q", prompt = "p" })
    assert.is_true(conv:cancel())
    assert.is_false(conv.busy)
    local text = conv.entries[2].text
    vim.wait(200)
    assert.are.equal(text, conv.entries[2].text) -- nothing arrives after cancel
    assert.is_true(conv.entries[2].cancelled)
    assert.is_false(conv:cancel())
  end)

  it("reset clears entries and tells the adapter", function()
    local adapter = mock.new()
    local conv = conversation.new(adapter)
    conv:ask({ question = "q", prompt = "p" })
    wait(function()
      return not conv.busy
    end)
    conv:reset()
    assert.are.equal(0, #conv.entries)
    assert.are.equal(1, adapter.resets)
  end)
end)
