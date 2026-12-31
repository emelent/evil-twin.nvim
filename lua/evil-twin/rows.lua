-- Turns diff sections into display rows, shared by the unified and split views.
local M = {}

local vdiff = vim.text and vim.text.diff or vim.diff

local function tokens(s)
  local out, pos, i = {}, {}, 1
  while i <= #s do
    local _, e = s:find("^[%w_\128-\255]+", i)
    if not e then
      _, e = s:find("^%s+", i)
    end
    e = e or i
    out[#out + 1], pos[#pos + 1] = s:sub(i, e), i - 1
    i = e + 1
  end
  pos[#pos + 1] = #s
  return out, pos
end

---Byte ranges that differ between two lines, or nil when they have too little
---in common for word highlights to help.
function M.words(old, new)
  if old == "" or new == "" or #old > 500 or #new > 500 or old == new then
    return nil
  end
  local a, pa = tokens(old)
  local b, pb = tokens(new)
  local ok, idx = pcall(vdiff, table.concat(a, "\n") .. "\n", table.concat(b, "\n") .. "\n", { result_type = "indices" })
  if not ok then
    return nil
  end
  local ra, rb, changed = {}, {}, 0
  for _, h in ipairs(idx) do
    if h[2] > 0 then
      local s, e = pa[h[1]], pa[h[1] + h[2]]
      ra[#ra + 1] = { s, e }
      changed = changed + e - s
    end
    if h[4] > 0 then
      local s, e = pb[h[3]], pb[h[3] + h[4]]
      rb[#rb + 1] = { s, e }
      changed = changed + e - s
    end
  end
  if changed > 0.7 * (#old + #new) then
    return nil
  end
  return ra, rb
end

---Split a hunk into blocks: { ctx = {old, new} } or { dels = {}, adds = {} }.
local function blocks(hunk)
  if hunk.blocks then
    return hunk.blocks
  end
  local out, cur = {}, nil
  local o = hunk.old_count == 0 and hunk.old_start + 1 or hunk.old_start
  local n = hunk.new_count == 0 and hunk.new_start + 1 or hunk.new_start
  local last
  for _, raw in ipairs(hunk.lines) do
    local t, text = raw:sub(1, 1), raw:sub(2):gsub("\r$", "")
    if t == " " then
      cur = nil
      out[#out + 1] = { ctx = { { n = o, text = text, t = " " }, { n = n, text = text, t = " " } } }
      o, n = o + 1, n + 1
    else
      if not cur and t ~= "\\" then
        cur = { dels = {}, adds = {} }
        out[#out + 1] = cur
      end
      if t == "-" then
        cur.dels[#cur.dels + 1] = { n = o, text = text, t = "-" }
        o = o + 1
      elseif t == "+" then
        cur.adds[#cur.adds + 1] = { n = n, text = text, t = "+" }
        n = n + 1
      else
        local item = { text = raw, t = "\\" }
        if last == "-" then
          cur.dels[#cur.dels + 1] = item
        elseif last == "+" then
          cur.adds[#cur.adds + 1] = item
        else
          out[#out + 1] = { ctx = { item, item } }
        end
      end
    end
    last = t
  end
  for _, b in ipairs(out) do
    if b.dels and #b.dels <= 200 then
      for i = 1, math.min(#b.dels, #b.adds) do
        local d, a = b.dels[i], b.adds[i]
        if d.t == "-" and a.t == "+" then
          d.words, a.words = M.words(d.text, a.text)
        end
      end
    end
  end
  hunk.blocks = out
  return out
end

---Build the rows of the whole stream.
---opts: split, max_lines, hidden(sec) -> bool, full(sec) -> old lines or nil, forced(sec) -> bool
function M.build(files, opts)
  local rows, targets, heads, max_num, hunk_id = {}, {}, {}, 1, 0

  local function push(row)
    rows[#rows + 1] = row
    return row
  end

  local function line(sec, hunk, id, old, new)
    max_num = math.max(max_num, old and old.n or 0, new and new.n or 0)
    push({ kind = "line", sec = sec, hunk = hunk, id = id, old = old, new = new })
  end

  local function context(sec, lines, from, to, delta)
    for i = from, to do
      local text = (lines[i] or ""):gsub("\r$", "")
      line(sec, nil, nil, { n = i, text = text, t = " " }, { n = i + delta, text = text, t = " " })
    end
  end

  local function body(sec)
    if sec.note then
      push({ kind = "note", sec = sec, text = sec.note })
      return
    end
    local count = 0
    for _, h in ipairs(sec.hunks) do
      count = count + #h.lines
    end
    if count > opts.max_lines and not opts.forced(sec) then
      push({ kind = "note", sec = sec, expand = true, text = ("▸ %d lines hidden, <CR> shows them"):format(count) })
      return
    end
    local full = opts.full(sec)
    local consumed, delta = 0, 0
    for _, h in ipairs(sec.hunks) do
      hunk_id = hunk_id + 1
      local id = hunk_id
      local first = h.old_count == 0 and h.old_start + 1 or h.old_start
      local gap = first - 1 - consumed
      if full then
        context(sec, full, consumed + 1, first - 1, delta)
      elseif gap > 0 then
        push({ kind = "gap", sec = sec, text = ("▸ %d unchanged line%s"):format(gap, gap == 1 and "" or "s") })
      end
      if not full then
        push({ kind = "hunk", sec = sec, hunk = h, id = id, text = h.header })
      end
      local target
      for _, b in ipairs(blocks(h)) do
        if b.ctx then
          line(sec, h, id, b.ctx[1], b.ctx[2])
        else
          target = target or #rows + 1
          if opts.split then
            for i = 1, math.max(#b.dels, #b.adds) do
              line(sec, h, id, b.dels[i], b.adds[i])
            end
          else
            for _, d in ipairs(b.dels) do
              line(sec, h, id, d, nil)
            end
            for _, a in ipairs(b.adds) do
              line(sec, h, id, nil, a)
            end
          end
        end
      end
      targets[#targets + 1] = { row = target or #rows, sec = sec, hunk = h }
      consumed = first - 1 + h.old_count
      delta = delta + h.new_count - h.old_count
    end
    if full then
      context(sec, full, consumed + 1, #full, delta)
    end
  end

  for _, f in ipairs(files) do
    for _, key in ipairs({ "unstaged", "staged" }) do
      local sec = f[key]
      if sec and not opts.hidden(sec) then
        if #rows > 0 then
          push({ kind = "rule", sec = rows[#rows].sec })
        end
        push({ kind = "file", sec = sec })
        heads[#heads + 1] = { row = #rows, sec = sec, first = key == "unstaged" or not f.unstaged }
        sec.first_row = #rows
        body(sec)
        sec.last_row = #rows
      end
    end
  end
  return { rows = rows, targets = targets, heads = heads, num_width = #tostring(max_num) }
end

return M
