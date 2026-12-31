local config = require("evil-twin.config")
local git = require("evil-twin.git")
local highlights = require("evil-twin.highlights")
local rowlib = require("evil-twin.rows")
local syntax = require("evil-twin.syntax")
local treelib = require("evil-twin.tree")

local api = vim.api
local M = {}

local NS = api.nvim_create_namespace("evil-twin")
local NS_SYN = api.nvim_create_namespace("evil-twin-syntax")
local NS_CUR = api.nvim_create_namespace("evil-twin-cursor")
local GROUP = "EvilTwin"

---The open viewer, or nil. There is one at a time.
local S

local function valid(win)
  return win and api.nvim_win_is_valid(win)
end

local function alive(s)
  return s and s == S and api.nvim_tabpage_is_valid(s.tab)
end

local function notify(msg, level)
  vim.notify(msg, level or vim.log.levels.INFO, { title = "Evil Twin" })
end

local function float(title, lines, ft)
  local buf = api.nvim_create_buf(false, true)
  api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].modifiable = false
  vim.bo[buf].filetype = ft or ""
  local width = 20
  for _, l in ipairs(lines) do
    width = math.max(width, api.nvim_strwidth(l) + 2)
  end
  width = math.min(width, vim.o.columns - 6)
  local height = math.max(1, math.min(#lines, vim.o.lines - 6))
  local win = api.nvim_open_win(buf, true, {
    relative = "editor", style = "minimal", border = "rounded", title = " " .. title .. " ",
    width = width, height = height,
    row = math.floor((vim.o.lines - height) / 2) - 1, col = math.floor((vim.o.columns - width) / 2),
  })
  for _, k in ipairs({ "q", "<Esc>", "?" }) do
    vim.keymap.set("n", k, "<Cmd>close<CR>", { buffer = buf, nowait = true })
  end
  return win
end

local function fail(title, msg)
  local lines = vim.split(vim.trim(msg:gsub("\r", "")), "\n", { plain = true })
  if #lines == 1 then
    notify(title .. ": " .. lines[1], vim.log.levels.ERROR)
  else
    float(title, lines)
  end
end

--------------------------------------------------------------------- lookups

local function diff_wins()
  local out = {}
  for _, w in ipairs({ S.win_old or false, S.win_main }) do
    if valid(w) then
      out[#out + 1] = w
    end
  end
  return out
end

local function cursor_row()
  return S.view.rows[api.nvim_win_get_cursor(S.win_main)[1]]
end

local function diff_focused()
  local w = api.nvim_get_current_win()
  return w == S.win_main or w == S.win_old
end

local function tree_row()
  return valid(S.win_tree) and S.tree_rows[api.nvim_win_get_cursor(S.win_tree)[1]] or nil
end

------------------------------------------------------------------ statuscolumn

local RAIL = { [" "] = "Rail", ["+"] = "RailAdd", ["-"] = "RailDel", ["\\"] = "Rail" }
local NUM = { [" "] = "Num", ["+"] = "NumAdd", ["-"] = "NumDel", ["\\"] = "Num" }
local LINE = { ["+"] = "EvilTwinAdd", ["-"] = "EvilTwinDel" }
local LINE_CURSOR = { ["+"] = "EvilTwinAddCursor", ["-"] = "EvilTwinDelCursor" }

local STATUSCOLUMN = "%!v:lua.require'evil-twin.ui'.statuscolumn()"

local function esc(s)
  return (s:gsub("%%", "%%%%"))
end

---Split `text` so the first `width` cells go to the gutter. Returns the gutter
---part, padded, and how many bytes of the text it covers.
local function lead(text, width)
  local part = vim.fn.strcharpart(text, 0, width)
  while api.nvim_strwidth(part) > width do
    part = vim.fn.strcharpart(part, 0, vim.fn.strchars(part) - 1)
  end
  return part .. (" "):rep(width - api.nvim_strwidth(part)), #part
end

function M.statuscolumn()
  if not S or not S.gutter or vim.v.virtnum ~= 0 then
    return ""
  end
  local g = S.gutter[api.nvim_win_get_buf(vim.g.statusline_winid)]
  local e = g and g[vim.v.lnum]
  if not e then
    return ""
  end
  return (e.id and e.id == S.active) and e.on or e.off
end

------------------------------------------------------------------- rendering

---Text, gutter and decorations of one row in one buffer.
---side: "both" (unified), "old" or "new".
local function draw(row, side, w)
  local gw = side == "both" and 2 * w + 6 or w + 4
  local first = side ~= "new"
  local out = { text = "", conceal = 0 }

  local function gutter(rail, rest)
    local function make(r)
      return "%#EvilTwin" .. r .. "#▌" .. rest
    end
    out.off, out.on = make(rail), make(rail .. "Active")
  end

  if row.kind == "rule" then
    out.off = "%#EvilTwinRule#" .. ("─"):rep(gw)
    out.rule, out.hl = true, "EvilTwinRule"
  elseif row.kind == "file" then
    local sec = row.sec
    out.hl = "EvilTwinFile"
    out.off = "%#EvilTwinFile#" .. (" "):rep(gw)
    if first then
      local name = sec.orig and (sec.orig .. " → " .. sec.path) or sec.path
      name = name:gsub("%c", "?")
      local label = ({ ["?"] = "untracked", A = "new", D = "deleted", U = "conflict", T = "type changed" })[sec.status]
      out.text = name .. (label and (" (" .. label .. ")") or "")
      out.marks = { { #name, #out.text, "EvilTwinFileMuted" } }
      if sec.staged then
        table.insert(out.marks, { 0, #name, "EvilTwinFileStaged" })
      end
      local g, n = lead(out.text, gw - 1)
      -- The gutter shows the start of the name, so it needs the same colours.
      local cut = math.min(#name, #g)
      out.off = ("%%#EvilTwinFile%s# %s%%#EvilTwinFileMuted#%s"):format(
        sec.staged and "Staged" or "", esc(g:sub(1, cut)), esc(g:sub(cut + 1)))
      out.conceal = n
    end
    if side ~= "old" then
      out.right = {
        { "+" .. sec.add, "EvilTwinStatAdd" }, { " " }, { "-" .. sec.del, "EvilTwinStatDel" },
        { " " },
      }
    end
  elseif row.kind ~= "line" then
    out.hl, out.hl_cursor = "EvilTwinHunk", "EvilTwinHunkCursor"
    local g = (" "):rep(gw - 1)
    if first then
      out.text = row.text:gsub("%c", " ")
      g, out.conceal = lead(out.text, gw - 1)
    end
    gutter("Rail", "%#EvilTwinHunk#" .. esc(g))
  else
    local function num(item)
      return item and item.n and ("%" .. w .. "d"):format(item.n) or (" "):rep(w)
    end
    if side == "both" then
      local item = row.new or row.old
      local t = item.t
      out.text, out.item = item.text, item
      out.item_side = row.new and "new" or "old"
      gutter(RAIL[t], ("%%#EvilTwin%s#%s %s %s  "):format(NUM[t], num(row.old), num(row.new), t == "\\" and " " or t))
    else
      local item = row[side]
      if item then
        out.text, out.item, out.item_side = item.text, item, side
        gutter(RAIL[item.t], ("%%#EvilTwin%s#%s %s "):format(NUM[item.t], num(item), item.t == "\\" and " " or item.t))
      else
        gutter("Rail", "%#EvilTwinNum#" .. (" "):rep(gw - 1))
        out.hl = "EvilTwinFiller"
      end
    end
    if out.item then
      out.hl, out.hl_cursor = LINE[out.item.t], LINE_CURSOR[out.item.t]
      if out.item.t == "\\" then
        out.marks = { { 0, #out.text, "EvilTwinMuted" } }
      end
    end
  end
  out.on = out.on or out.off
  return out
end

---Colour a whole row. Not line_hl_group: that is drawn over word highlights.
local function fill(buf, ns, lnum, group, priority)
  api.nvim_buf_set_extmark(buf, ns, lnum - 1, 0, {
    end_row = lnum, end_col = 0, hl_group = group, hl_eol = true, priority = priority, strict = false,
  })
end

local function set_lines(buf, lines)
  vim.bo[buf].modifiable = true
  api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.bo[buf].modified = false
end

local function paint(buf, side)
  local view, lines, cells = S.view, {}, {}
  for i, row in ipairs(view.rows) do
    local d = draw(row, side, view.num_width)
    d.id = row.id
    cells[i], lines[i] = d, d.text
  end
  if #lines == 0 then
    lines = { "", #S.files == 0 and "  Nothing to review: the working tree is clean."
      or "  Everything is staged. Select a file in the sidebar to see its changes." }
  end
  api.nvim_buf_clear_namespace(buf, NS, 0, -1)
  api.nvim_buf_clear_namespace(buf, NS_SYN, 0, -1)
  api.nvim_buf_clear_namespace(buf, NS_CUR, 0, -1)
  set_lines(buf, lines)
  for i, d in ipairs(cells) do
    if d.hl then
      fill(buf, NS, i, d.hl, 10)
    end
    if d.conceal > 0 then
      api.nvim_buf_set_extmark(buf, NS, i - 1, 0, { end_col = d.conceal, conceal = "" })
    end
    if d.rule then
      api.nvim_buf_set_extmark(buf, NS, i - 1, 0, {
        virt_text = { { ("─"):rep(vim.o.columns), "EvilTwinRule" } }, virt_text_pos = "overlay",
      })
    end
    if d.right then
      api.nvim_buf_set_extmark(buf, NS, i - 1, 0, {
        virt_text = d.right, virt_text_pos = "right_align", hl_mode = "combine",
      })
    end
    for _, m in ipairs(d.marks or {}) do
      api.nvim_buf_set_extmark(buf, NS, i - 1, m[1], { end_col = m[2], hl_group = m[3], priority = 90 })
    end
    for _, r in ipairs(d.item and d.item.words or {}) do
      api.nvim_buf_set_extmark(buf, NS, i - 1, r[1], {
        end_col = r[2], hl_group = d.item.t == "+" and "EvilTwinAddWord" or "EvilTwinDelWord", priority = 200,
      })
    end
  end
  S.gutter[buf], S.cells[buf] = cells, cells
end

------------------------------------------------------------------ highlighting

---async: treesitter spans for one side of a section, cached by content.
local function spans_for(s, sec, side)
  local key = sec[side .. "_sha"]
  if side == "new" and not sec.staged then
    local st = vim.uv.fs_lstat(s.root .. "/" .. sec.path)
    key = st and ("%d.%d.%d"):format(st.size, st.mtime.sec, st.mtime.nsec) or "gone"
  end
  key = sec.path .. "\0" .. tostring(key)
  local hit = s.spans[key]
  if hit == nil then
    local text = git.content(s.root, sec, side)
    hit = false
    if text and #text <= config.options.max_highlight_bytes and not text:find("\0", 1, true) then
      local spans = syntax.spans(sec.path, text)
      hit = spans and { spans = spans, lines = git.split_lines(text) } or false
    end
    s.spans[key] = hit
  end
  return hit
end

local function apply_spans(sec, side, data)
  for buf, cells in pairs(S.cells) do
    for i = sec.first_row, sec.last_row do
      local d = cells[i]
      local item = d and d.item
      if item and item.n and d.item_side == side then
        local src = data.lines[item.n]
        -- Filters such as LFS can make the file differ from what Git shows.
        if src and src:gsub("\r$", "") == item.text then
          for k, sp in ipairs(data.spans[item.n] or {}) do
            local e = sp[2] == -1 and #item.text or math.min(sp[2], #item.text)
            if sp[1] < e then
              api.nvim_buf_set_extmark(buf, NS_SYN, i - 1, sp[1], {
                end_col = e, hl_group = sp[3],
                -- Later captures win, as in Neovim's own highlighter. Marks of
                -- equal priority would be drawn in no fixed order.
                priority = math.min(99 + k, 199),
              })
            end
          end
        end
      end
    end
  end
end

---Highlight the sections on screen that are still plain.
local function highlight_visible()
  if not alive(S) or not valid(S.win_main) then
    return
  end
  local s, view = S, S.view
  local top, bottom = vim.fn.line("w0", s.win_main), vim.fn.line("w$", s.win_main)
  local done = {}
  for i = top, bottom do
    local sec = view.rows[i] and view.rows[i].sec
    if sec and not done[sec] and not view.lit[sec] and #sec.hunks > 0 then
      done[sec], view.lit[sec] = true, true
      git.async(function()
        for _, side in ipairs({ "old", "new" }) do
          local data = spans_for(s, sec, side)
          if not alive(s) or s.view ~= view then
            return
          end
          if data then
            apply_spans(sec, side, data)
          end
        end
      end)
    end
  end
end

--------------------------------------------------------------------- sidebar

-- Colour alone shows what is staged; unstaged rows stay plain.
local STATE_HL = { staged = "EvilTwinStaged", partial = "EvilTwinPartial" }

local function mark_tree()
  api.nvim_buf_clear_namespace(S.buf_tree, NS_CUR, 0, -1)
  if not valid(S.win_tree) then
    return
  end
  local lnum = api.nvim_win_get_cursor(S.win_tree)[1]
  if S.tree_rows[lnum] then
    local focused = api.nvim_get_current_win() == S.win_tree
    fill(S.buf_tree, NS_CUR, lnum, focused and "EvilTwinSelected" or "EvilTwinSelectedInactive", 10)
  end
end

---Row showing `path`, or the closest folded directory above it.
local function tree_line(path)
  local best
  for i, r in ipairs(S.tree_rows) do
    if r.file and r.file.path == path then
      return i
    end
    if r.dir and r.closed and vim.startswith(path, r.dir.path .. "/") then
      best = i
    end
  end
  return best
end

local function select_tree(path)
  if not valid(S.win_tree) then
    return
  end
  local l = path and tree_line(path)
  if l then
    api.nvim_win_set_cursor(S.win_tree, { l, 0 })
  end
  mark_tree()
end

---Redraw the sidebar. `keep` is a row to stay on: { path = } or { dir = }.
local function render_tree(keep)
  S.tree_rows = treelib.rows(S.root_node, S.folds, S.flat)
  local width = valid(S.win_tree) and api.nvim_win_get_width(S.win_tree) or config.options.sidebar.width
  local lines, marks = {}, {}
  for i, r in ipairs(S.tree_rows) do
    local node = r.file or r.dir
    local prefix = " " .. ("  "):rep(r.depth)
    local icon
    if r.file then
      -- Git's two status letters: staged, then unstaged.
      local f = r.file
      icon = f.conflict and "UU" or f.untracked and "??" or (f.x .. f.y):gsub("%.", " ")
    else
      icon = r.closed and "▶" or "▼"
    end
    local name = r.name:gsub("%c", "?")
    local room = width - api.nvim_strwidth(prefix .. icon) - 2
    if api.nvim_strwidth(name) > room and room > 1 then
      local n = vim.fn.strchars(name)
      while api.nvim_strwidth(name) > room - 1 and n > 1 do
        n = n - 1
        name = vim.fn.strcharpart(name, 0, n)
      end
      name = name .. "…"
    end
    lines[i] = prefix .. icon .. " " .. name
    local at, state = #prefix, STATE_HL[node.state]
    if r.file then
      local tracked = not (r.file.conflict or r.file.untracked)
      marks[#marks + 1] = { i, at, at + 1, tracked and "EvilTwinStaged" or "EvilTwinStatDel" }
      marks[#marks + 1] = { i, at + 1, at + 2, "EvilTwinStatDel" }
      at = at + 3
    end
    if state then
      marks[#marks + 1] = { i, at, #lines[i], state }
    end
  end
  if #lines == 0 then
    lines = { "  No changes" }
  end
  api.nvim_buf_clear_namespace(S.buf_tree, NS, 0, -1)
  set_lines(S.buf_tree, lines)
  for _, m in ipairs(marks) do
    api.nvim_buf_set_extmark(S.buf_tree, NS, m[1] - 1, m[2], { end_col = m[3], hl_group = m[4] })
  end
  if keep and keep.dir and valid(S.win_tree) then
    for i, r in ipairs(S.tree_rows) do
      if r.dir and (r.dir.path == keep.dir or vim.startswith(r.dir.path, keep.dir .. "/")) then
        api.nvim_win_set_cursor(S.win_tree, { i, 0 })
        mark_tree()
        return
      end
    end
  end
  select_tree(keep and (keep.path or keep.dir) or S.current)
end

--------------------------------------------------------------------- movement

local function status_lines()
  local staged = 0
  for _, f in ipairs(S.files) do
    staged = staged + (f.state == "staged" and 1 or 0)
  end
  if valid(S.win_tree) then
    vim.wo[S.win_tree][0].statusline = (" %s  %d/%d staged"):format(esc(S.branch or ""), staged, #S.files)
  end
  for _, w in ipairs(diff_wins()) do
    vim.wo[w][0].statusline = " " .. esc((S.current or ""):gsub("%c", "?")) .. "%=? help "
  end
end

---React to the cursor being on a new row of the diff.
local function on_row()
  if #S.view.rows == 0 then
    return
  end
  local lnum = api.nvim_win_get_cursor(S.win_main)[1]
  local row = S.view.rows[lnum]
  for buf, cells in pairs(S.cells) do
    api.nvim_buf_clear_namespace(buf, NS_CUR, 0, -1)
    local d = cells[lnum]
    if d and row.kind ~= "rule" and row.kind ~= "file" then
      local group = d.hl_cursor or (d.item and "EvilTwinCtxCursor") or d.hl
      if group then
        fill(buf, NS_CUR, lnum, group, 20)
      end
    end
  end
  if S.active ~= row.id then
    S.active = row.id
    for _, w in ipairs(diff_wins()) do
      -- Setting the option again queues a normal redraw of the window. Do not
      -- use nvim__redraw here: it repaints at once and crashed Neovim 0.12
      -- when windows had just been opened or closed.
      api.nvim_set_option_value("statuscolumn", STATUSCOLUMN, { scope = "local", win = w })
    end
  end
  if S.current ~= row.sec.path then
    S.current = row.sec.path
    status_lines()
  end
end

---Move the diff to a row. top: put it on the first screen line.
local function goto_row(lnum, opts)
  opts = opts or {}
  lnum = math.max(1, math.min(lnum, math.max(1, #S.view.rows)))
  for _, w in ipairs(diff_wins()) do
    api.nvim_win_call(w, function()
      local v = { lnum = lnum, col = opts.col or 0, leftcol = 0 }
      local top, bottom = vim.fn.line("w0"), vim.fn.line("w0") + api.nvim_win_get_height(w) - 1
      if opts.topline then
        v.topline = math.max(1, opts.topline)
      elseif opts.top then
        v.topline = lnum
      elseif lnum < top + 5 or lnum > bottom - 3 then
        v.topline = math.max(1, lnum - 8)
      end
      vim.fn.winrestview(v)
    end)
  end
  if S.win_old then
    api.nvim_win_call(S.win_main, function()
      vim.cmd("syncbind")
    end)
  end
  on_row()
  highlight_visible()
end

---Put both panes on the same rows. A resize can scroll one of them alone,
---and scrollbind would then keep that offset.
local function align()
  if not valid(S.win_old) or not valid(S.win_main) then
    return
  end
  local from, to = S.win_main, S.win_old
  if api.nvim_get_current_win() == to then
    from, to = to, from
  end
  local view = api.nvim_win_call(from, vim.fn.winsaveview)
  local other = api.nvim_win_call(to, vim.fn.winsaveview)
  if view.topline ~= other.topline then
    api.nvim_win_call(to, function()
      vim.fn.winrestview({ topline = view.topline, lnum = view.lnum, col = 0 })
    end)
    api.nvim_win_call(from, function()
      vim.cmd("syncbind")
    end)
  end
end

local function goto_file(path, opts)
  for _, h in ipairs(S.view.heads) do
    if h.sec.path == path then
      goto_row(h.row, opts or { top = true })
      return true
    end
  end
end

local function step_hunk(dir)
  local lnum = api.nvim_win_get_cursor(S.win_main)[1]
  local list = S.view.targets
  local from, to = 1, #list
  if dir < 0 then
    from, to = to, from
  end
  for i = from, to, dir do
    if (list[i].row - lnum) * dir > 0 then
      goto_row(list[i].row)
      select_tree(S.current)
      return
    end
  end
  notify(dir > 0 and "Last hunk" or "First hunk")
end

local function step_file(dir)
  local at = dir > 0 and 0 or #S.files + 1
  for i, f in ipairs(S.files) do
    if f.path == S.current then
      at = i
    end
  end
  local f = S.files[at + dir]
  if f then
    M.reveal(f.path)
    goto_file(f.path)
    select_tree(f.path)
  end
end

----------------------------------------------------------------------- render

---Where the cursor is, in terms that survive a refresh.
local function anchor()
  if not S.view or #S.view.rows == 0 or not valid(S.win_main) then
    return nil
  end
  local pos = api.nvim_win_get_cursor(S.win_main)
  local row = S.view.rows[pos[1]]
  local a = { path = row.sec.path, staged = row.sec.staged, kind = row.kind, lnum = pos[1], col = pos[2] }
  a.offset = pos[1] - vim.fn.line("w0", S.win_main)
  for i = pos[1], #S.view.rows do
    local r = S.view.rows[i]
    if r.sec ~= row.sec then
      break
    end
    if r.kind == "line" and ((r.new and r.new.n) or (r.old and r.old.n)) then
      a.new, a.old = r.new and r.new.n, r.old and r.old.n
      break
    end
  end
  return a
end

local function find_anchor(a)
  local best, score, same_path
  for i, r in ipairs(S.view.rows) do
    if r.sec.path == a.path and r.kind ~= "rule" then
      same_path = same_path or i
      if r.sec.staged == a.staged then
        if a.kind == "file" and r.kind == "file" then
          return i
        end
        if r.kind == "line" then
          local d
          if a.new and r.new and r.new.n then
            d = math.abs(r.new.n - a.new)
          elseif a.old and r.old and r.old.n then
            d = math.abs(r.old.n - a.old) + 0.5
          end
          if d and (not score or d < score) then
            best, score = i, d
          end
        end
      end
    end
  end
  return best or same_path or a.lnum
end

---Rebuild the diff rows and put the cursor back.
---place: optional function returning the row to go to.
local function render(place)
  local a = anchor()
  local split = valid(S.win_old)
  S.view = rowlib.build(S.files, {
    split = split,
    hidden = function(sec)
      if S.only then
        return sec.path ~= S.only
      end
      return sec.staged and sec.path ~= S.revealed
    end,
    max_lines = config.options.max_lines,
    full = function(sec)
      return S.full[sec.path] and sec.old_text or nil
    end,
    forced = function(sec)
      return S.full[sec.path] or S.forced[sec.path]
    end,
  })
  S.view.lit = {}
  S.gutter, S.cells, S.active = {}, {}, nil
  paint(S.buf_main, split and "new" or "both")
  if split then
    paint(S.buf_old, "old")
  end
  if #S.view.rows == 0 then
    S.current = nil
    status_lines()
    return
  end
  local lnum = place and place()
  if lnum then
    goto_row(lnum)
  elseif a then
    lnum = find_anchor(a)
    goto_row(lnum, { topline = lnum - a.offset, col = a.col })
  else
    goto_row(1, { top = true })
  end
  status_lines()
end

---Limit the diff to one file, staged changes included, or show all files (nil).
local function show_only(path)
  if S.only ~= path then
    S.only, S.revealed = path, path
    render()
  end
end

---Staged changes are left out of the diff, except those of the file the user
---last navigated to. When the diff is limited to one file, switch to this one.
function M.reveal(path)
  if S.only then
    show_only(path)
    return
  end
  if S.revealed == path then
    return
  end
  local redraw = false
  for _, f in ipairs(S.files) do
    redraw = redraw or (f.staged and (f.path == path or f.path == S.revealed))
  end
  S.revealed = path
  if redraw then
    render()
  end
end

---async: load the full old text of sections shown in full-file view.
local function load_full(s, files)
  for _, f in ipairs(files) do
    if s.full[f.path] then
      for _, sec in ipairs({ f.unstaged or false, f.staged or false }) do
        if sec and not sec.note and not sec.whole and not sec.old_text then
          local text = git.content(s.root, sec, "old")
          sec.old_text = text and git.split_lines(text)
        end
      end
    end
  end
end

---async: reload from Git. opts.place / opts.keep choose where to land.
local function reload(s, opts)
  opts = opts or {}
  local data, err = git.load(s.root, config.options.context)
  if not alive(s) then
    return
  end
  if not data then
    fail("Git failed", err)
    return
  end
  if data.signature == s.signature and not opts.force then
    return
  end
  -- Remember a sidebar directory row before the rows are replaced.
  local keep = opts.keep
  local tr = s.tree_rows and tree_row()
  if not keep and tr and tr.dir then
    keep = { dir = tr.dir.path }
  end
  local root = treelib.build(data.files)
  local files = treelib.ordered(root)
  load_full(s, files)
  if not alive(s) then
    return
  end
  s.files = files
  local only = s.only
  s.only = nil -- back to all files when this one has no changes left
  for _, f in ipairs(files) do
    if f.path == only then
      s.only = only
    end
  end
  s.signature, s.branch, s.root_node = data.signature, data.branch, root
  s.folds = treelib.update_folds(s.folds, root)
  render(opts.place)
  render_tree(keep)
end

---Reload; calls made while one is running are folded into one more run.
local function refresh(opts)
  local s = S
  if not alive(s) then
    return
  end
  if s.loading then
    s.again = true
    return
  end
  s.loading = true
  git.async(function()
    local ok, err = xpcall(reload, debug.traceback, s, opts)
    s.loading = false
    if not ok then
      error(err, 0)
    end
    if s.again then
      s.again = false
      refresh()
    end
  end)
end

---------------------------------------------------------------------- actions

---Run a Git write, report its error and reload.
local function write(title, fn, opts)
  local s = S
  if s.writing or s.loading then
    return -- the screen is about to change; acting on it now could hit the wrong hunk
  end
  s.writing = true
  git.async(function()
    local ok, res = xpcall(fn, debug.traceback)
    s.writing = false
    if not alive(s) then
      return
    end
    if not ok then
      error(res, 0)
    end
    if res.code ~= 0 then
      fail(title, git.message(res))
    end
    refresh(vim.tbl_extend("force", { force = true }, res.code == 0 and opts or {}))
  end)
end

local function find_file(path)
  for i, f in ipairs(S.files) do
    if f.path == path then
      return f, i
    end
  end
end

---Stage the files, or unstage them when all are fully staged.
local function toggle_files(files, opts)
  local all = true
  for _, f in ipairs(files) do
    all = all and f.state == "staged"
  end
  local root = S.root
  write(all and "Unstage failed" or "Stage failed", function()
    return (all and git.unstage or git.stage)(root, files)
  end, opts)
end

local function next_unstaged(after)
  for i = after, #S.files do
    if S.files[i].unstaged then
      for _, h in ipairs(S.view.heads) do
        if h.sec == S.files[i].unstaged then
          for _, t in ipairs(S.view.targets) do
            if t.sec == h.sec then
              return t.row
            end
          end
          return h.row
        end
      end
    end
  end
end

---Land on the hunk that took the place of the one just staged or unstaged,
---then on the next file with work left. `at` is where to look for that when the
---file itself is gone from the list.
local function place_after(path, staged, index, at)
  return function()
    local last
    local n = 0
    for _, t in ipairs(S.view.targets) do
      if t.sec.path == path and t.sec.staged == staged then
        n, last = n + 1, t.row
        if n == index then
          return t.row
        end
      end
    end
    if last then
      return last
    end
    local _, i = find_file(path)
    if not staged then
      return next_unstaged(i and i + 1 or at or 1) or next_unstaged(1)
    end
  end
end

local function stage_in_diff(whole)
  local row = cursor_row()
  if not row then
    return
  end
  local sec, hunk = row.sec, row.hunk
  local file = find_file(sec.path)
  if not whole and not hunk and row.kind ~= "file" and row.kind ~= "note" then
    notify("No hunk under the cursor")
    return
  end
  if whole then
    if file.state ~= "staged" then
      S.revealed = nil
    end
    toggle_files({ file }, { place = place_after(sec.path, false, 1) })
    return
  end
  if not sec.staged then
    S.revealed = nil -- what was just staged leaves the view
  end
  local root = S.root
  local title = sec.staged and "Unstage failed" or "Stage failed"
  if not hunk or sec.whole then
    write(title, function()
      return (sec.staged and git.unstage or git.stage)(root, { file })
    end, { place = place_after(sec.path, sec.staged, 1) })
    return
  end
  local index = 1
  for i, h in ipairs(sec.hunks) do
    index = h == hunk and i or index
  end
  write(title, function()
    return git.toggle_hunk(root, sec, hunk)
  end, { place = place_after(sec.path, sec.staged, index) })
end

local function stage_in_tree()
  local r = tree_row()
  if r and r.dir then
    toggle_files(r.dir.all, { keep = { dir = r.dir.path } })
  elseif r then
    toggle_files({ r.file }, { keep = { path = r.file.path } })
  end
end

---Ask, then run a discard. Open buffers of the repository are read again.
local function discard(question, fn, opts)
  if S.writing or S.loading then
    return
  end
  if vim.fn.confirm(question .. "\nThis cannot be undone.", "&Yes\n&No", 2, "Warning") ~= 1 then
    return
  end
  local root = S.root
  write("Discard failed", function()
    local res = fn()
    for _, b in ipairs(api.nvim_list_bufs()) do
      if api.nvim_buf_is_loaded(b) and vim.startswith(api.nvim_buf_get_name(b), root .. "/") then
        vim.cmd("silent! checktime " .. b)
      end
    end
    return res
  end, opts)
end

---Discard the unstaged changes of files, skipping those where that is impossible.
local function discard_files(files, name, opts)
  local todo, new, skipped, why = {}, 0, 0, nil
  for _, f in ipairs(files) do
    local blocker = git.discard_blocker(f)
    if not blocker then
      todo[#todo + 1] = f
      new = new + (f.untracked and 1 or 0)
    elseif f.unstaged or #files == 1 then
      skipped, why = skipped + 1, f.path .. " " .. blocker
    end
  end
  if #todo == 0 then
    notify(why or "Nothing unstaged to discard")
    return
  end
  local question
  if #files == 1 then
    question = (new == 1 and "Delete the new file %s?" or "Discard all unstaged changes in %s?"):format(name)
  else
    question = ("Discard unstaged changes in %s? Files: %d"):format(name, #todo)
    if new > 0 then
      question = question .. (", of which %d new and will be deleted"):format(new)
    end
    if skipped > 0 then
      question = question .. (" (%d skipped)"):format(skipped)
    end
  end
  local root = S.root
  discard(question, function()
    return git.discard(root, todo)
  end, opts)
end

local function discard_in_diff(whole)
  local row = cursor_row()
  if not row then
    return
  end
  local sec, hunk = row.sec, row.hunk
  local file, at = find_file(sec.path)
  if not whole and sec.staged then
    notify("This change is staged: unstage it first")
    return
  end
  if not whole and not hunk and row.kind ~= "file" and row.kind ~= "note" then
    notify("No hunk under the cursor")
    return
  end
  if whole or not hunk or sec.whole or sec.old_mode == "120000" then
    discard_files({ file }, file.path, { place = place_after(sec.path, false, 1, at) })
    return
  end
  local index = 1
  for i, h in ipairs(sec.hunks) do
    index = h == hunk and i or index
  end
  local root = S.root
  discard(("Discard this hunk in %s?"):format(sec.path), function()
    return git.discard_hunk(root, sec, hunk)
  end, { place = place_after(sec.path, false, index, at) })
end

local function discard_in_tree()
  local r = tree_row()
  if r and r.dir then
    local name = r.dir == S.root_node and "the whole repository" or r.dir.path .. "/"
    discard_files(r.dir.all, name, { keep = { dir = r.dir.path } })
  elseif r then
    discard_files({ r.file }, r.file.path, { keep = { path = r.file.path } })
  end
end

---Line in the working tree for a row; a removed line gives the next one left.
local function source_line(row)
  local rows, at = S.view.rows, api.nvim_win_get_cursor(S.win_main)[1]
  local line
  if row.kind == "file" then
    for _, t in ipairs(S.view.targets) do
      if t.sec == row.sec then
        at = t.row
        break
      end
    end
  end
  for i = at, row.sec.last_row do
    if rows[i].new and rows[i].new.n then
      line = rows[i].new.n
      break
    end
  end
  if not line then
    for i = at, row.sec.first_row, -1 do
      if rows[i].new and rows[i].new.n then
        line = rows[i].new.n
        break
      end
    end
  end
  line = line or 1
  if row.sec.staged then
    -- Staged lines are numbered as in the index; shift past unstaged edits.
    local file, delta = find_file(row.sec.path), 0
    for _, h in ipairs(file.unstaged and file.unstaged.hunks or {}) do
      local first = h.old_count == 0 and h.old_start + 1 or h.old_start
      if first + h.old_count <= line then
        delta = delta + h.new_count - h.old_count
      end
    end
    line = line + delta
  end
  return line
end

local function open_source(path, line, col)
  local full = S.root .. "/" .. path
  local st = vim.uv.fs_stat(full)
  if not st then
    notify(path .. " no longer exists in the working tree", vim.log.levels.WARN)
    return
  end
  if st.type == "directory" then
    notify(path .. " is a directory", vim.log.levels.WARN)
    return
  end
  local buf = vim.fn.bufadd(full)
  vim.bo[buf].buflisted = true
  if not (S.origin and api.nvim_tabpage_is_valid(S.origin)) then
    vim.cmd("tabnew")
    S.origin = api.nvim_get_current_tabpage()
  else
    api.nvim_set_current_tabpage(S.origin)
  end
  local function usable(w)
    return api.nvim_win_get_config(w).relative == "" and vim.bo[api.nvim_win_get_buf(w)].buftype == ""
      and not vim.wo[w].winfixbuf
  end
  if not usable(0) then
    local target
    for _, w in ipairs(api.nvim_tabpage_list_wins(0)) do
      target = target or (usable(w) and w)
    end
    if target then
      api.nvim_set_current_win(target)
    else
      vim.cmd("botright vnew")
    end
  end
  vim.cmd("normal! m'")
  local ok, err = pcall(vim.cmd.buffer, { buf })
  if not ok then
    fail("Could not open the file", tostring(err))
    return
  end
  line = math.max(1, math.min(line, api.nvim_buf_line_count(0)))
  api.nvim_win_set_cursor(0, { line, col or 0 })
  vim.cmd("normal! zvzz")
end

local function open_from_diff()
  local row = cursor_row()
  if not row then
    return
  end
  if row.kind == "gap" then
    M.full_file()
  elseif row.expand then
    S.forced[row.sec.path] = true
    render()
  else
    local col = row.kind == "line" and api.nvim_win_get_cursor(0)[2] or 0
    open_source(row.sec.path, source_line(row), col)
  end
end

function M.full_file()
  local s, path = S, S.current
  if not path then
    return
  end
  if s.full[path] then
    s.full[path] = nil
    render()
    return
  end
  s.full[path] = true
  local files = s.files
  git.async(function()
    load_full(s, files)
    if alive(s) and s.files == files then
      render()
    end
  end)
end

--------------------------------------------------------------------- windows

local function set_opts(win, extra)
  local o = {
    number = false, relativenumber = false, signcolumn = "no", foldcolumn = "0", foldenable = false,
    wrap = false, list = false, spell = false, cursorline = false, cursorcolumn = false, colorcolumn = "",
    statuscolumn = "", winbar = "", winfixbuf = true, conceallevel = 2, concealcursor = "nvic",
    scrollbind = false, cursorbind = false, scrolloff = 3, sidescrolloff = 0,
  }
  for k, v in pairs(vim.tbl_extend("force", o, extra)) do
    api.nvim_set_option_value(k, v, { scope = "local", win = win })
  end
end

local function diff_opts(win, bound)
  set_opts(win, {
    statuscolumn = STATUSCOLUMN,
    winhighlight = "Normal:EvilTwinNormal,NormalNC:EvilTwinNormal,EndOfBuffer:EvilTwinPanel,WinSeparator:EvilTwinBorder,SignColumn:EvilTwinNormal",
    fillchars = "eob: ,vert: ",
    scrollbind = bound,
    cursorbind = bound,
  })
end

local function show_tree()
  S.win_tree = api.nvim_open_win(S.buf_tree, false, {
    split = "left", win = valid(S.win_old) and S.win_old or S.win_main, width = config.options.sidebar.width,
  })
  set_opts(S.win_tree, {
    winhighlight = "Normal:EvilTwinPanel,NormalNC:EvilTwinPanel,EndOfBuffer:EvilTwinPanel,WinSeparator:EvilTwinBorder",
    fillchars = "eob: ,vert:│",
    winfixwidth = true,
    conceallevel = 0,
  })
end

local function equalize()
  if valid(S.win_old) then
    local total = api.nvim_win_get_width(S.win_old) + api.nvim_win_get_width(S.win_main)
    api.nvim_win_set_width(S.win_old, math.floor(total / 2))
  end
end

local function show_old()
  S.win_old = api.nvim_open_win(S.buf_old, false, { split = "left", win = S.win_main })
  diff_opts(S.win_old, true)
  diff_opts(S.win_main, true)
end

local function hide(win)
  if valid(win) then
    S.closing = true
    api.nvim_win_close(win, true)
    S.closing = false
  end
end

function M.toggle_sidebar()
  if valid(S.win_tree) then
    if api.nvim_get_current_win() == S.win_tree then
      api.nvim_set_current_win(S.win_main)
    end
    hide(S.win_tree)
    S.win_tree = nil
  else
    show_tree()
    render_tree()
  end
  equalize()
  status_lines()
end

function M.toggle_split()
  if valid(S.win_old) then
    if api.nvim_get_current_win() == S.win_old then
      api.nvim_set_current_win(S.win_main)
    end
    hide(S.win_old)
    S.win_old = nil
    diff_opts(S.win_main, false)
  else
    show_old()
    equalize()
  end
  render()
end

local function focus_tree()
  if not valid(S.win_tree) then
    M.toggle_sidebar()
  end
  select_tree(S.current)
  api.nvim_set_current_win(S.win_tree)
end

----------------------------------------------------------------------- commit

local function open_commit(draft)
  local s = S
  if valid(s.win_commit) then
    api.nvim_set_current_win(s.win_commit)
    return
  end
  local staged = {}
  for _, f in ipairs(s.files) do
    if f.staged then
      staged[#staged + 1] = ("#   %s %s"):format(f.staged.status, f.path:gsub("%c", "?"))
    end
  end
  if #staged == 0 and not draft then
    notify("Nothing is staged yet")
    return
  end
  local function first(action)
    return config.keys("commit", action)[1] or "(unbound)"
  end
  local lines = vim.split(draft or s.draft or "", "\n", { plain = true })
  vim.list_extend(lines, {
    "",
    ("# Commit to %s: %d file%s. Lines starting with # are left out."):format(s.branch or "HEAD", #staged, #staged == 1 and "" or "s"),
    ("# %s or :w commits, %s closes and keeps the draft."):format(first("submit"), first("cancel")),
  })
  vim.list_extend(lines, staged)

  local buf = api.nvim_create_buf(false, false)
  api.nvim_buf_set_name(buf, "eviltwin://commit/" .. buf)
  api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].buftype = "acwrite"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].swapfile = false
  vim.bo[buf].modified = false
  s.win_commit = api.nvim_open_win(buf, true, { split = "below", win = -1, height = 12 })
  local win = s.win_commit
  api.nvim_set_option_value("winfixbuf", false, { scope = "local", win = win })
  vim.bo[buf].filetype = "gitcommit"

  local function message()
    local out = {}
    for _, l in ipairs(api.nvim_buf_get_lines(buf, 0, -1, false)) do
      if l:sub(1, 1) ~= "#" then
        out[#out + 1] = l
      end
    end
    return vim.trim(table.concat(out, "\n"))
  end
  local function close()
    vim.cmd("stopinsert")
    if valid(win) then
      vim.bo[buf].modified = false
      api.nvim_win_close(win, true)
    end
    if alive(s) and valid(s.win_main) and api.nvim_get_current_tabpage() == s.tab then
      api.nvim_set_current_win(s.win_main)
    end
  end
  local sent = false
  local function submit()
    if sent then
      return
    end
    local text = message()
    if text == "" then
      notify("The commit message is empty", vim.log.levels.WARN)
      return
    end
    sent = true
    s.draft = text
    vim.bo[buf].modified = false
    vim.schedule(close)
    notify("Committing…")
    git.async(function()
      local res = git.commit(s.root, text)
      if res.code == 0 then
        s.draft = nil
        notify(vim.split(vim.trim(res.stdout), "\n")[1])
      end
      if not alive(s) then
        if res.code ~= 0 then
          fail("Commit failed", git.message(res))
        end
        return
      end
      if res.code ~= 0 then
        if api.nvim_get_current_tabpage() == s.tab then
          open_commit(text)
        end
        fail("Commit failed", git.message(res))
      end
      refresh({ force = true })
    end)
  end

  api.nvim_create_autocmd("BufWriteCmd", { buffer = buf, callback = submit })
  api.nvim_create_autocmd("BufWipeout", {
    buffer = buf,
    callback = function()
      s.win_commit = nil
    end,
  })
  for _, k in ipairs(config.keys("commit", "submit")) do
    vim.keymap.set({ "n", "i" }, k, submit, { buffer = buf, desc = "Commit" })
  end
  for _, k in ipairs(config.keys("commit", "cancel")) do
    vim.keymap.set("n", k, function()
      s.draft = message()
      close()
    end, { buffer = buf, nowait = true, desc = "Close, keep the draft" })
  end
  api.nvim_win_set_cursor(win, { 1, 0 })
  if not draft and not s.draft then
    vim.cmd("startinsert")
  end
end

------------------------------------------------------------------------- push

local function push()
  local s = S
  if s.pushing then
    notify("Still pushing…")
    return
  end
  s.pushing = true
  notify("Pushing…")
  git.async(function()
    local res, branch, remote = git.push(s.root)
    s.pushing = false
    if res.code ~= 0 then
      fail("Push failed", git.message(res))
    elseif res.stderr:find("Everything up-to-date", 1, true) then
      notify(("Nothing to push: %s already has %s"):format(remote, branch))
    else
      notify(("Pushed %s to %s"):format(branch, remote))
    end
  end)
end

------------------------------------------------------------------------- keys

local actions = {
  common = {
    { "next_hunk", "Next hunk", function() step_hunk(1) end },
    { "prev_hunk", "Previous hunk", function() step_hunk(-1) end },
    { "next_file", "Next file", function() step_file(1) end },
    { "prev_file", "Previous file", function() step_file(-1) end },
    { "toggle_sidebar", "Show / hide the sidebar", function() M.toggle_sidebar() end },
    { "focus", "Switch between sidebar and diff", function()
      if diff_focused() then
        focus_tree()
      else
        api.nvim_set_current_win(S.win_main)
      end
    end },
    { "split", "Unified / side-by-side", function() M.toggle_split() end },
    { "full_file", "Full file / hunks only", function() M.full_file() end },
    { "tree_flat", "Sidebar as tree / flat list", function()
      S.flat = not S.flat
      render_tree()
    end },
    { "commit", "Commit what is staged", function() open_commit() end },
    { "push", "Push the current branch", push },
    { "refresh", "Refresh", function() refresh({ force = true }) end },
    { "help", "This help", function() M.help() end },
    { "quit", "Close Evil Twin", function() M.close() end },
  },
  diff = {
    { "stage", "Stage / unstage the hunk", function() stage_in_diff(false) end },
    { "stage_file", "Stage / unstage the whole file", function() stage_in_diff(true) end },
    { "discard", "Discard the unstaged hunk", function() discard_in_diff(false) end },
    { "discard_file", "Discard the file's unstaged changes", function() discard_in_diff(true) end },
    { "open", "Open the source at this line (expands ▸ rows)", open_from_diff },
    { "sidebar", "Back to the sidebar", focus_tree },
  },
  tree = {
    { "stage", "Stage / unstage the file or directory", stage_in_tree },
    { "discard", "Discard unstaged changes in the file or directory", discard_in_tree },
    { "open", "Show only this file, or all from / (folds directories)", function()
      local r = tree_row()
      if r and r.dir == S.root_node then
        show_only(nil)
        goto_row(1, { top = true })
        api.nvim_set_current_win(S.win_main)
      elseif r and r.dir then
        S.folds[r.dir.path].closed = not r.closed
        render_tree({ dir = r.dir.path })
      elseif r then
        show_only(r.file.path)
        goto_file(r.file.path)
        api.nvim_set_current_win(S.win_main)
      end
    end },
    { "source", "Open the source file", function()
      local r = tree_row()
      if r and r.file then
        M.reveal(r.file.path)
        goto_file(r.file.path)
        open_source(r.file.path, source_line(cursor_row()))
      end
    end },
    { "collapse", "Fold the directory / go to the parent", function()
      local r = tree_row()
      if not r then
        return
      end
      if r.dir and r.dir ~= S.root_node and not r.closed then
        S.folds[r.dir.path].closed = true
        render_tree({ dir = r.dir.path })
        return
      end
      for i = api.nvim_win_get_cursor(0)[1] - 1, 1, -1 do
        if S.tree_rows[i].dir and S.tree_rows[i].depth < r.depth then
          api.nvim_win_set_cursor(0, { i, 0 })
          return
        end
      end
    end },
    { "collapse_all", "Fold every directory", function()
      for _, f in pairs(S.folds) do
        f.closed = true
      end
      render_tree()
    end },
    { "expand_all", "Unfold every directory", function()
      for _, f in pairs(S.folds) do
        f.closed = false
      end
      render_tree()
    end },
  },
}

local function map(buf, ctx)
  for _, a in ipairs(actions[ctx]) do
    for _, k in ipairs(config.keys(ctx, a[1])) do
      vim.keymap.set("n", k, function()
        if alive(S) and S.view then
          a[3]()
        end
      end, { buffer = buf, nowait = true, silent = true, desc = a[2] })
    end
  end
end

function M.help()
  local lines = {}
  for _, ctx in ipairs({ { "common", "Everywhere" }, { "diff", "Diff" }, { "tree", "Sidebar" } }) do
    lines[#lines + 1] = ctx[2]
    for _, a in ipairs(actions[ctx[1]]) do
      local keys = table.concat(config.keys(ctx[1], a[1]), " ")
      if keys ~= "" then
        lines[#lines + 1] = ("  %-14s %s"):format(keys, a[2])
      end
    end
    lines[#lines + 1] = ""
  end
  lines[#lines + 1] = "Normal Vim motions, search and yank work as usual."
  float("Evil Twin", lines)
end

------------------------------------------------------------------- lifecycle

local function restore_tabline(s)
  if s.showtabline then
    vim.o.showtabline = s.showtabline
    s.showtabline = nil
  end
end

local function hide_tabline(s)
  if not s.showtabline then
    s.showtabline = vim.o.showtabline
    vim.o.showtabline = 0
  end
end

---Hide the cursor in the sidebar, where the selected row is already marked.
---Only in normal mode, so it still shows while typing a command or search.
local showing = false
local function hide_cursor(s, hide_it)
  if hide_it and not s.guicursor then
    s.guicursor = showing and "" or vim.o.guicursor
    showing = false
    vim.o.guicursor = (s.guicursor ~= "" and s.guicursor .. "," or "") .. "n:EvilTwinHiddenCursor"
  elseif not hide_it and s.guicursor then
    local before = s.guicursor
    s.guicursor = nil
    if before ~= "" then
      vim.o.guicursor = before
      return
    end
    -- With an empty 'guicursor' the terminal is never told to show the cursor
    -- again, so show a plain block first and empty the option once it is drawn.
    showing = true
    vim.o.guicursor = "a:block"
    vim.defer_fn(function()
      if showing then
        showing = false
        vim.o.guicursor = ""
      end
    end, 50)
  end
end

function M.close()
  local s = S
  if not s then
    return
  end
  hide_cursor(s, false)
  restore_tabline(s)
  S = nil
  pcall(api.nvim_del_augroup_by_name, GROUP)
  if api.nvim_tabpage_is_valid(s.tab) then
    if #api.nvim_list_tabpages() == 1 then
      vim.cmd("tabnew")
    end
    local here = api.nvim_get_current_tabpage() == s.tab
    vim.cmd("tabclose! " .. api.nvim_tabpage_get_number(s.tab))
    if here and s.origin and api.nvim_tabpage_is_valid(s.origin) then
      api.nvim_set_current_tabpage(s.origin)
    end
  end
  for _, b in ipairs({ s.buf_main, s.buf_old, s.buf_tree }) do
    if api.nvim_buf_is_valid(b) then
      api.nvim_buf_delete(b, { force = true })
    end
  end
end

local function on_closed(win)
  local s = S
  if not alive(s) or s.closing then
    return
  end
  if win == s.win_main then
    vim.schedule(function()
      if S == s then
        M.close()
      end
    end)
  elseif win == s.win_tree then
    s.win_tree = nil
  elseif win == s.win_old then
    s.win_old = nil
    vim.schedule(function()
      if alive(s) and valid(s.win_main) then
        diff_opts(s.win_main, false)
        render()
      end
    end)
  end
end

local function autocmds()
  local group = api.nvim_create_augroup(GROUP, { clear = true })
  local s = S
  local function au(event, opts, fn)
    api.nvim_create_autocmd(event, vim.tbl_extend("force", { group = group, callback = fn }, opts))
  end
  for _, buf in ipairs({ s.buf_main, s.buf_old }) do
    au("CursorMoved", { buffer = buf }, function()
      if alive(s) and s.view and diff_focused() then
        on_row()
        select_tree(s.current)
        highlight_visible()
      end
    end)
  end
  au("CursorMoved", { buffer = s.buf_tree }, function()
    if not alive(s) or not s.view or api.nvim_get_current_win() ~= s.win_tree then
      return
    end
    mark_tree()
    local r = tree_row()
    if r and r.file then
      local path, moved = r.file.path, r.file.path ~= s.current
      M.reveal(path)
      if moved then
        goto_file(path)
      end
    end
  end)
  au({ "WinScrolled", "WinResized" }, {}, function()
    if alive(s) and s.view and api.nvim_get_current_tabpage() == s.tab then
      align()
      highlight_visible()
    end
  end)
  au("VimResized", {}, function()
    if alive(s) and s.view and api.nvim_get_current_tabpage() == s.tab then
      equalize()
    end
  end)
  au("WinEnter", {}, function()
    hide_cursor(s, alive(s) and api.nvim_get_current_win() == s.win_tree)
    if alive(s) and s.view then
      mark_tree() -- the selected row is brighter while the sidebar has focus
    end
  end)
  au({ "WinLeave", "VimLeavePre" }, {}, function()
    hide_cursor(s, false)
  end)
  au("WinClosed", {}, function(ev)
    on_closed(tonumber(ev.match))
  end)
  au("TabEnter", {}, function()
    if alive(s) and api.nvim_get_current_tabpage() == s.tab then
      hide_tabline(s)
      refresh()
    end
  end)
  au("TabLeave", {}, function()
    if alive(s) and api.nvim_get_current_tabpage() == s.tab then
      restore_tabline(s)
    end
  end)
  au("FocusGained", {}, function()
    if alive(s) and api.nvim_get_current_tabpage() == s.tab then
      refresh()
    end
  end)
  au("BufWritePost", {}, function(ev)
    if alive(s) and vim.startswith(vim.uv.fs_realpath(ev.match) or ev.match, s.root .. "/") then
      refresh()
    end
  end)
  au("ColorScheme", {}, function()
    highlights.setup(config.options.theme)
  end)
end

local function make_buf(name)
  local buf = api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "hide"
  vim.bo[buf].modifiable = false
  vim.bo[buf].undolevels = -1
  api.nvim_buf_set_name(buf, ("eviltwin://%s/%d"):format(name, buf))
  vim.bo[buf].filetype = "eviltwin"
  return buf
end

function M.open(path)
  if vim.v.vim_did_enter == 0 then
    -- `nvim +EvilTwin`: Neovim is still arranging its own windows.
    api.nvim_create_autocmd("VimEnter", {
      once = true,
      callback = vim.schedule_wrap(function()
        M.open(path)
      end),
    })
    return
  end
  local dir = path and vim.fn.fnamemodify(vim.fn.expand(path), ":p")
  if not dir then
    local file = api.nvim_buf_get_name(0)
    dir = vim.bo.buftype == "" and file ~= "" and vim.fs.dirname(file) or vim.fn.getcwd()
  end
  if vim.fn.isdirectory(dir) == 0 then
    dir = vim.fn.filereadable(dir) == 1 and vim.fs.dirname(dir) or vim.fn.getcwd()
  end
  local root, err = git.root(dir)
  if not root then
    notify(err or "Not a Git repository", vim.log.levels.ERROR)
    return
  end
  if alive(S) and S.root == root then
    api.nvim_set_current_tabpage(S.tab)
    return
  end
  if S then
    M.close()
  end

  local opts = config.options
  highlights.setup(opts.theme)
  local origin = api.nvim_get_current_tabpage()
  vim.cmd("tabnew")
  local scratch = api.nvim_get_current_buf()
  S = {
    root = root, origin = origin, tab = api.nvim_get_current_tabpage(), win_main = api.nvim_get_current_win(),
    buf_main = make_buf("diff"), buf_old = make_buf("old"), buf_tree = make_buf("files"),
    files = {}, folds = {}, full = {}, forced = {}, spans = {}, gutter = {}, cells = {}, tree_rows = {},
    flat = opts.sidebar.flat,
  }
  hide_tabline(S)
  api.nvim_win_set_buf(S.win_main, S.buf_main)
  if api.nvim_buf_is_valid(scratch) and api.nvim_buf_get_name(scratch) == "" and not vim.bo[scratch].modified then
    api.nvim_buf_delete(scratch, {})
  end
  for _, b in ipairs({ S.buf_main, S.buf_old }) do
    map(b, "common")
    map(b, "diff")
  end
  map(S.buf_tree, "common")
  map(S.buf_tree, "tree")

  diff_opts(S.win_main, false)
  if opts.sidebar.visible then
    show_tree()
  end
  if opts.view == "split" or (opts.view == "auto" and api.nvim_win_get_width(S.win_main) >= opts.split_min_width) then
    show_old()
    equalize()
  end
  autocmds()
  refresh({ force = true })
end

function M.toggle(path)
  if alive(S) and not path then
    if api.nvim_get_current_tabpage() == S.tab then
      M.close()
    else
      api.nvim_set_current_tabpage(S.tab)
    end
    return
  end
  M.open(path)
end

---Internal state, for the tests.
function M._state()
  return S
end

return M
