local comments = require("differ.review.comments")
local explain = require("differ.review.explain")

local function line(type, text, old, new)
  return { type = type, text = text, old = old, new = new }
end

local function file(lines_by_hunk, path)
  local hunks = {}
  for _, lines in ipairs(lines_by_hunk) do
    hunks[#hunks + 1] = { lines = lines }
  end
  return { path = path or "a.lua", hunks = hunks }
end

local function base_file()
  return file({
    { line("ctx", "one", 1, 1), line("del", "two", 2, nil), line("add", "TWO", nil, 2), line("ctx", "three", 3, 3) },
    { line("add", "tail", nil, 20) },
  })
end

describe("review.comments", function()
  it("creates a comment with a snapshot of its lines", function()
    local f = base_file()
    local c = comments.create(f, f.hunks[1], 2, 3, "why rename?", 7)
    assert.are.same(
      { id = 7, path = "a.lua", first = 2, last = 3, text = "why rename?" },
      { id = c.id, path = c.path, first = c.first, last = c.last, text = c.text }
    )
    assert.are.same({ line("del", "two", 2, nil), line("add", "TWO", nil, 2) }, c.lines)
    assert.are.equal(explain.hunk_key("a.lua", f.hunks[1]), c.key)
    f.hunks[1].lines[2].text = "changed later"
    assert.are.equal("two", c.lines[1].text) -- a copy
  end)

  it("labels new lines, ranges and removed lines", function()
    local f = base_file()
    assert.are.equal("a.lua:2", comments.label(comments.create(f, f.hunks[1], 3, 3, "x", 1)))
    assert.are.equal("a.lua:1-2", comments.label(comments.create(f, f.hunks[1], 1, 3, "x", 1)))
    assert.are.equal("a.lua (removed line 2)", comments.label(comments.create(f, f.hunks[1], 2, 2, "x", 1)))
  end)

  it("locates a comment by its hunk, and follows its lines when the hunk changes around it", function()
    local f = base_file()
    local c = comments.create(f, f.hunks[1], 2, 3, "x", 1)
    assert.are.same({ 1, 2, 3 }, { comments.locate(f, c) })
    -- another line is added to the hunk: the commented lines are found again at a new index
    local g = file({
      {
        line("add", "new first", nil, 1),
        line("ctx", "one", 1, 2),
        line("del", "two", 2, nil),
        line("add", "TWO", nil, 3),
        line("ctx", "three", 3, 4),
      },
      { line("add", "tail", nil, 20) },
    })
    assert.are.same({ 1, 3, 4 }, { comments.locate(g, c) })
    -- the commented lines themselves change: gone
    local h = file({ { line("ctx", "one", 1, 1), line("del", "two", 2, nil), line("add", "CHANGED", nil, 2) } })
    assert.is_nil(comments.locate(h, c))
  end)

  it("picks the closest match when the same lines occur twice", function()
    local c = comments.create(
      file({ { line("add", "dup", nil, 50) } }),
      { lines = { line("add", "dup", nil, 50) } },
      1,
      1,
      "x",
      1
    )
    c.key = "stale"
    local f = file({ { line("add", "dup", nil, 3) }, { line("add", "dup", nil, 49) } })
    assert.are.same({ 2, 1, 1 }, { comments.locate(f, c) })
  end)

  it(
    "re-anchors after a reload: moves with its hunk, becomes outdated when the lines change, follows renames",
    function()
      local f = base_file()
      local c = comments.create(f, f.hunks[1], 2, 3, "x", 1)
      local list = { c }
      local g = file({
        {
          line("add", "new first", nil, 1),
          line("ctx", "one", 1, 2),
          line("del", "two", 2, nil),
          line("add", "TWO", nil, 3),
          line("ctx", "three", 3, 4),
        },
      })
      comments.reanchor(list, { g })
      assert.is_nil(c.outdated)
      assert.are.same({ 3, 4 }, { c.first, c.last })
      assert.are.equal(explain.hunk_key("a.lua", g.hunks[1]), c.key)
      assert.are.equal(3, c.lines[2].new) -- the snapshot's numbers follow

      local changed = file({ { line("add", "different", nil, 1) } })
      comments.reanchor(list, { changed })
      assert.is_true(c.outdated)
      comments.reanchor(list, {}) -- the file is no longer changed
      assert.is_true(c.outdated)
      assert.are.equal("two", c.lines[1].text) -- the snapshot is kept

      local renamed = file({
        {
          line("ctx", "one", 1, 1),
          line("del", "two", 2, nil),
          line("add", "TWO", nil, 2),
          line("ctx", "three", 3, 3),
        },
      }, "b.lua")
      renamed.old_path = "a.lua"
      comments.reanchor(list, { renamed })
      assert.is_nil(c.outdated)
      assert.are.equal("b.lua", c.path)
    end
  )

  it("finds the comment covering a line", function()
    local f = base_file()
    local c = comments.create(f, f.hunks[1], 2, 3, "x", 1)
    assert.are.equal(c, comments.find_at({ c }, f, 1, 2))
    assert.are.equal(c, comments.find_at({ c }, f, 1, 3))
    assert.is_nil(comments.find_at({ c }, f, 1, 1))
    assert.is_nil(comments.find_at({ c }, f, 2, 1))
    c.outdated = true
    assert.is_nil(comments.find_at({ c }, f, 1, 2))
  end)

  it("draws comments under their last line, highlights the lines, skips outdated ones and other files", function()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "title", "@@ 1", "r1", "r2", "r3", "r4", "@@ 2", "r5" })
    local f = base_file()
    local r = { hunks = { 2, 7 } }
    local c1 = comments.create(f, f.hunks[1], 2, 3, "multi\nline", 1)
    local c2 = comments.create(f, f.hunks[2], 1, 1, "tail", 2)
    local c3 = comments.create(f, f.hunks[2], 1, 1, "stale", 3)
    c3.outdated = true
    local other = comments.create(
      file({ { line("add", "z", nil, 1) } }, "other.lua"),
      { lines = { line("add", "z", nil, 1) } },
      1,
      1,
      "o",
      4
    )
    comments.apply(buf, r, f, { c1, c2, c3, other }, 30)
    local marks = vim.api.nvim_buf_get_extmarks(buf, comments.ns, 0, -1, { details = true })
    local virt, hl = {}, {}
    for _, m in ipairs(marks) do
      if m[4].virt_lines then
        virt[#virt + 1] = m[2]
      end
      if m[4].line_hl_group then
        hl[#hl + 1] = m[2]
      end
    end
    table.sort(virt)
    table.sort(hl)
    assert.are.same({ 4, 7 }, virt) -- 0-based: under "r3" (hunk 1 line 3) and "r5"
    assert.are.same({ 3, 4, 7 }, hl)
    comments.apply(buf, r, nil, { c1 }, 30)
    assert.are.equal(0, #vim.api.nvim_buf_get_extmarks(buf, comments.ns, 0, -1, {}))
  end)

  it("builds the virtual lines of a comment", function()
    local f = base_file()
    local v = comments.virt_lines(comments.create(f, f.hunks[1], 1, 3, "first\nsecond", 1), 30)
    assert.is_truthy(v[1][1][1]:find("3 lines", 1, true))
    assert.are.equal(4, #v) -- title, two body lines, closing
    assert.are.same({ "second", "DifferComment" }, v[3][2])
  end)

  it("formats Markdown with the quoted diff, a safe fence, and the outdated note", function()
    local f = file({ { line("add", "local s = [[```x```]]", nil, 4), line("ctx", "keep", 4, 5) } })
    local c = comments.create(f, f.hunks[1], 1, 2, "Please use a constant.", 1)
    local out = comments.format({ c })
    assert.is_truthy(out:find("## 1. a.lua:4-5", 1, true))
    assert.is_truthy(out:find("````diff\n+local s = [[```x```]]\n keep\n````", 1, true)) -- the fence is longer than any run inside
    assert.is_truthy(out:find("Please use a constant.", 1, true))
    assert.is_nil(out:find("changed after", 1, true))
    c.outdated = true
    assert.is_truthy(comments.format({ c }):find("the code changed after this comment was written", 1, true))
  end)

  it("builds a one-line-per-comment summary and the two prompts", function()
    local f = base_file()
    local c1 = comments.create(f, f.hunks[1], 3, 3, "rename it\nplease", 1)
    local c2 = comments.create(f, f.hunks[2], 1, 1, "drop this", 2)
    assert.are.equal(
      "Review comments (2)\n• a.lua:2 — rename it please\n• a.lua:20 — drop this",
      comments.summary({ c1, c2 })
    )
    local ctx = { root = "/repo", base = "HEAD" }
    local chat = comments.chat_prompt({ c1 }, ctx)
    assert.is_truthy(chat:find("You cannot modify files", 1, true))
    assert.is_truthy(chat:find("rename it", 1, true))
    assert.is_truthy(chat:find("/repo", 1, true))
    local edit = comments.edit_prompt({ c1 }, ctx)
    assert.is_truthy(edit:find("Please make the changes", 1, true))
    assert.is_nil(edit:find("You cannot modify files", 1, true))
  end)
end)
