local explain = require("differ.review.explain")

local function hunk(lines)
  return { lines = lines }
end

describe("review.explain", function()
  it("keys a hunk by its content, not by its position", function()
    local a = hunk({ { type = "add", text = "x", new = 3 }, { type = "ctx", text = "y", new = 4, old = 3 } })
    local moved = hunk({ { type = "add", text = "x", new = 30 }, { type = "ctx", text = "y", new = 31, old = 20 } })
    local changed = hunk({ { type = "add", text = "X", new = 3 }, { type = "ctx", text = "y", new = 4, old = 3 } })
    assert.are.equal(explain.hunk_key("a.lua", a), explain.hunk_key("a.lua", moved))
    assert.are_not.equal(explain.hunk_key("a.lua", a), explain.hunk_key("a.lua", changed))
    assert.are_not.equal(explain.hunk_key("a.lua", a), explain.hunk_key("b.lua", a))
    assert.are_not.equal(
      explain.hunk_key("a.lua", hunk({ { type = "add", text = "x" } })),
      explain.hunk_key("a.lua", hunk({ { type = "del", text = "x" } }))
    )
  end)

  it("prunes the notes of hunks that no longer exist", function()
    local h1 = hunk({ { type = "add", text = "one" } })
    local h2 = hunk({ { type = "del", text = "two" } })
    local k1, k2 = explain.hunk_key("a.lua", h1), explain.hunk_key("a.lua", h2)
    local notes = { [k1] = { state = "done" }, [k2] = { state = "done" } }
    local removed = explain.prune(notes, { { path = "a.lua", hunks = { h1 } } })
    assert.are.same({ k2 }, removed)
    assert.is_truthy(notes[k1])
    assert.is_nil(notes[k2])
    explain.prune(notes, {})
    assert.are.same({}, notes)
  end)

  it("wraps text to the width, at spaces when possible", function()
    assert.are.same({ "aaa bbb", "ccc" }, explain.wrap("aaa bbb ccc", 8))
    assert.are.same({ "abcdefgh", "ij" }, explain.wrap("abcdefghij", 8))
    assert.are.same({ "one", "", "two" }, explain.wrap("one\n\ntwo", 20))
    for _, l in
      ipairs(explain.wrap("日本語の説明文がここに入ります。とても長い文章です。", 10))
    do
      assert.is_true(vim.fn.strdisplaywidth(l) <= 10)
    end
  end)

  it("says so when the answer is empty", function()
    local v = explain.virt_lines({ state = "done", text = "  \n" }, 40)
    assert.is_truthy(v[2][2][1]:find("empty answer", 1, true))
  end)

  it("builds virtual lines for pending, done and failed notes", function()
    local pending = explain.virt_lines({ state = "pending" }, 30)
    assert.are.equal(2, #pending) -- title + closing line
    assert.is_truthy(pending[1][1][1]:find("thinking", 1, true))
    local done = explain.virt_lines({ state = "done", text = "why\nbecause" }, 30)
    assert.are.equal(4, #done)
    assert.are.same({ "  │ ", "DifferMeta" }, done[2][1])
    assert.are.same({ "why", "DifferExplain" }, done[2][2])
    local failed = explain.virt_lines({ state = "error", text = "boom" }, 30)
    assert.are.equal("DifferError", failed[2][2][2])
    assert.is_truthy(failed[2][2][1]:find("boom", 1, true))
  end)

  it("draws a note under the header row of its hunk only, and respects visibility", function()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "file", "@@ 1", "l1", "l2", "@@ 2", "l3" })
    local h1 = hunk({ { type = "add", text = "a" } })
    local h2 = hunk({ { type = "add", text = "b" } })
    local file = { path = "f", hunks = { h1, h2 } }
    local r = { hunks = { 2, 5 }, lines = { "file", "@@ 1", "l1", "l2", "@@ 2", "l3" } }
    local state = { visible = true, notes = { [explain.hunk_key("f", h1)] = { state = "done", text = "why" } } }
    explain.apply(buf, r, file, state, 40)
    local marks = vim.api.nvim_buf_get_extmarks(buf, explain.ns, 0, -1, { details = true })
    assert.are.equal(1, #marks)
    assert.are.equal(1, marks[1][2]) -- 0-based row of "@@ 1", the header of hunk 1
    assert.is_truthy(marks[1][4].virt_lines)
    state.visible = false
    explain.apply(buf, r, file, state, 40)
    assert.are.equal(0, #vim.api.nvim_buf_get_extmarks(buf, explain.ns, 0, -1, {}))
    state.visible = true
    explain.apply(buf, r, nil, state, 40) -- no file: nothing
    assert.are.equal(0, #vim.api.nvim_buf_get_extmarks(buf, explain.ns, 0, -1, {}))
  end)

  it("keys a note about some lines separately from the hunk's note", function()
    assert.are.equal("abc@2-4", explain.range_key("abc", 2, 4))
  end)

  it("prunes selection notes together with their hunk", function()
    local h1 = hunk({ { type = "add", text = "one" } })
    local base = explain.hunk_key("a.lua", h1)
    local notes = {
      [base] = { state = "done" },
      [explain.range_key(base, 1, 1)] = { state = "done", hunk = base, first = 1, last = 1 },
    }
    assert.are.same({}, explain.prune(notes, { { path = "a.lua", hunks = { h1 } } }))
    local removed = explain.prune(notes, {})
    assert.are.equal(2, #removed)
    assert.are.same({}, notes)
  end)

  it("draws a selection note under its last line, titled for the lines", function()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "file", "@@ 1", "l1", "l2", "l3" })
    local h1 = hunk({ { type = "add", text = "a" }, { type = "add", text = "b" }, { type = "add", text = "c" } })
    local file = { path = "f", hunks = { h1 } }
    local r = { hunks = { 2 }, lines = { "file", "@@ 1", "l1", "l2", "l3" } }
    local base = explain.hunk_key("f", h1)
    local state = {
      visible = true,
      notes = { [explain.range_key(base, 1, 2)] = { state = "done", text = "why", hunk = base, first = 1, last = 2 } },
    }
    explain.apply(buf, r, file, state, 40)
    local marks = vim.api.nvim_buf_get_extmarks(buf, explain.ns, 0, -1, { details = true })
    assert.are.equal(1, #marks)
    assert.are.equal(3, marks[1][2]) -- 0-based row of "l2", the second line of the hunk
    assert.is_truthy(marks[1][4].virt_lines[1][1][1]:find("Why these lines", 1, true))
  end)
end)
