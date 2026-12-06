local status = require("differ.git.status")

describe("git.status.parse", function()
  it("parses modified, added, untracked entries", function()
    local out = " M a.lua\0A  b.lua\0?? c.lua\0"
    local e = status.parse(out)
    assert.are.equal(3, #e)
    assert.are.same({ x = " ", y = "M", path = "a.lua", untracked = false }, e[1])
    assert.are.equal("A", e[2].x)
    assert.is_true(e[3].untracked)
  end)

  it("consumes the extra source field of a rename", function()
    local e = status.parse("R  new.lua\0old.lua\0 M z.lua\0")
    assert.are.equal(2, #e)
    assert.are.equal("new.lua", e[1].path)
    assert.are.equal("old.lua", e[1].orig_path)
    assert.are.equal("z.lua", e[2].path)
  end)

  it("keeps paths with spaces", function()
    local e = status.parse("?? dir/my file.txt\0")
    assert.are.equal("dir/my file.txt", e[1].path)
  end)

  it("handles empty output", function()
    assert.are.same({}, status.parse(""))
  end)
end)
