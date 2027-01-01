local config = require("differ.config")

describe(":checkhealth differ", function()
  local reports, orig
  before_each(function()
    reports = {}
    orig = {}
    for _, k in ipairs({ "start", "ok", "warn", "error", "info" }) do
      orig[k] = vim.health[k]
      vim.health[k] = function(msg)
        reports[#reports + 1] = k .. ": " .. msg
      end
    end
  end)
  after_each(function()
    for k, f in pairs(orig) do
      vim.health[k] = f
    end
  end)

  local function has(kind, text)
    for _, r in ipairs(reports) do
      if r:find(kind .. ": ", 1, true) == 1 and r:find(text, 1, true) then
        return true
      end
    end
    return false
  end

  it("reports a missing AI CLI as an error and a missing lazygit as a warning", function()
    config.setup({
      ai = { claude = { cmd = "no-such-claude" } },
      lazygit = { cmd = "no-such-lazygit" },
    })
    require("differ.health").check()
    assert.is_true(has("ok", "Neovim"))
    assert.is_true(has("ok", "git: `git`"))
    assert.is_true(has("error", "`no-such-claude` is not on $PATH"))
    assert.is_true(has("warn", "`no-such-lazygit` is not on $PATH"))
  end)

  it("checks the API credentials without showing them", function()
    local saved = vim.env.DIFFER_TEST_KEY
    vim.env.DIFFER_TEST_KEY = "sk-secret-value"
    config.setup({ ai = { provider = "api", api = { api_key_env = "DIFFER_TEST_KEY" } } })
    require("differ.health").check()
    assert.is_true(has("ok", "$DIFFER_TEST_KEY is set"))
    assert.is_falsy(table.concat(reports, "\n"):find("sk-secret-value", 1, true))
    vim.env.DIFFER_TEST_KEY = nil
    config.setup({ ai = { provider = "api", api = { api_key_env = "DIFFER_TEST_KEY" } } })
    reports = {}
    local ant = vim.fn.executable("ant") == 1
    require("differ.health").check()
    if not ant then
      assert.is_true(has("error", "No credentials: $DIFFER_TEST_KEY is not set"))
    end
    vim.env.DIFFER_TEST_KEY = saved
  end)
end)
