-- The changed files as a tree: ordering, folding and staging state.
local M = {}

local function less(a, b)
  local x, y = a.name:lower(), b.name:lower()
  if x ~= y then
    return x < y
  end
  return a.name < b.name
end

---Build the tree. Directories come before files, both by name.
function M.build(files)
  local root = { path = "", name = "", dirs = {}, files = {}, all = {}, index = {} }
  for _, f in ipairs(files) do
    local node, parts = root, vim.split(f.path, "/", { plain = true, trimempty = true })
    root.all[#root.all + 1] = f
    for i = 1, #parts - 1 do
      local child = node.index[parts[i]]
      if not child then
        local path = node.path == "" and parts[i] or node.path .. "/" .. parts[i]
        child = { path = path, name = parts[i], dirs = {}, files = {}, all = {}, index = {} }
        node.index[parts[i]] = child
        node.dirs[#node.dirs + 1] = child
      end
      node = child
      node.all[#node.all + 1] = f
    end
    node.files[#node.files + 1] = { name = parts[#parts], file = f }
  end
  local function finish(node)
    table.sort(node.dirs, less)
    table.sort(node.files, less)
    local staged, unstaged = 0, 0
    for _, f in ipairs(node.all) do
      staged = staged + (f.state == "staged" and 1 or 0)
      unstaged = unstaged + (f.state == "unstaged" and 1 or 0)
    end
    node.state = staged == #node.all and "staged" or unstaged == #node.all and "unstaged" or "partial"
    for _, d in ipairs(node.dirs) do
      finish(d)
    end
  end
  finish(root)
  return root
end

---Files in the order the tree shows them.
function M.ordered(root)
  local out = {}
  local function walk(node)
    for _, d in ipairs(node.dirs) do
      walk(d)
    end
    for _, f in ipairs(node.files) do
      out[#out + 1] = f.file
    end
  end
  walk(root)
  return out
end

---Carry fold state over a refresh. A directory folds when it becomes fully
---staged and unfolds when it stops being so; in between, what the user did
---by hand is kept.
function M.update_folds(folds, root)
  -- The root row only folds by hand: folding it would hide everything.
  local seen = { [""] = folds[""] or { closed = false } }
  local function walk(node)
    for _, d in ipairs(node.dirs) do
      local staged = d.state == "staged"
      local old = folds[d.path]
      if old and old.staged == staged then
        seen[d.path] = old
      else
        seen[d.path] = { closed = staged, staged = staged }
      end
      walk(d)
    end
  end
  walk(root)
  return seen
end

---Visible rows: { dir = node, closed } or { file = file }, with depth and name.
function M.rows(root, folds, flat)
  local out = {}
  if flat then
    for _, f in ipairs(M.ordered(root)) do
      out[#out + 1] = { file = f, name = f.path, depth = 0 }
    end
    return out
  end
  local function walk(node, depth)
    for _, d in ipairs(node.dirs) do
      local name = d.name
      while #d.dirs == 1 and #d.files == 0 do
        d = d.dirs[1]
        name = name .. "/" .. d.name
      end
      local closed = folds[d.path].closed
      out[#out + 1] = { dir = d, name = name, depth = depth, closed = closed }
      if not closed then
        walk(d, depth + 1)
      end
    end
    for _, f in ipairs(node.files) do
      out[#out + 1] = { file = f.file, name = f.name, depth = depth }
    end
  end
  if #root.all > 0 then
    local closed = folds[""].closed
    out[1] = { dir = root, name = "/", depth = 0, closed = closed }
    if not closed then
      walk(root, 1)
    end
  end
  return out
end

return M
