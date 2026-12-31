-- Run with: make test   (nvim --clean --headless -l tests/run.lua [filter])
local here = vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p")))
vim.opt.rtp:prepend(here)
vim.o.columns, vim.o.lines = 200, 50
vim.o.swapfile = false
vim.env.GIT_CONFIG_GLOBAL, vim.env.GIT_CONFIG_NOSYSTEM = "/dev/null", "1"

local twin, ui, git = require("evil-twin"), require("evil-twin.ui"), require("evil-twin.git")
local notes = {}
vim.notify = function(m)
  notes[#notes + 1] = m
end

local root
local function sh(args, stdin)
  local r = vim.system(vim.list_extend({ "git" }, args), { cwd = root, stdin = stdin }):wait()
  assert(r.code == 0, table.concat(args, " ") .. ": " .. r.stderr)
  return r.stdout
end
local function put(path, text)
  vim.fn.mkdir(vim.fs.dirname(root .. "/" .. path), "p")
  local f = assert(io.open(root .. "/" .. path, "wb"))
  f:write(text)
  f:close()
end
local function get(path)
  local f = assert(io.open(root .. "/" .. path, "rb"))
  local s = f:read("*a")
  f:close()
  return s
end
local function repo(files, opts)
  root = vim.uv.fs_realpath(vim.fn.tempname():match("^(.*)/")) .. "/repo" .. vim.uv.hrtime()
  vim.fn.mkdir(root, "p")
  sh({ "init", "-q", "-b", "main" })
  sh({ "config", "user.name", "Test" })
  sh({ "config", "user.email", "test@example.com" })
  for p, t in pairs(files) do
    put(p, t)
  end
  if not (opts and opts.unborn) then
    sh({ "add", "-A" })
    sh({ "commit", "-qm", "init", "--allow-empty" })
  end
end
local function eq(want, got, what)
  if not vim.deep_equal(want, got) then
    error(("%s\n  want %s\n  got  %s"):format(what or "not equal", vim.inspect(want), vim.inspect(got)), 2)
  end
end
local function settle()
  vim.wait(5000, function()
    local s = ui._state()
    return not s or (s.view and not s.loading and not s.writing and not s.again)
  end, 5)
  vim.wait(30)
end
local function open(opts)
  twin.setup(vim.tbl_deep_extend("force", { view = "unified" }, opts or {}))
  twin.open(root)
  settle()
  return ui._state()
end
local function press(k)
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(k, true, false, true), "xt", false)
  -- Headless Neovim does not fire CursorMoved by itself.
  if ui._state() then
    vim.api.nvim_exec_autocmds("CursorMoved", { buffer = 0 })
  end
  settle()
end
local function files()
  local out = {}
  for _, f in ipairs(ui._state().files) do
    out[f.path] = f.state
  end
  return out
end
local function to(pattern)
  local s = ui._state()
  vim.api.nvim_set_current_win(s.win_main)
  for i, l in ipairs(vim.api.nvim_buf_get_lines(s.buf_main, 0, -1, false)) do
    if l:find(pattern, 1, true) then
      vim.api.nvim_win_set_cursor(0, { i, 0 })
      vim.api.nvim_exec_autocmds("CursorMoved", { buffer = 0 })
      return
    end
  end
  error("no row with " .. pattern)
end
local function tree()
  return vim.api.nvim_buf_get_lines(ui._state().buf_tree, 0, -1, false)
end
local function to_tree(pattern)
  vim.api.nvim_set_current_win(ui._state().win_tree)
  for i, l in ipairs(tree()) do
    if l:find(pattern, 1, true) then
      vim.api.nvim_win_set_cursor(0, { i, 0 })
      vim.api.nvim_exec_autocmds("CursorMoved", { buffer = 0 })
      return
    end
  end
  error("no tree row with " .. pattern .. "\n" .. table.concat(tree(), "\n"))
end
local function numbered(n, changes)
  local out = {}
  for i = 1, n do
    out[i] = changes and changes[i] or ("line " .. i)
  end
  return table.concat(out, "\n") .. "\n"
end

local tests = {}
local function test(name, fn)
  tests[#tests + 1] = { name, fn }
end

test("stage and unstage a single hunk", function()
  repo({ ["a.txt"] = numbered(40) })
  put("a.txt", numbered(40, { [5] = "FIVE", [30] = "THIRTY" }))
  open()
  to("THIRTY")
  press("<Space>")
  eq({ ["a.txt"] = "partial" }, files())
  eq(numbered(40, { [30] = "THIRTY" }), sh({ "show", ":a.txt" }))
  local s = ui._state()
  eq(false, s.view.rows[vim.api.nvim_win_get_cursor(s.win_main)[1]].sec.staged, "cursor moves on to unstaged work")
  to_tree("a.txt")
  to("THIRTY")
  press("<Space>")
  eq({ ["a.txt"] = "unstaged" }, files())
  eq(numbered(40), sh({ "show", ":a.txt" }))
  eq(numbered(40, { [5] = "FIVE", [30] = "THIRTY" }), get("a.txt"), "worktree untouched")
end)

test("discard hunks, files and directories", function()
  local block = "begin\n  x\n  y\n  z\nend\n"
  repo({ ["a.txt"] = numbered(40), ["d/b.txt"] = "x\n", ["d/gone.txt"] = "x\n", ["r.txt"] = block:rep(30), ["z.txt"] = "x\n" })
  put("a.txt", numbered(40, { [5] = "FIVE" }))
  sh({ "add", "a.txt" })
  put("a.txt", numbered(40, { [5] = "FIVE", [20] = "TWENTY", [30] = "THIRTY" }))
  put("d/b.txt", "y\n")
  put("d/[new].txt", "new\n")
  put("d/n.txt", "keep\n")
  vim.uv.fs_unlink(root .. "/d/gone.txt")
  local lines = vim.split(block:rep(30), "\n")
  for _ = 1, 25 do
    table.insert(lines, 1, "new")
  end
  local want = table.concat(lines, "\n")
  lines[98] = "  CHANGED"
  put("r.txt", table.concat(lines, "\n"))
  put("z.txt", "ZED\n")

  local answer, asked = 2, {}
  local confirm = vim.fn.confirm
  vim.fn.confirm = function(q)
    asked[#asked + 1] = q
    return answer
  end
  local ok, err = xpcall(function()
    local s = open()
    to("THIRTY")
    press("d")
    eq(1, #asked)
    assert(get("a.txt"):find("THIRTY"), "No keeps the change")
    answer = 1
    press("d")
    eq(numbered(40, { [5] = "FIVE", [20] = "TWENTY" }), get("a.txt"), "only that hunk")
    -- Staged changes are out of reach.
    to_tree("a.txt")
    to("FIVE")
    local n = #asked
    press("d")
    eq(n, #asked)
    eq("This change is staged: unstage it first", notes[#notes])
    press("D")
    eq(numbered(40, { [5] = "FIVE" }), get("a.txt"))
    eq(numbered(40, { [5] = "FIVE" }), sh({ "show", ":a.txt" }), "index untouched")
    n = #asked
    to_tree("a.txt")
    press("d")
    eq(n, #asked)
    assert(notes[#notes]:find("is staged"), notes[#notes])
    -- The right one of many equal blocks.
    to("CHANGED")
    press("d")
    eq(want, get("r.txt"))
    -- A new file is deleted; the name is not a glob.
    to_tree("[new].txt")
    press("d")
    assert(asked[#asked]:find("Delete the new file"), asked[#asked])
    eq(nil, vim.uv.fs_stat(root .. "/d/[new].txt"))
    eq("keep\n", get("d/n.txt"))
    to_tree(" d")
    press("d")
    assert(asked[#asked]:find("Files: 3, of which 1 new"), asked[#asked])
    eq("x\n", get("d/b.txt"))
    eq("x\n", get("d/gone.txt"))
    eq(nil, vim.uv.fs_stat(root .. "/d/n.txt"))
    local buf = vim.fn.bufadd(root .. "/z.txt")
    vim.fn.bufload(buf)
    to("ZED")
    press("d")
    eq({ "x" }, vim.api.nvim_buf_get_lines(buf, 0, -1, false), "open buffer is read again")
    eq("x\n", get("z.txt"))
    eq("r.txt", s.current)
    to_tree("/")
    press("d")
    eq({ ["a.txt"] = "staged" }, files())
    eq(block:rep(30), get("r.txt"))
    press("d")
    eq("a.txt is staged: unstage it first", notes[#notes])
  end, debug.traceback)
  vim.fn.confirm = confirm
  assert(ok, err)
end)

test("staged work leaves the diff until its file is selected", function()
  repo({ ["a.txt"] = numbered(60), ["b.txt"] = "x\n", ["c.txt"] = "x\n" })
  put("a.txt", numbered(60, { [5] = "FIVE", [50] = "FIFTY" }))
  put("b.txt", "BEE\n")
  put("c.txt", "SEA\n")
  local s = open()
  local function shows(want)
    local text = table.concat(vim.api.nvim_buf_get_lines(s.buf_main, 0, -1, false), "\n")
    local got = {}
    for _, w in ipairs({ "FIVE", "FIFTY", "BEE", "SEA" }) do
      got[#got + 1] = text:find(w, 1, true) and w or nil
    end
    eq(want, table.concat(got, " "))
  end
  to("FIVE")
  press("<Space>")
  shows("FIFTY BEE SEA")
  eq("line 50", vim.api.nvim_get_current_line(), "on the next hunk")
  press("<Space>")
  shows("BEE SEA")
  eq("b.txt", s.current)
  to_tree("a.txt")
  shows("FIVE FIFTY BEE SEA")
  eq("a.txt", s.current)
  to_tree("b.txt")
  shows("BEE SEA")
  press("<CR>")
  shows("BEE")
  to_tree("/")
  press("<CR>")
  shows("BEE SEA")
  to_tree("a.txt")
  shows("FIVE FIFTY BEE SEA")
  -- Unstaging from the revealed file keeps the rest of it in view.
  to("FIVE")
  press("<Space>")
  eq("partial", files()["a.txt"])
  shows("FIVE FIFTY BEE SEA")
  to("FIVE")
  press("<Space>")
  shows("BEE SEA")
  to("SEA")
  press("<Space>")
  shows("BEE")
  eq("b.txt", s.current, "wraps to what is left above")
  press("M")
  shows("")
  for _, k in ipairs({ "J", "K", "<Space>", "M", "F", "<CR>", "s", "s" }) do
    press(k)
  end
  eq(0, #s.view.rows, "keys are harmless in the empty view")
  press("]")
  shows("FIVE FIFTY")
  -- Staging from the sidebar keeps the selected file in view.
  to_tree("b.txt")
  press("<Space>")
  shows("BEE")
  press("<Space>")
  shows("BEE")
end)

test("a hunk in repeated text lands in the right place", function()
  local block = "begin\n  x\n  y\n  z\nend\n"
  repo({ ["r.txt"] = block:rep(30) })
  local lines = vim.split(block:rep(30), "\n")
  local want = vim.deepcopy(lines)
  lines[73] = "  CHANGED"
  want[73] = "  CHANGED"
  for _ = 1, 25 do
    table.insert(lines, 1, "new")
  end
  put("r.txt", table.concat(lines, "\n"))
  open()
  to("CHANGED")
  press("<Space>")
  eq(table.concat(want, "\n"), sh({ "show", ":r.txt" }))
  -- Now both staged; unstage the later one again.
  press("M")
  eq({ ["r.txt"] = "staged" }, files())
  to_tree("r.txt")
  to("CHANGED")
  press("<Space>")
  local top = vim.split(block:rep(30), "\n")
  for _ = 1, 25 do
    table.insert(top, 1, "new")
  end
  eq(table.concat(top, "\n"), sh({ "show", ":r.txt" }))
end)

test("changed words are marked above the row colour", function()
  repo({ ["a.txt"] = "total = a + b\n" })
  put("a.txt", "total = a - b\n")
  local s = open()
  to("a - b")
  local lnum = vim.api.nvim_win_get_cursor(0)[1]
  local ns = vim.api.nvim_get_namespaces()["evil-twin"]
  local got = {}
  for _, m in ipairs(vim.api.nvim_buf_get_extmarks(s.buf_main, ns, { lnum - 1, 0 }, { lnum - 1, -1 }, { details = true })) do
    assert(not m[4].line_hl_group, "line_hl_group hides word marks")
    got[m[4].hl_group] = { m[3], m[4].end_col, m[4].priority }
  end
  eq({ EvilTwinAdd = { 0, 0, 10 }, EvilTwinAddWord = { 10, 11, 200 } }, got)
end)

test("blank lines that got text, and the reverse", function()
  repo({ ["a.txt"] = "one\n\nthree\nfour\n" })
  put("a.txt", "one\ntwo\nthree\n\n")
  open()
  to("two")
  local words = require("evil-twin.rows").words
  eq(nil, words("", "text"))
  eq(nil, words("text", ""))
end)

test("no newline at end of file, CRLF and odd names", function()
  repo({ ["no nl.txt"] = "a\nb", ["cr.txt"] = "a\r\nb\r\n", ['q"uo\te.txt'] = "x\n", ["[ab].txt"] = "x\n", ["a.txt"] = "x\n", ["é/ü.txt"] = "x\n" })
  put("no nl.txt", "a\nc")
  put("cr.txt", "a\r\nc\r\n")
  put('q"uo\te.txt', "y\n")
  put("[ab].txt", "y\n")
  put("a.txt", "y\n")
  put("é/ü.txt", "y\n")
  open()
  for _, p in ipairs({ "no nl.txt", "cr.txt", 'q"uo?e.txt', "[ab].txt", "é/ü.txt" }) do
    to(p)
    press("<Space>")
  end
  eq({}, notes)
  eq("a\nc", sh({ "show", ":no nl.txt" }))
  eq("a\r\nc\r\n", sh({ "show", ":cr.txt" }))
  local f = files()
  eq("unstaged", f["a.txt"], "[ab].txt is not a glob")
  f["a.txt"] = nil
  for p, state in pairs(f) do
    eq("staged", state, p)
  end
end)

test("added, deleted, untracked, renamed, binary, empty and mode changes", function()
  repo({ ["del.txt"] = "x\n", ["ren.txt"] = numbered(20), ["bin"] = "a\0b", ["mode.sh"] = "x\n", ["k.txt"] = "k\n" })
  vim.uv.fs_unlink(root .. "/del.txt")
  sh({ "mv", "ren.txt", "new name.txt" })
  put("bin", "a\0c")
  put("empty", "")
  put("un.txt", "hello\n")
  vim.uv.fs_chmod(root .. "/mode.sh", 493)
  open()
  local text = table.concat(vim.api.nvim_buf_get_lines(ui._state().buf_main, 0, -1, false), "\n")
  for _, want in ipairs({ "del.txt (deleted)", "Binary file", "Empty file", "un.txt (untracked)", "Mode changed 100644 → 100755" }) do
    assert(text:find(want, 1, true), want .. " missing in\n" .. text)
  end
  to_tree("new name.txt")
  to("ren.txt → new name.txt")
  for _, n in ipairs({ "del.txt", "bin", "empty", "un.txt", "mode.sh" }) do
    to_tree(" " .. n)
    press("<Space>")
  end
  eq({}, notes)
  for p, st in pairs(files()) do
    eq("staged", st, p)
  end
  to_tree("new name.txt")
  press("<Space>")
  local f = files()
  eq("unstaged", f["ren.txt"])
  eq("unstaged", f["new name.txt"])
  to_tree(" un.txt")
  press("<Space>")
  eq("unstaged", files()["un.txt"])
end)

test("directories fold when fully staged and unfold again", function()
  repo({ ["src/a/x.lua"] = "1\n", ["src/a/y.lua"] = "1\n", ["src/b.lua"] = "1\n" })
  put("src/a/x.lua", "2\n")
  put("src/a/y.lua", "2\n")
  put("src/b.lua", "2\n")
  local s = open()
  eq({ " ▼ /", "   ▼ src", "     ▼ a", "        M x.lua", "        M y.lua", "      M b.lua" }, tree())
  to_tree("x.lua")
  press("<Space>")
  eq({ " ▼ /", "   ▼ src", "     ▼ a", "       M  x.lua", "        M y.lua", "      M b.lua" }, tree())
  to_tree("y.lua")
  press("<Space>")
  eq({ " ▼ /", "   ▼ src", "     ▶ a", "      M b.lua" }, tree())
  local ns = vim.api.nvim_get_namespaces()["evil-twin"]
  local function colours(lnum)
    local out = {}
    for _, m in ipairs(vim.api.nvim_buf_get_extmarks(s.buf_tree, ns, { lnum - 1, 0 }, { lnum - 1, -1 }, { details = true })) do
      out[#out + 1] = m[4].hl_group
    end
    return out
  end
  eq({ "EvilTwinPartial" }, colours(2))
  eq({ "EvilTwinStaged" }, colours(3))
  eq({ "EvilTwinStaged", "EvilTwinStatDel" }, colours(4), "letters only, plain name")
  press("l")
  eq(6, #tree(), "opened by hand")
  press("R")
  eq(6, #tree(), "and kept open over a refresh")
  press("<Space>")
  eq({ ["src/a/x.lua"] = "unstaged", ["src/a/y.lua"] = "unstaged", ["src/b.lua"] = "unstaged" }, files())
  to_tree("src")
  press("<Space>")
  eq({ " ▼ /", "   ▶ src" }, tree())
  put("src/a/x.lua", "3\n")
  press("R")
  assert(#tree() > 2, "unfolds on new unstaged work")
  -- The root row stages and unstages everything, and never folds.
  to_tree("▼ /")
  press("<Space>")
  eq({ ["src/a/x.lua"] = "staged", ["src/a/y.lua"] = "staged", ["src/b.lua"] = "staged" }, files())
  eq({ " ▼ /", "   ▶ src" }, tree())
  press("h")
  eq({ " ▼ /", "   ▶ src" }, tree())
  press("L")
  press("H")
  eq({ " ▼ /", "   ▶ src" }, tree())
end)

test("the sidebar drives the diff and J K [ ] move", function()
  repo({ ["a.txt"] = numbered(60), ["b.txt"] = "x\n" })
  put("a.txt", numbered(60, { [5] = "A", [50] = "B" }))
  put("b.txt", "y\n")
  local s = open()
  to_tree("b.txt")
  eq("b.txt", s.current)
  press("[")
  eq("a.txt", s.current)
  vim.api.nvim_set_current_win(s.win_main)
  press("gg")
  press("J")
  eq("line 5", vim.api.nvim_get_current_line())
  press("J")
  eq("line 50", vim.api.nvim_get_current_line())
  press("J")
  eq("b.txt", s.current)
  assert(tree()[vim.api.nvim_win_get_cursor(s.win_tree)[1]]:find("b.txt"), "sidebar follows")
  press("K")
  eq("line 50", vim.api.nvim_get_current_line())
end)

test("opening a file shows only that file, the root row shows all", function()
  repo({ ["a.txt"] = numbered(60), ["b.txt"] = "x\n", ["c.txt"] = "x\n" })
  put("a.txt", numbered(60, { [5] = "FIVE", [50] = "FIFTY" }))
  put("b.txt", "BEE\n")
  put("c.txt", "SEA\n")
  local s = open()
  local function shown()
    local out = {}
    for _, h in ipairs(s.view.heads) do
      out[#out + 1] = h.sec.path .. (h.sec.staged and " staged" or "")
    end
    return out
  end
  eq({ "a.txt", "b.txt", "c.txt" }, shown())
  to_tree("a.txt")
  press("l")
  eq(s.win_main, vim.api.nvim_get_current_win())
  eq({ "a.txt" }, shown())
  press("J")
  press("J")
  press("J")
  eq("a.txt", s.current, "hunk keys stay in the file")
  press("<Space>")
  eq({ "a.txt", "a.txt staged" }, shown())
  press("M")
  eq({ "a.txt staged" }, shown(), "still there once fully staged")
  press("]")
  eq({ "b.txt" }, shown())
  to_tree("c.txt")
  eq({ "c.txt" }, shown(), "the sidebar switches file")
  press("R")
  eq({ "c.txt" }, shown(), "kept over a refresh")
  put("c.txt", "x\n")
  press("R")
  eq({ "b.txt" }, shown(), "all files again when it has no changes left")
  put("c.txt", "SEA\n")
  press("R")
  to_tree("c.txt")
  press("l")
  press("<Esc>")
  press("t")
  to_tree("/")
  press("l")
  eq({ "b.txt", "c.txt" }, shown())
  eq(s.win_main, vim.api.nvim_get_current_win())
  eq(1, vim.api.nvim_win_get_cursor(0)[1])
end)

test("sidebar, split and full-file toggles", function()
  repo({ ["a.txt"] = numbered(60) })
  put("a.txt", numbered(60, { [5] = "A\nA2", [50] = "B" }))
  local s = open()
  press("f")
  eq(nil, s.win_tree)
  eq(1, #vim.api.nvim_tabpage_list_wins(s.tab))
  press("f")
  eq(2, #vim.api.nvim_tabpage_list_wins(s.tab))
  press("s")
  eq(3, #vim.api.nvim_tabpage_list_wins(s.tab))
  eq(vim.api.nvim_buf_line_count(s.buf_main), vim.api.nvim_buf_line_count(s.buf_old))
  to("line 6")
  press("F")
  eq("line 6", vim.api.nvim_get_current_line(), "cursor stays put")
  eq(1 + 61, vim.api.nvim_buf_line_count(s.buf_main))
  eq("line 60", vim.api.nvim_buf_get_lines(s.buf_old, -2, -1, false)[1])
  to("B")
  press("<Space>")
  eq("partial", s.files[1].state, "hunks can be staged in full-file view")
  press("s")
  eq(2, #vim.api.nvim_tabpage_list_wins(s.tab))
  press("F")
  press("f")
  press("<Tab>")
  eq(s.win_tree, vim.api.nvim_get_current_win(), "tab brings the sidebar back")
  vim.api.nvim_win_close(s.win_tree, true)
  settle()
  press("f")
  assert(vim.api.nvim_win_is_valid(s.win_tree))
end)

test("escape goes to the sidebar, h is plain Vim", function()
  repo({ ["a.txt"] = "x\n" })
  put("a.txt", "yes\n")
  local s = open()
  to("yes")
  press("$")
  press("<Esc>")
  eq(s.win_tree, vim.api.nvim_get_current_win())
  press("l")
  eq(s.win_main, vim.api.nvim_get_current_win())
  to("yes")
  press("h")
  eq(s.win_main, vim.api.nvim_get_current_win())
  press(";")
  eq(s.win_tree, vim.api.nvim_get_current_win(), "; goes to the sidebar")
  press(";")
  eq(s.win_main, vim.api.nvim_get_current_win(), "; goes back to the diff")
  press("V")
  press("<Esc>")
  eq(s.win_main, vim.api.nvim_get_current_win(), "first escape only ends the selection")
  press("f")
  press("<Esc>")
  eq(s.win_tree, vim.api.nvim_get_current_win(), "brings a hidden sidebar back")
end)

test("open the source, edit, come back", function()
  repo({ ["a.txt"] = numbered(60) })
  put("a.txt", "top\n" .. numbered(60, { [40] = "FORTY" }))
  local s = open()
  to("FORTY")
  press("<CR>")
  eq(root .. "/a.txt", vim.api.nvim_buf_get_name(0))
  eq("FORTY", vim.api.nvim_get_current_line())
  vim.api.nvim_set_current_line("FORTY-ONE")
  vim.cmd("silent write")
  twin.toggle()
  settle()
  eq(s.tab, vim.api.nvim_get_current_tabpage())
  eq("FORTY-ONE", vim.api.nvim_get_current_line(), "same place, fresh diff")
  -- A staged line is found again below unstaged insertions.
  sh({ "add", "-A" })
  put("a.txt", "a\nb\nc\n" .. get("a.txt"))
  press("R")
  to_tree("a.txt")
  to("FORTY-ONE")
  press("o")
  vim.cmd("silent edit!")
  eq(44, vim.api.nvim_win_get_cursor(0)[1])
end)

test("commit, empty message and failing hook", function()
  repo({ ["a.txt"] = "x\n" })
  put("a.txt", "y\n")
  local s = open()
  press("c")
  eq("Nothing is staged yet", notes[#notes])
  press("M")
  press("c")
  press("<C-s>")
  eq("The commit message is empty", notes[#notes])
  put(".git/hooks/pre-commit", "#!/bin/sh\necho one >&2\necho no way >&2\nexit 1\n")
  vim.uv.fs_chmod(root .. "/.git/hooks/pre-commit", 493)
  vim.api.nvim_buf_set_lines(0, 0, 1, false, { "Change a", "", "Body" })
  vim.cmd("write")
  vim.wait(3000, function()
    return vim.api.nvim_win_get_config(0).relative ~= ""
  end)
  assert(table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n"):find("no way"), "hook output shown")
  vim.cmd("close")
  vim.uv.fs_unlink(root .. "/.git/hooks/pre-commit")
  vim.api.nvim_set_current_win(s.win_commit)
  eq("Change a", vim.api.nvim_buf_get_lines(0, 0, 1, false)[1], "message kept")
  vim.cmd("wq")
  vim.wait(3000, function()
    return #s.files == 0
  end)
  settle()
  eq({}, s.files)
  eq("Change a\n\nBody\n\n", sh({ "log", "-1", "--format=%B" }))
end)

test("push the current branch", function()
  repo({ ["a.txt"] = "x\n" })
  local function push()
    local n = #notes
    press("P")
    vim.wait(5000, function()
      return not ui._state().pushing
    end, 5)
    eq("Pushing…", notes[n + 1])
    return notes[n + 2]
  end
  local function float_text()
    assert(vim.api.nvim_win_get_config(0).relative ~= "", "error shown")
    local text = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
    vim.cmd("close")
    return text
  end
  sh({ "checkout", "-qb", "feature/x" })
  put("a.txt", "y\n")
  open()
  push()
  assert(float_text():find("origin", 1, true), "missing remote reported")
  local remote = root .. "-remote.git"
  sh({ "init", "-q", "--bare", remote })
  sh({ "remote", "add", "origin", remote })
  eq("Pushed feature/x to origin", push())
  eq("feature/x\n", sh({ "--git-dir", remote, "for-each-ref", "--format=%(refname:short)" }), "only this branch")
  eq(sh({ "rev-parse", "HEAD" }), sh({ "--git-dir", remote, "rev-parse", "feature/x" }))
  eq("Nothing to push: origin already has feature/x", push())
  sh({ "remote", "rename", "origin", "solo" })
  eq("Nothing to push: solo already has feature/x", push(), "the only remote")
  sh({ "remote", "rename", "solo", "origin" })
  for _, name in ipairs({ "tracked", "default", "own" }) do
    sh({ "init", "-q", "--bare", root .. "-" .. name .. ".git" })
    sh({ "remote", "add", name, root .. "-" .. name .. ".git" })
  end
  eq("Nothing to push: origin already has feature/x", push(), "origin among several")
  sh({ "config", "branch.feature/x.remote", "." })
  eq("Nothing to push: origin already has feature/x", push(), "tracks a local branch")
  sh({ "config", "branch.feature/x.remote", "tracked" })
  sh({ "config", "branch.feature/x.merge", "refs/heads/main" })
  eq("Pushed feature/x to tracked", push())
  eq("feature/x\n", sh({ "--git-dir", root .. "-tracked.git", "for-each-ref", "--format=%(refname:short)" }), "keeps its name")
  sh({ "config", "remote.pushDefault", "default" })
  eq("Pushed feature/x to default", push())
  sh({ "config", "branch.feature/x.pushRemote", "own" })
  eq("Pushed feature/x to own", push())
  sh({ "commit", "-q", "--amend", "-m", "rewritten" })
  push()
  assert(float_text():find("rejected", 1, true), "never forces")
  sh({ "checkout", "-q", "--detach" })
  eq("Push failed: Not on a branch: HEAD is detached", push())
end)

test("repository without commits", function()
  repo({ ["a.txt"] = "x\n" }, { unborn = true })
  open()
  to("a.txt")
  press("<Space>")
  eq({ ["a.txt"] = "staged" }, files())
  to_tree("a.txt")
  press("M")
  eq({ ["a.txt"] = "unstaged" }, files())
  eq({}, notes)
end)

test("merge conflicts are shown", function()
  repo({ ["a.txt"] = "x\n" })
  sh({ "checkout", "-qb", "other" })
  put("a.txt", "y\n")
  sh({ "commit", "-qam", "y" })
  sh({ "checkout", "-q", "main" })
  put("a.txt", "z\n")
  sh({ "commit", "-qam", "z" })
  vim.system({ "git", "merge", "other" }, { cwd = root }):wait()
  local s = open()
  eq(true, s.files[1].conflict)
  put("a.txt", "w\n")
  press("M")
  eq({ ["a.txt"] = "staged" }, files())
end)

test("user Git settings do not break parsing", function()
  repo({ ["d/a.txt"] = numbered(20) })
  for k, v in pairs({
    ["diff.noprefix"] = "true", ["diff.mnemonicPrefix"] = "true", ["color.ui"] = "always", ["diff.context"] = "9",
    ["diff.suppressBlankEmpty"] = "true", ["diff.external"] = "false", ["status.showUntrackedFiles"] = "no",
  }) do
    sh({ "config", k, v })
  end
  put("d/a.txt", numbered(20, { [10] = "TEN" }))
  put("d/new.txt", "n\n")
  open()
  eq({ ["d/a.txt"] = "unstaged", ["d/new.txt"] = "unstaged" }, files())
  to("TEN")
  press("<Space>")
  eq(numbered(20, { [10] = "TEN" }), sh({ "show", ":d/a.txt" }))
end)

local function cursor_test()
  repo({ ["a.txt"] = "x\n" })
  put("a.txt", "y\n")
  local before = vim.o.guicursor
  local s = open()
  local function shape()
    vim.wait(80)
    return vim.o.guicursor
  end
  local function hidden()
    vim.wait(80) -- an empty guicursor comes back after a moment
    return vim.o.guicursor:find("n:EvilTwinHiddenCursor", 1, true) ~= nil
  end
  eq(false, hidden())
  press("<Tab>")
  eq(true, hidden())
  press("<Tab>")
  eq(before, shape())
  press("<Tab>")
  press("?")
  eq(false, hidden(), "visible in the help window")
  press("q")
  eq(true, hidden())
  press("f")
  eq(before, shape(), "hiding the sidebar from inside it")
  press("<Tab>")
  press("o")
  eq(before, shape(), "in the source")
  twin.toggle()
  settle()
  eq(s.win_tree, vim.api.nvim_get_current_win())
  eq(true, hidden())
  press("q")
  eq(before, shape(), "after closing")
end
test("the cursor is hidden only in the sidebar", cursor_test)
test("the same with an empty guicursor", function()
  local before = vim.o.guicursor
  vim.o.guicursor = ""
  local ok, err = pcall(cursor_test)
  vim.o.guicursor = before
  assert(ok, err)
end)

test("colours follow the colour scheme, also when it changes", function()
  repo({ ["a.txt"] = "x\n" })
  put("a.txt", "y\n")
  vim.o.termguicolors = true
  local function bg(name)
    return vim.api.nvim_get_hl(0, { name = name, link = false }).bg
  end
  vim.cmd.colorscheme("habamax")
  open()
  eq(bg("Normal"), bg("EvilTwinNormal"))
  local first = bg("EvilTwinAdd")
  vim.cmd.colorscheme("morning")
  eq(bg("Normal"), bg("EvilTwinNormal"))
  assert(first ~= bg("EvilTwinAdd"), "added lines follow too")
  vim.api.nvim_set_hl(0, "Normal", { fg = 0xffffff })
  twin.close()
  open()
  eq(nil, bg("EvilTwinNormal"), "a transparent background stays transparent")
  vim.cmd.colorscheme("default")
  vim.o.termguicolors = false
end)

test("closing restores the tabline and leaves nothing behind", function()
  repo({ ["a.txt"] = "x\n" })
  vim.o.showtabline = 1
  local tabs = #vim.api.nvim_list_tabpages()
  open()
  eq(0, vim.o.showtabline)
  press("q")
  eq(nil, ui._state())
  eq(1, vim.o.showtabline)
  eq(tabs, #vim.api.nvim_list_tabpages())
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    assert(not vim.api.nvim_buf_get_name(b):find("^eviltwin://"), "buffer left")
  end
end)

local failed = 0
-- "2/4" runs the second of four groups, anything else filters by name.
local part, of = (arg[1] or ""):match("^(%d+)/(%d+)$")
for i, t in ipairs(tests) do
  local run
  if part then
    run = i % tonumber(of) == tonumber(part) % tonumber(of)
  else
    run = not arg[1] or t[1]:find(arg[1], 1, true)
  end
  if run then
    notes = {}
    vim.v.errmsg = ""
    local ok, err = xpcall(t[2], debug.traceback)
    pcall(twin.close)
    vim.cmd("silent! tabonly! | silent! only! | enew!")
    if ok and vim.v.errmsg ~= "" then
      ok, err = false, vim.v.errmsg
    end
    io.write((ok and "ok    " or "FAIL  ") .. t[1] .. "\n")
    if not ok then
      failed = failed + 1
      io.write(err .. "\n")
    end
  end
end
io.write(failed == 0 and "all passed\n" or failed .. " failed\n")
os.exit(failed == 0 and 0 or 1)
