local api = require("differ.ai.adapters.api")
local tools = require("differ.ai.tools")
local h = require("tests.helpers")

local FAKE = vim.fn.fnamemodify("tests/fixtures/fake-curl.sh", ":p")

local function run(adapter, prompt, cwd)
  local r = { status = {}, tools = {} }
  adapter:send({ prompt = prompt or "Review question", question = "q", cwd = cwd }, {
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

local function answer_json(message, refs)
  return vim.json.encode({ message = message, references = refs or {}, edits = {} })
end

describe("api adapter", function()
  local fake, repo
  local saved = {}

  local function canned(n, tbl, status)
    vim.fn.writefile({ vim.json.encode(tbl) }, fake .. "/" .. n .. ".json")
    if status then
      vim.fn.writefile({ tostring(status) }, fake .. "/" .. n .. ".status")
    end
  end
  local function body(n)
    return vim.json.decode(table.concat(vim.fn.readfile(fake .. "/" .. n .. ".body"), "\n"))
  end
  local function cfg(n)
    return table.concat(vim.fn.readfile(fake .. "/" .. n .. ".cfg"), "\n")
  end
  local function new(opts)
    return api.new(vim.tbl_extend("force", { curl = FAKE, exclude = { ".env" } }, opts or {}))
  end

  before_each(function()
    fake = vim.fn.tempname()
    vim.fn.mkdir(fake, "p")
    for _, k in ipairs({ "FAKE_DIR", "ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "OPENAI_API_KEY" }) do
      saved[k] = vim.env[k]
    end
    vim.env.FAKE_DIR = fake
    vim.env.ANTHROPIC_API_KEY = "sk-test"
    vim.env.ANTHROPIC_AUTH_TOKEN = nil
    vim.env.OPENAI_API_KEY = nil
    repo = h.repo()
    h.write(repo, "svc.py", "def load():\n    return 1\n")
    h.write(repo, ".env", "SECRET=1\n")
  end)
  after_each(function()
    for k, v in pairs(saved) do
      vim.env[k] = v
    end
  end)

  describe("anthropic format", function()
    it("answers in one request: the model, headers, schema and instructions are sent", function()
      canned(1, {
        stop_reason = "end_turn",
        content = {
          { type = "text", text = answer_json("Hello", { { file = "svc.py", line = 2, end_line = vim.NIL } }) },
        },
      })
      local r = run(new(), "why?", repo)
      assert.is_nil(r.err)
      assert.are.equal("Hello", r.done.message)
      assert.are.same({ { file = "svc.py", line = 2 } }, r.done.references)
      local b = body(1)
      assert.are.equal("claude-opus-5-6", b.model)
      assert.are.equal("medium", b.output_config.effort)
      assert.are.equal("json_schema", b.output_config.format.type)
      assert.are.equal("default", b.fallbacks)
      assert.is_truthy(b.system:find("read_file", 1, true))
      assert.are.same({ { role = "user", content = "why?" } }, b.messages)
      local c = cfg(1)
      assert.is_truthy(c:find('header = "x-api-key: sk-test"', 1, true))
      assert.is_truthy(c:find("anthropic-version: 2026-10-21", 1, true))
      assert.is_truthy(c:find("anthropic-beta: server-side-fallback-2026-07-01", 1, true))
      local args = table.concat(vim.fn.readfile(fake .. "/1.args"), "\n")
      assert.is_nil(args:find("sk-test", 1, true)) -- the key never appears in argv
      assert.is_truthy(args:find("https://api.anthropic.com/v1/messages", 1, true))
    end)

    it("runs the tools the model asks for and sends all results back in one message", function()
      canned(1, {
        stop_reason = "tool_use",
        content = {
          { type = "thinking", thinking = "", signature = "sig" },
          { type = "tool_use", id = "t1", name = "read_file", input = { path = "svc.py" } },
          { type = "tool_use", id = "t2", name = "search", input = { pattern = "def load" } },
          { type = "tool_use", id = "t3", name = "read_file", input = { path = ".env" } },
        },
      })
      canned(2, { stop_reason = "end_turn", content = { { type = "text", text = answer_json("Done") } } })
      local r = run(new(), "q", repo)
      assert.is_nil(r.err)
      assert.are.equal("Done", r.done.message)
      assert.are.same(
        { "Read", "Grep", "Read" },
        vim.tbl_map(function(t)
          return t.name
        end, r.tools)
      )
      local b = body(2)
      assert.are.equal(3, #b.messages)
      assert.are.equal("sig", b.messages[2].content[1].signature) -- the assistant turn goes back unchanged
      local results = b.messages[3].content
      assert.are.equal("tool_result", results[1].type)
      assert.is_truthy(results[1].content:find("1\tdef load():", 1, true))
      assert.is_truthy(results[2].content:find("svc.py:1:def load():", 1, true))
      assert.is_true(results[3].is_error) -- .env is excluded
      assert.is_nil(results[3].content:find("SECRET", 1, true))
    end)

    it("reads the git history through its tools, without excluded files", function()
      h.git(repo, "add", ".")
      h.git(repo, "commit", "-q", "-m", "add the loader")
      canned(1, {
        stop_reason = "tool_use",
        content = {
          { type = "tool_use", id = "t1", name = "git_log", input = vim.empty_dict() },
          { type = "tool_use", id = "t2", name = "git_file", input = { commit = "HEAD", path = ".env" } },
        },
      })
      canned(2, { stop_reason = "end_turn", content = { { type = "text", text = answer_json("Done") } } })
      local r = run(new({ history = true }), "q", repo)
      assert.is_nil(r.err)
      assert.are.same(
        { "git_log", "git_file" },
        vim.tbl_map(function(t)
          return t.name
        end, r.tools)
      )
      assert.are.equal("Reading the git history", r.status[1])
      local first = body(1)
      assert.is_truthy(first.system:find("git_blame", 1, true))
      assert.are.equal(7, #first.tools)
      for _, t in ipairs(first.tools) do
        assert.are.equal("object", t.input_schema.type)
      end
      local results = body(2).messages[3].content
      assert.is_truthy(results[1].content:find("add the loader", 1, true))
      assert.is_nil(results[1].is_error)
      assert.is_true(results[2].is_error)
      assert.is_nil(results[2].content:find("SECRET", 1, true))
    end)

    it("neither offers nor runs the history tools when ai.history is off", function()
      canned(1, {
        stop_reason = "tool_use",
        content = { { type = "tool_use", id = "t1", name = "git_log", input = vim.empty_dict() } },
      })
      canned(2, { stop_reason = "end_turn", content = { { type = "text", text = answer_json("Done") } } })
      run(new(), "q", repo)
      assert.are.equal(3, #body(1).tools)
      assert.is_nil(body(1).system:find("git_log", 1, true))
      local result = body(2).messages[3].content[1]
      assert.is_true(result.is_error)
      assert.is_truthy(result.content:find("Unknown tool", 1, true))
    end)

    it("keeps the conversation for follow-ups and forgets it on reset", function()
      canned(1, { stop_reason = "end_turn", content = { { type = "text", text = answer_json("one") } } })
      canned(2, { stop_reason = "end_turn", content = { { type = "text", text = answer_json("two") } } })
      canned(3, { stop_reason = "end_turn", content = { { type = "text", text = answer_json("three") } } })
      local a = new()
      run(a, "first", repo)
      run(a, "second", repo)
      assert.are.equal(3, #body(2).messages)
      a:reset()
      run(a, "third", repo)
      assert.are.equal(1, #body(3).messages)
    end)

    it("takes the tools away after max_steps so the model has to answer", function()
      canned(
        1,
        { stop_reason = "tool_use", content = { { type = "tool_use", id = "t1", name = "list_files", input = {} } } }
      )
      canned(2, { stop_reason = "end_turn", content = { { type = "text", text = "plain answer" } } })
      local r = run(new({ max_steps = 1 }), "q", repo)
      assert.are.equal("plain answer", r.done.message)
      assert.is_nil(body(1).tool_choice)
      assert.are.same({ type = "none" }, body(2).tool_choice)
      assert.is_truthy(body(2).messages[3].content[1].content:find("svc.py", 1, true))
    end)

    it("reports API errors, refusals and cut-off answers, and rolls the conversation back", function()
      local a = new()
      canned(1, { type = "error", error = { type = "authentication_error", message = "invalid x-api-key" } }, 401)
      assert.are.equal("API error 401: invalid x-api-key", run(a, "q", repo).err)
      assert.are.same({}, a.messages)
      canned(2, { stop_reason = "refusal", content = {} })
      assert.is_truthy(run(a, "q", repo).err:find("declined", 1, true))
      canned(3, { stop_reason = "max_tokens", content = {} })
      assert.is_truthy(run(a, "q", repo).err:find("max_tokens", 1, true))
      assert.are.same({}, a.messages)
    end)

    it("sends a request again once when the schema could not be met", function()
      canned(1, { stop_reason = "schema_enforcement_failed", content = {} })
      canned(2, { stop_reason = "end_turn", content = { { type = "text", text = answer_json("ok") } } })
      local a = new()
      assert.are.equal("ok", run(a, "q", repo).done.message)
      assert.are.equal(2, #a.messages) -- the discarded response is not in the history
    end)

    it("uses ANTHROPIC_AUTH_TOKEN, and leaves fallbacks out for other endpoints", function()
      vim.env.ANTHROPIC_API_KEY = nil
      vim.env.ANTHROPIC_AUTH_TOKEN = "tok"
      canned(1, { stop_reason = "end_turn", content = { { type = "text", text = answer_json("x") } } })
      run(new({ url = "https://proxy.example/v1/messages", effort = false }), "q", repo)
      assert.is_truthy(cfg(1):find("Authorization: Bearer tok", 1, true))
      assert.is_nil(cfg(1):find("anthropic-beta", 1, true))
      assert.is_nil(body(1).fallbacks)
      assert.is_nil(body(1).output_config.effort)
    end)

    it("cancels without calling back and drops the question from the history", function()
      vim.fn.writefile({ "5" }, fake .. "/1.sleep")
      local a = new()
      local called = false
      local handle = a:send({ prompt = "p", question = "q", cwd = repo }, {
        on_complete = function()
          called = true
        end,
        on_error = function()
          called = true
        end,
      })
      vim.wait(300)
      handle.cancel()
      vim.wait(200)
      assert.is_false(called)
      assert.are.same({}, a.messages)
    end)
  end)

  describe("openai format", function()
    it("needs a model", function()
      assert.has_error(function()
        api.new({ format = "openai" })
      end)
    end)

    it("runs tools through tool_calls and reads the answer from the message", function()
      vim.env.OPENAI_API_KEY = "sk-oa"
      canned(1, {
        choices = {
          {
            finish_reason = "tool_calls",
            message = {
              role = "assistant",
              content = vim.NIL,
              tool_calls = {
                {
                  id = "c1",
                  type = "function",
                  ["function"] = { name = "read_file", arguments = '{"path":"svc.py"}' },
                },
              },
            },
          },
        },
      })
      canned(2, {
        choices = { { finish_reason = "stop", message = { role = "assistant", content = answer_json("From GPT") } } },
      })
      local r = run(new({ format = "openai", model = "gpt-test" }), "q", repo)
      assert.is_nil(r.err)
      assert.are.equal("From GPT", r.done.message)
      local b1, b2 = body(1), body(2)
      assert.are.equal("gpt-test", b1.model)
      assert.are.equal("system", b1.messages[1].role)
      assert.are.equal("function", b1.tools[1].type)
      assert.are.equal("json_schema", b1.response_format.type)
      assert.is_true(b1.response_format.json_schema.strict)
      assert.is_nil(b1.output_config)
      assert.are.equal("tool", b2.messages[4].role)
      assert.are.equal("c1", b2.messages[4].tool_call_id)
      assert.is_truthy(b2.messages[4].content:find("def load", 1, true))
      assert.is_truthy(cfg(1):find("Authorization: Bearer sk-oa", 1, true))
      assert.is_nil(cfg(1):find("anthropic", 1, true))
      assert.is_truthy(table.concat(vim.fn.readfile(fake .. "/1.args"), "\n"):find("api.openai.com", 1, true))
    end)

    it("offers the history tools as functions", function()
      canned(
        1,
        { choices = { { finish_reason = "stop", message = { role = "assistant", content = answer_json("ok") } } } }
      )
      run(new({ format = "openai", model = "m", history = true }), "q", repo)
      local b = body(1)
      assert.are.equal(7, #b.tools)
      assert.are.equal("git_log", b.tools[4]["function"].name)
      assert.are.equal("object", b.tools[4]["function"].parameters.type)
      assert.is_truthy(b.messages[1].content:find("git_log", 1, true))
    end)

    it("works without a key for a local server", function()
      canned(1, { choices = { { finish_reason = "stop", message = { role = "assistant", content = "plain" } } } })
      local r = run(
        new({
          format = "openai",
          model = "llama",
          url = "http://localhost:11434/v1/chat/completions",
          structured = false,
        }),
        "q",
        repo
      )
      assert.are.equal("plain", r.done.message)
      assert.is_nil(cfg(1):find("Authorization", 1, true))
      assert.is_nil(body(1).response_format)
    end)
  end)
end)

describe("api tools", function()
  local repo
  before_each(function()
    repo = h.repo()
    h.write(repo, "src/a.lua", "local x = 1\nreturn x\n")
    h.write(repo, "secrets/key.txt", "k\n")
    h.git(repo, "add", ".")
    h.git(repo, "commit", "-q", "-m", "init")
    h.write(repo, "new.lua", "-- untracked\n")
  end)
  local function call(name, input)
    local r
    tools.run(name, input, { root = repo, exclude = { "secrets/**" } }, function(text, err)
      r = { text = text, err = err }
    end)
    assert(vim.wait(5000, function()
      return r ~= nil
    end, 10))
    return r
  end

  it(
    "reads ranges of a file with line numbers, and refuses paths outside the repository, .git and excluded files",
    function()
      assert.are.equal("2\treturn x", call("read_file", { path = "src/a.lua", start_line = 2 }).text)
      assert.is_true(call("read_file", { path = "../../etc/passwd" }).err)
      assert.is_true(call("read_file", { path = ".git/config" }).err)
      assert.is_true(call("read_file", { path = "secrets/key.txt" }).err)
    end
  )

  it("searches tracked and untracked files, skipping excluded ones", function()
    local r = call("search", { pattern = "untracked|local x|^k$" })
    assert.is_truthy(r.text:find("src/a.lua:1:local x = 1", 1, true))
    assert.is_truthy(r.text:find("new.lua:1:", 1, true))
    assert.is_nil(r.text:find("secrets", 1, true))
    assert.are.equal("No matches", call("search", { pattern = "nothing here", path = "src" }).text)
    assert.is_true(call("search", { pattern = "x", path = "../.." }).err)
  end)

  it("lists files by glob", function()
    local r = call("list_files", { glob = "**/*.lua" })
    assert.are.same(
      { "new.lua", "src/a.lua" },
      (function()
        local l = vim.split(r.text, "\n")
        table.sort(l)
        return l
      end)()
    )
    assert.is_nil(call("list_files", {}).text:find("secrets", 1, true))
  end)
end)
