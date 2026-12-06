local diff = require("differ.git.diff")

describe("git.diff.parse", function()
  it("parses a modification with line numbers", function()
    local text = table.concat({
      "diff --git a/svc.py b/svc.py",
      "index 111..222 100644",
      "--- a/svc.py",
      "+++ b/svc.py",
      "@@ -1,3 +1,4 @@ def get(u):",
      " def get(u):",
      "-    return u",
      "+    validate(u)",
      "+    return u",
      " ",
      "",
    }, "\n")
    local files = diff.parse(text)
    assert.are.equal(1, #files)
    local f = files[1]
    assert.are.equal("svc.py", f.path)
    assert.are.equal("M", f.status)
    assert.are.equal(2, f.added)
    assert.are.equal(1, f.deleted)
    local h = f.hunks[1]
    assert.are.equal("def get(u):", h.header)
    assert.are.equal(1, h.old_start)
    assert.are.equal(4, h.new_count)
    assert.are.same({ type = "ctx", text = "def get(u):", old = 1, new = 1 }, h.lines[1])
    assert.are.same({ type = "del", text = "    return u", old = 2 }, h.lines[2])
    assert.are.same({ type = "add", text = "    validate(u)", new = 2 }, h.lines[3])
    assert.are.same({ type = "add", text = "    return u", new = 3 }, h.lines[4])
    assert.are.same({ type = "ctx", text = "", old = 3, new = 4 }, h.lines[5])
  end)

  it("handles multiple hunks and a count-less hunk header", function()
    local text = table.concat({
      "diff --git a/x b/x",
      "--- a/x",
      "+++ b/x",
      "@@ -1 +1 @@",
      "-a",
      "+b",
      "@@ -10,2 +10,2 @@ ctx",
      " keep",
      "-old",
      "+new",
      "",
    }, "\n")
    local f = diff.parse(text)[1]
    assert.are.equal(2, #f.hunks)
    assert.are.equal(1, f.hunks[1].old_count)
    assert.are.equal(10, f.hunks[2].new_start)
    assert.are.equal(11, f.hunks[2].lines[2].old)
  end)

  it("does not mistake a deleted '-- ' line for a file header", function()
    local text = table.concat({
      "diff --git a/s.sql b/s.sql",
      "--- a/s.sql",
      "+++ b/s.sql",
      "@@ -1,2 +1,1 @@",
      "--- comment",
      " select 1;",
      "",
    }, "\n")
    local f = diff.parse(text)[1]
    assert.are.equal("s.sql", f.path)
    assert.are.equal(1, f.deleted)
    assert.are.equal("-- comment", f.hunks[1].lines[1].text)
  end)

  it("detects added, deleted and renamed files", function()
    local text = table.concat({
      "diff --git a/new.lua b/new.lua",
      "new file mode 100644",
      "--- /dev/null",
      "+++ b/new.lua",
      "@@ -0,0 +1,2 @@",
      "+a",
      "+b",
      "diff --git a/gone.lua b/gone.lua",
      "deleted file mode 100644",
      "--- a/gone.lua",
      "+++ /dev/null",
      "@@ -1 +0,0 @@",
      "-x",
      "diff --git a/old.lua b/renamed.lua",
      "similarity index 100%",
      "rename from old.lua",
      "rename to renamed.lua",
      "",
    }, "\n")
    local files = diff.parse(text)
    assert.are.equal(3, #files)
    assert.are.equal("A", files[1].status)
    assert.are.equal("new.lua", files[1].path)
    assert.are.equal(2, files[1].added)
    assert.are.equal("D", files[2].status)
    assert.are.equal("gone.lua", files[2].path)
    assert.are.equal("R", files[3].status)
    assert.are.equal("old.lua", files[3].old_path)
    assert.are.equal("renamed.lua", files[3].path)
    assert.are.equal(0, #files[3].hunks)
  end)

  it("flags binary files and no-newline markers", function()
    local text = table.concat({
      "diff --git a/img.png b/img.png",
      "Binary files a/img.png and b/img.png differ",
      "diff --git a/t b/t",
      "--- a/t",
      "+++ b/t",
      "@@ -1 +1 @@",
      "-a",
      "\\ No newline at end of file",
      "+b",
      "",
    }, "\n")
    local files = diff.parse(text)
    assert.is_true(files[1].binary)
    assert.is_true(files[2].hunks[1].lines[1].no_eol)
  end)

  it("handles paths with spaces and quoting", function()
    local text = table.concat({
      "diff --git a/my file.txt b/my file.txt",
      "new file mode 100644",
      "",
    }, "\n")
    assert.are.equal("my file.txt", diff.parse(text)[1].path)
    local q = diff.parse('diff --git "a/t\\tab" "b/t\\tab"\n--- "a/t\\tab"\n+++ "b/t\\tab"\n')
    assert.are.equal("t\tab", q[1].path)
  end)

  it("returns an empty list for empty input", function()
    assert.are.same({}, diff.parse(""))
  end)
end)
