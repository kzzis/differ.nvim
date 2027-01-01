local prompt = require("differ.ai.prompt")
local gdiff = require("differ.git.diff")

local HUNK = gdiff.parse(table.concat({
  "diff --git a/a.lua b/a.lua",
  "--- a/a.lua",
  "+++ b/a.lua",
  "@@ -1,2 +1,2 @@",
  " keep",
  "-old",
  "+new",
  "",
}, "\n"))[1].hunks[1]

describe("ai.prompt", function()
  it("formats hunks with explicit old/new line markers", function()
    assert.are.equal("@@ -1,2 +1,2 @@\nL1   keep\nO2 - old\nL2 + new", prompt.format_hunk(HUNK))
  end)

  it("excludes sensitive files by path or name", function()
    local pats = { ".env", ".env.*", "*.pem", "secrets/**" }
    assert.is_true(prompt.is_excluded(".env", pats))
    assert.is_true(prompt.is_excluded("app/.env.local", pats))
    assert.is_true(prompt.is_excluded("certs/server.pem", pats))
    assert.is_true(prompt.is_excluded("secrets/db/pass.txt", pats))
    assert.is_false(prompt.is_excluded("src/environment.lua", pats))
  end)

  it("wraps the diff as untrusted data and appends the question", function()
    local p, truncated = prompt.build({
      question = "why?",
      scope = "hunk of a.lua",
      root = "/repo",
      base = "HEAD",
      sections = { { path = "a.lua", status = "M", text = prompt.format_hunk(HUNK) } },
    })
    assert.is_false(truncated)
    assert.is_truthy(p:find("<untrusted-diff>\n## a.lua (M)\n@@", 1, true))
    assert.is_truthy(p:find("</untrusted-diff>", 1, true))
    assert.is_truthy(p:match("Question: why%?$"))
    assert.is_truthy(p:find("Repository root: /repo", 1, true))
  end)

  it("truncates to the character budget", function()
    local big = string.rep("x", 5000)
    local p, truncated = prompt.build({
      question = "q",
      scope = "all",
      root = "/r",
      base = "HEAD",
      max_chars = 1000,
      sections = { { path = "a", status = "M", text = big }, { path = "b", status = "M", text = big } },
    })
    assert.is_true(truncated)
    assert.is_truthy(p:find("[truncated:", 1, true))
    assert.is_true(#p < 2000)
  end)

  it("builds follow-ups without context", function()
    assert.are.equal("Follow-up question: and then?", prompt.followup("and then?"))
  end)
end)

describe("ai.prompt.build with an earlier exchange", function()
  local base = {
    question = "and then?",
    scope = "one hunk",
    root = "/r",
    base = "HEAD",
    sections = { { path = "a.lua", status = "M", text = "@@" } },
  }

  it("puts the earlier note before the question", function()
    local input = vim.tbl_extend("force", base, { earlier = { question = "why?", answer = "because" } })
    local out = prompt.build(input)
    local e = out:find("Earlier exchange about this code", 1, true)
    local q = out:find("Question: and then?", 1, true)
    assert.is_truthy(e)
    assert.is_truthy(q)
    assert.is_true(e < q)
    assert.is_truthy(out:find("Q: why?\nA: because", 1, true))
  end)

  it("is unchanged without one", function()
    local out = prompt.build(base)
    assert.is_nil(out:find("Earlier exchange", 1, true))
    assert.is_truthy(out:find("</untrusted-diff>\n\nQuestion: and then?", 1, true))
  end)
end)
