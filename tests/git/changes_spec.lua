local h = require("tests.helpers")

local function by_path(changes)
  local m = {}
  for _, f in ipairs(changes.files) do
    m[f.path] = f
  end
  return m
end

describe("git.changes (temporary repo)", function()
  it("reports not-a-repo", function()
    local dir = vim.fn.resolve(vim.fn.tempname())
    vim.fn.mkdir(dir, "p")
    local c, err = h.changes({ cwd = dir })
    assert.is_nil(c)
    assert.is_truthy(err:match("not a git repository"))
  end)

  it("works before the first commit (empty tree base)", function()
    local dir = h.repo()
    h.write(dir, "a.lua", "one\n")
    h.git(dir, "add", "a.lua")
    h.write(dir, "b.lua", "two\n")
    local c = h.changes({ cwd = dir })
    local m = by_path(c)
    assert.are.equal("A", m["a.lua"].status)
    assert.is_true(m["a.lua"].staged)
    assert.is_true(m["b.lua"].untracked)
    assert.are.equal(1, m["b.lua"].added)
  end)

  it("covers add / modify / delete / rename / staged / unstaged / untracked", function()
    local dir = h.repo()
    h.write(dir, "mod.lua", "a\nb\nc\n")
    h.write(dir, "del.lua", "gone\n")
    h.write(dir, "old name.lua", "line1\nline2\nline3\nline4\nline5\n")
    h.git(dir, "add", ".")
    h.git(dir, "commit", "-q", "-m", "init")

    h.write(dir, "mod.lua", "a\nB\nc\nd\n") -- unstaged modification
    os.remove(dir .. "/del.lua") -- unstaged deletion
    h.git(dir, "mv", "old name.lua", "new name.lua") -- staged rename
    h.write(dir, "staged.lua", "s\n")
    h.git(dir, "add", "staged.lua") -- staged add
    h.write(dir, "sub/untracked.lua", "u1\nu2\n") -- untracked in a directory

    local c = h.changes({ cwd = dir })
    assert.are.equal("HEAD", c.base)
    local m = by_path(c)

    assert.are.equal("M", m["mod.lua"].status)
    assert.are.equal(2, m["mod.lua"].added)
    assert.are.equal(1, m["mod.lua"].deleted)
    assert.is_false(m["mod.lua"].staged)

    assert.are.equal("D", m["del.lua"].status)
    assert.are.equal("R", m["new name.lua"].status)
    assert.are.equal("old name.lua", m["new name.lua"].old_path)
    assert.is_true(m["new name.lua"].staged)

    assert.are.equal("A", m["staged.lua"].status)
    assert.is_true(m["staged.lua"].staged)

    assert.are.equal("A", m["sub/untracked.lua"].status)
    assert.is_true(m["sub/untracked.lua"].untracked)
    assert.are.equal(2, m["sub/untracked.lua"].added)
  end)

  it("honours include_untracked = false and a clean tree", function()
    local dir = h.repo()
    h.write(dir, "a", "x\n")
    h.git(dir, "add", ".")
    h.git(dir, "commit", "-q", "-m", "i")
    assert.are.equal(0, #h.changes({ cwd = dir }).files)
    h.write(dir, "u", "y\n")
    assert.are.equal(1, #h.changes({ cwd = dir }).files)
    assert.are.equal(0, #h.changes({ cwd = dir, include_untracked = false }).files)
  end)

  it("marks binary files", function()
    local dir = h.repo()
    h.write(dir, "a", "x\n")
    h.git(dir, "add", ".")
    h.git(dir, "commit", "-q", "-m", "i")
    h.write(dir, "bin.dat", "a\0b\0c")
    local m = by_path(h.changes({ cwd = dir }))
    assert.is_true(m["bin.dat"].binary)
  end)
end)
