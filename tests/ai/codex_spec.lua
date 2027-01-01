local codex = require("differ.ai.adapters.codex")
local instructions = require("differ.ai.instructions")

local FAKE = vim.fn.fnamemodify("tests/fixtures/fake-codex.sh", ":p")

local function has(list, ...)
  local want = { ... }
  for i = 1, #list - #want + 1 do
    local ok = true
    for j, w in ipairs(want) do
      ok = ok and list[i + j - 1] == w
    end
    if ok then
      return true
    end
  end
  return false
end

local function index(list, value)
  for i, v in ipairs(list) do
    if v == value then
      return i
    end
  end
end

local function run(adapter, prompt)
  local r = { status = {}, tools = {} }
  adapter:send({ prompt = prompt or "Review question", question = "q" }, {
    on_status = function(t)
      r.status[#r.status + 1] = t
    end,
    on_tool = function(t)
      r.tools[#r.tools + 1] = t
    end,
    on_complete = function(resp)
      r.done = resp
    end,
    on_error = function(m)
      r.err = m
    end,
  })
  assert(
    vim.wait(10000, function()
      return r.done or r.err
    end, 10),
    "adapter timed out"
  )
  return r
end

--- Calls recorded by the fake CLI, one list of arguments per call.
local function calls(file)
  local out, cur = {}, {}
  for _, l in ipairs(vim.fn.readfile(file)) do
    if l == "---" then
      out[#out + 1], cur = cur, {}
    else
      cur[#cur + 1] = l
    end
  end
  return out
end

describe("codex adapter: argument builder", function()
  it("runs read-only without approvals, on the first call and when resuming", function()
    for _, thread in ipairs({ false, "t1" }) do
      local a = codex.build_args({ cmd = "codex", schema_file = "/s.json", thread_id = thread or nil })
      assert.are.equal("exec", a[2])
      assert.is_true(has(a, "--sandbox", "read-only"))
      assert.is_true(has(a, "-c", 'approval_policy="never"'))
      assert.is_true(has(a, "--output-schema", "/s.json"))
      assert.is_true(has(a, "--json"))
      assert.are.equal("-", a[#a]) -- the prompt comes on stdin
      if thread then
        assert.is_true(has(a, "resume", "t1", "-"))
        assert.is_true(index(a, "--sandbox") < index(a, "resume")) -- options of exec, before the subcommand
      else
        assert.is_nil(index(a, "resume"))
      end
    end
  end)

  it("adds model and extra args before the subcommand", function()
    local a = codex.build_args({
      cmd = "codex",
      schema_file = "/s.json",
      thread_id = "t",
      model = "o3",
      extra_args = { "-c", "x=1" },
    })
    assert.is_true(has(a, "--model", "o3"))
    assert.is_true(index(a, "x=1") < index(a, "resume"))
  end)

  it("the interactive UI: read-only without approvals, or asking before every write", function()
    local ro = codex.build_interactive_args({ cmd = "codex", thread_id = "t1" })
    assert.is_true(has(ro, "--sandbox", "read-only", "--ask-for-approval", "never"))
    assert.is_true(has(ro, "resume", "t1"))
    local w = codex.build_interactive_args({ cmd = "codex", write = true, prompt = "fix it" })
    assert.is_true(has(w, "--sandbox", "read-only", "--ask-for-approval", "on-request"))
    assert.are.equal("fix it", w[#w])
    assert.is_nil(index(w, "resume"))
    local cont = codex.build_interactive_args({ cmd = "codex", write = true, prompt = "more", resume = true })
    assert.is_true(has(cont, "resume", "--last", "more"))
  end)
end)

describe("codex adapter: helpers", function()
  it("turns commands into reads, searches and listings", function()
    assert.are.same({ name = "Read", path = "svc.py" }, codex.describe_command("bash -lc 'sed -n 1,40p svc.py'"))
    assert.are.same({ name = "Read", path = "a b.lua" }, codex.describe_command([[/bin/zsh -lc "cat 'a b.lua'"]]))
    assert.are.same(
      { name = "Grep", pattern = "def load", path = "src" },
      codex.describe_command([[bash -lc "rg -n 'def load' src"]])
    )
    assert.are.same({ name = "Glob", path = "lua" }, codex.describe_command("bash -lc 'rg --files lua'"))
    assert.are.same({ name = "Glob", path = "src" }, codex.describe_command("ls -la src"))
    assert.are.same({ name = "Grep", pattern = "TODO" }, codex.describe_command("git grep TODO"))
    assert.are.equal("Run", codex.describe_command("bash -lc 'make test'").name)
  end)

  it("reads the structured answer, null fields included, and falls back to plain text", function()
    local r = codex.parse_message(
      '{"message":"m","references":[{"file":"a","line":1,"end_line":null,"side":null,"description":null}],"edits":null}'
    )
    assert.are.equal("m", r.message)
    assert.are.same({ { file = "a", line = 1 } }, r.references)
    assert.is_nil(r.edits)
    assert.are.same({ message = "plain", references = {} }, codex.parse_message("plain"))
  end)

  it("reads the steps of a tour", function()
    local r = instructions.parse(vim.json.encode({
      message = "m",
      references = {},
      edits = {},
      tour = { { file = "a.lua", line = 1, end_line = vim.NIL, text = "t" } },
    }))
    assert.are.same({ { file = "a.lua", line = 1, text = "t" } }, require("differ.review.tour").normalize(r.tour))
  end)

  it("uses a strict schema: every property required, nothing else allowed", function()
    local s = instructions.schema(true)
    assert.is_false(s.additionalProperties)
    assert.are.same({ "edits", "message", "references", "tour" }, s.required)
    local ref = s.properties.references.items
    assert.are.same({ "description", "end_line", "file", "line", "side" }, ref.required)
    assert.are.same({ "integer", "null" }, ref.properties.end_line.type)
    local f = vim.json.decode(table.concat(vim.fn.readfile(codex.schema_file()), "\n"))
    assert.are.equal("object", f.type)
  end)
end)

describe("codex adapter: with a fake CLI", function()
  local args_file, stdin_file
  before_each(function()
    args_file, stdin_file = vim.fn.tempname(), vim.fn.tempname()
    vim.env.FAKE_ARGS_FILE, vim.env.FAKE_STDIN_FILE, vim.env.FAKE_SCENARIO = args_file, stdin_file, nil
  end)
  after_each(function()
    vim.env.FAKE_ARGS_FILE, vim.env.FAKE_STDIN_FILE, vim.env.FAKE_SCENARIO = nil, nil, nil
  end)

  it("answers with references and reports what it read", function()
    local r = run(codex.new({ cmd = FAKE }))
    assert.is_nil(r.err)
    assert.are.equal("Hello world\n", r.done.message)
    assert.are.same({ { file = "svc.py", line = 2, side = "new" } }, r.done.references)
    assert.are.equal("fake-thread", r.done.session_id)
    assert.are.equal("Read", r.tools[1].name)
    assert.are.equal("svc.py", r.tools[1].path)
    assert.are.equal("Grep", r.tools[2].name)
    assert.are.equal("Reading svc.py", r.status[1])
  end)

  it("sends the instructions with the first question only, then resumes the thread", function()
    local a = codex.new({ cmd = FAKE })
    run(a, "first question")
    run(a, "second question")
    local c = calls(args_file)
    assert.is_nil(index(c[1], "resume"))
    assert.is_true(has(c[2], "resume", "fake-thread", "-"))
    assert.is_true(has(c[2], "--sandbox", "read-only"))
    local stdin = table.concat(vim.fn.readfile(stdin_file), "\n")
    local first, second = stdin:match("^(.-)\n%-%-%-\n(.-)\n%-%-%-$")
    assert.is_truthy(first:find("<differ-instructions>", 1, true))
    assert.is_truthy(first:find("first question", 1, true))
    assert.are.equal("second question", second)
    a:reset()
    run(a, "again")
    assert.is_nil(index(calls(args_file)[3], "resume"))
  end)

  it("takes a plain-text answer as the message", function()
    vim.env.FAKE_SCENARIO = "plain"
    local r = run(codex.new({ cmd = FAKE }))
    assert.are.equal("just text", r.done.message)
  end)

  it("aborts when Codex tries to change files", function()
    vim.env.FAKE_SCENARIO = "writes"
    local a = codex.new({ cmd = FAKE })
    local r = run(a)
    assert.is_truthy(r.err:find("Read-only mode cannot be guaranteed", 1, true))
    assert.is_nil(a.thread_id)
  end)

  it("reports a failed turn and a crash", function()
    vim.env.FAKE_SCENARIO = "failed"
    assert.are.equal("You are not logged in", run(codex.new({ cmd = FAKE })).err)
    vim.env.FAKE_SCENARIO = "crash"
    local err = run(codex.new({ cmd = FAKE })).err
    assert.is_truthy(err:find("code 3", 1, true))
    assert.is_truthy(err:find("boom", 1, true))
  end)

  it("reports a missing CLI", function()
    local r = run(codex.new({ cmd = "/nonexistent/codex" }))
    assert.is_truthy(r.err:find("not found", 1, true))
  end)

  it("cancels a running request and starts a new thread next time", function()
    vim.env.FAKE_SCENARIO = "slow"
    local a = codex.new({ cmd = FAKE })
    local called = false
    local h = a:send({ prompt = "p", question = "q" }, {
      on_complete = function()
        called = true
      end,
      on_error = function()
        called = true
      end,
    })
    vim.wait(300)
    h.cancel()
    vim.wait(300)
    assert.is_false(called)
    assert.is_nil(a.thread_id)
  end)

  it("runs in the repository root", function()
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir, "p")
    local script = dir .. "/pwd-codex.sh"
    vim.fn.writefile({
      "#!/usr/bin/env bash",
      "cat >/dev/null",
      'printf \'{"type":"item.completed","item":{"id":"i","type":"agent_message","text":"%s"}}\\n\' "$PWD"',
      'echo \'{"type":"turn.completed"}\'',
    }, script)
    vim.fn.setfperm(script, "rwxr-xr-x")
    local r = {}
    codex.new({ cmd = script }):send({ prompt = "p", question = "q", cwd = dir }, {
      on_complete = function(resp)
        r.done = resp
      end,
      on_error = function(m)
        r.err = m
      end,
    })
    assert(vim.wait(10000, function()
      return r.done or r.err
    end, 10))
    assert.are.equal(vim.uv.fs_realpath(dir), vim.uv.fs_realpath(r.done.message))
  end)
end)
