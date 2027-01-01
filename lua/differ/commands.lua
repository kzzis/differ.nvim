--- User commands. Everything is a subcommand of :Differ (`:Differ ask`, `:Differ tour`, ...), with
--- completion and `:Differ help`. The older :DifferXxx commands stay as aliases.
local M = {}

local function session()
  return require("differ.review.session")
end

---@param o table command arguments
local function range(o)
  return o.range > 0 and { o.line1, o.line2 } or nil
end

---@class DifferSubcommand
---@field name string
---@field desc string
---@field run fun(o: table, args: string[], rest: string)
---@field complete string[]? words for the first argument
---@field alias string? the older :DifferXxx command

---@type DifferSubcommand[]
M.subcommands = {
  -- reading and asking
  {
    name = "ask",
    alias = "DifferAsk",
    complete = { "hunk", "file", "all", "repo" },
    desc = "ask about the selected lines, the cursor line, the hunk, a file (file), all changes (all) or the repository (repo)",
    run = function(o, args)
      session().ask_command(args[1], range(o))
    end,
  },
  {
    name = "tour",
    alias = "DifferTour",
    complete = { "repo", "next", "back", "end" },
    desc = "guided tour from the selected lines or the cursor line; tour repo <question>: the whole repository; tour next / back / end",
    run = function(o, args, rest)
      local only = #args == 1 and args[1]
      if only == "next" then
        return session().tour_step(1)
      elseif only == "back" or only == "prev" then
        return session().tour_step(-1)
      elseif only == "end" then
        return session().tour_end()
      elseif args[1] == "repo" then
        return session().tour(rest:match("^%s*repo%s*(.*)$"), nil, "repo")
      end
      session().tour(rest, range(o))
    end,
  },
  {
    name = "explain",
    alias = "DifferExplain",
    desc = "note under the hunk: why it was implemented this way (optionally your own question)",
    run = function(o, _, rest)
      session().explain(rest ~= "" and rest or nil, range(o))
    end,
  },
  {
    name = "notes",
    complete = { "toggle", "clear" },
    desc = "notes under the hunks: notes toggle shows / hides them, notes clear removes them",
    run = function(_, args)
      if args[1] == "clear" then
        return session().explain_clear()
      end
      session().explain_toggle()
    end,
  },
  -- proposed changes
  {
    name = "changes",
    complete = { "next", "back", "close" },
    desc = "show the changes the AI proposed in the code (ga apply · gr reject · gu undo); changes next / back / close",
    run = function(_, args)
      local s = session()
      if args[1] == "next" then
        return s.preview_step(1)
      elseif args[1] == "back" or args[1] == "prev" then
        return s.preview_step(-1)
      elseif args[1] == "close" or args[1] == "end" then
        return s.preview_end()
      end
      s.preview_last()
    end,
  },
  -- review comments
  {
    name = "comment",
    alias = "DifferComment",
    desc = "comment on the diff line (or the selected lines)",
    run = function(o)
      session().comment(range(o))
    end,
  },
  {
    name = "comments",
    alias = "DifferComments",
    complete = { "clear" },
    desc = "list the review comments; comments clear removes them all",
    run = function(_, args)
      if args[1] == "clear" then
        return session().comments_clear()
      end
      session().comments_list()
    end,
  },
  {
    name = "submit",
    alias = "DifferSubmit",
    desc = "send the review comments as a change request",
    run = function()
      session().comment_submit()
    end,
  },
  {
    name = "edit",
    alias = "DifferEdit",
    desc = "continue the Claude Code / Codex session that may edit files",
    run = function()
      session().edit(nil, true)
    end,
  },
  {
    name = "log",
    alias = "DifferTerminalLog",
    desc = "show the output of the last Claude Code / Codex view again",
    run = function()
      session().terminal_log()
    end,
  },
  -- conversation
  {
    name = "cancel",
    alias = "DifferCancel",
    desc = "cancel the running request",
    run = function()
      session().cancel()
    end,
  },
  {
    name = "reset",
    alias = "DifferReset",
    desc = "forget the conversation and start a new one",
    run = function()
      session().reset_chat()
    end,
  },
  {
    name = "terminal",
    alias = "DifferTerminal",
    desc = "continue in the real Claude Code / Codex UI",
    run = function()
      session().terminal()
    end,
  },
  -- the review screen
  {
    name = "chat",
    alias = "DifferToggleChat",
    desc = "show / hide the chat",
    run = function()
      session().toggle_chat()
    end,
  },
  {
    name = "files",
    alias = "DifferToggleFiles",
    complete = { "list", "tree" },
    desc = "show / hide the file list; files list / files tree: choose its view",
    run = function(_, args)
      if args[1] then
        return session().files_view(args[1])
      end
      session().toggle_files()
    end,
  },
  {
    name = "diff",
    alias = "DifferToggleDiff",
    desc = "show / hide the diff",
    run = function()
      session().toggle_diff()
    end,
  },
  {
    name = "panes",
    alias = "DifferPanes",
    complete = { "files", "diff", "chat" },
    desc = "show these panes (files, diff, chat; none: all three)",
    run = function(_, args)
      session().panes(args)
    end,
  },
  {
    name = "zoom",
    alias = "DifferZoom",
    desc = "the pane under the cursor full screen; again: back",
    run = function()
      session().zoom()
    end,
  },
  -- git
  {
    name = "commit",
    complete = { "all" },
    desc = "the AI drafts the commit message for the staged changes (commit all: every change), using the review conversation; edit it, :w commits",
    run = function(_, args)
      require("differ.review.commit").open(args[1] == "all")
    end,
  },
  {
    name = "lazygit",
    desc = "lazygit in a floating window, in the repository (the review is read again when it exits)",
    run = function(_, args)
      require("differ.lazygit").open(args)
    end,
  },
  {
    name = "refresh",
    alias = "DifferRefresh",
    desc = "reload the changes from git",
    run = function()
      session().refresh()
    end,
  },
  {
    name = "close",
    alias = "DifferClose",
    desc = "close differ",
    run = function()
      session().close()
    end,
  },
  {
    name = "help",
    desc = "list these subcommands",
    run = function()
      M.help()
    end,
  },
}

---@param name string
---@return DifferSubcommand?
function M.find(name)
  for _, c in ipairs(M.subcommands) do
    if c.name == name then
      return c
    end
  end
end

--- `:Differ help`: every subcommand with what it does.
function M.help()
  local lines = { ":Differ            open the review of the changes" }
  for _, c in ipairs(M.subcommands) do
    lines[#lines + 1] = (":Differ %-10s %s"):format(c.name, c.desc)
  end
  vim.api.nvim_echo({ { table.concat(lines, "\n") } }, true, {})
end

--- Completion of `:Differ <subcommand> <argument>`.
---@param lead string
---@param line string
---@return string[]
function M.complete(lead, line)
  local words = vim.split(vim.trim(line:gsub("^%S*Differ", "", 1)), "%s+", { trimempty = true })
  local typing_first = #words == 0 or (#words == 1 and not line:match("%s$"))
  local out = {}
  if typing_first then
    for _, c in ipairs(M.subcommands) do
      if vim.startswith(c.name, lead) then
        out[#out + 1] = c.name
      end
    end
    return out
  end
  local c = M.find(words[1])
  for _, w in ipairs(c and c.complete or {}) do
    if vim.startswith(w, lead) then
      out[#out + 1] = w
    end
  end
  return out
end

--- Run `:Differ [subcommand] [arguments]`.
---@param o table command arguments
function M.run(o)
  local name = o.fargs[1]
  if not name then
    return session().open()
  end
  local c = M.find(name)
  if not c then
    return vim.notify("[differ] unknown subcommand '" .. name .. "' (:Differ help lists them)", vim.log.levels.WARN)
  end
  local args = vim.list_slice(o.fargs, 2)
  local rest = vim.trim(o.args:gsub("^%s*%S+", "", 1))
  c.run(o, args, rest)
end

function M.register()
  local cmd = vim.api.nvim_create_user_command
  cmd("Differ", M.run, {
    nargs = "*",
    range = true,
    complete = M.complete,
    desc = "differ: no argument opens the review; :Differ help lists the subcommands (ask, tour, changes, ...)",
  })

  -- the older commands, kept as aliases
  for _, c in ipairs(M.subcommands) do
    if c.alias then
      cmd(c.alias, function(o)
        c.run(o, o.fargs, o.args)
      end, {
        nargs = "*",
        range = true,
        complete = c.complete and function(lead, line)
          return line:match("^%S+%s+%S*$")
              and vim.tbl_filter(function(w)
                return vim.startswith(w, lead)
              end, c.complete)
            or {}
        end or nil,
        desc = "differ: " .. c.desc .. " (same as :Differ " .. c.name .. ")",
      })
    end
  end
  local function alias(name, fn, desc)
    cmd(name, fn, { nargs = "*", range = true, desc = "differ: " .. desc })
  end
  alias("DifferFilesView", function(o)
    session().files_view(o.fargs[1])
  end, "file list as a list or a tree (same as :Differ files list|tree)")
  alias("DifferExplainToggle", function()
    session().explain_toggle()
  end, "show / hide the notes (same as :Differ notes toggle)")
  alias("DifferExplainClear", function()
    session().explain_clear()
  end, "remove the notes (same as :Differ notes clear)")
  alias("DifferCommentsClear", function()
    session().comments_clear()
  end, "remove the comments (same as :Differ comments clear)")
  alias("DifferTourNext", function()
    session().tour_step(1)
  end, "next step of the tour (same as :Differ tour next)")
  alias("DifferTourPrev", function()
    session().tour_step(-1)
  end, "previous step of the tour (same as :Differ tour back)")
  alias("DifferTourEnd", function()
    session().tour_end()
  end, "end the tour (same as :Differ tour end)")
  alias("DifferBack", function()
    session().back()
  end, "back from a shown source to the diff")
  alias("DifferNextHunk", function()
    session().step_hunk(1)
  end, "next hunk")
  alias("DifferPrevHunk", function()
    session().step_hunk(-1)
  end, "previous hunk")
end

return M
