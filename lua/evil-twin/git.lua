-- Everything that talks to Git. Functions marked "async" must run in a
-- coroutine started with M.async.
local M = {}

local BASE = {
  "git", "--literal-pathspecs",
  "-c", "core.quotePath=false",
  "-c", "diff.suppressBlankEmpty=false",
  "-c", "diff.autoRefreshIndex=true",
}

function M.async(fn, ...)
  local co = coroutine.create(fn)
  local ok, err = coroutine.resume(co, ...)
  if not ok then
    error(debug.traceback(co, err), 0)
  end
end

local function start(root, args, opts, cb)
  opts = opts or {}
  local cmd = vim.list_extend(vim.deepcopy(BASE), args)
  local ok, err = pcall(vim.system, cmd, {
    cwd = root,
    stdin = opts.stdin,
    text = false,
    detach = opts.detach,
    env = { GIT_OPTIONAL_LOCKS = opts.write and "1" or "0", GIT_TERMINAL_PROMPT = "0" },
  }, vim.schedule_wrap(cb))
  if not ok then
    vim.schedule(function()
      cb({ code = 127, stdout = "", stderr = tostring(err) })
    end)
  end
end

local function wait(launch)
  local co = coroutine.running()
  launch(function(res)
    local ok, err = coroutine.resume(co, res)
    if not ok then
      error(debug.traceback(co, err), 0)
    end
  end)
  return coroutine.yield()
end

---async: run one git command.
function M.run(root, args, opts)
  return wait(function(done)
    start(root, args, opts, done)
  end)
end

---async: run several git commands side by side.
function M.all(root, list)
  return wait(function(done)
    local out, left = {}, #list
    for i, args in ipairs(list) do
      start(root, args, nil, function(res)
        out[i] = res
        left = left - 1
        if left == 0 then
          done(out)
        end
      end)
    end
  end)
end

function M.message(res)
  local s = vim.trim((res.stderr or "") .. "\n" .. (res.stdout or ""))
  return s ~= "" and s or ("git exited with code " .. res.code)
end

function M.root(dir)
  local ok, p = pcall(vim.system, { "git", "rev-parse", "--show-toplevel" }, { cwd = dir, text = true })
  if not ok then
    return nil, tostring(p)
  end
  local res = p:wait()
  if res.code ~= 0 then
    return nil, vim.trim(res.stderr)
  end
  return (res.stdout:gsub("\n$", ""))
end

local function diff_args(cached, context)
  local args = {
    "diff", "--raw", "--patch", "-z", "--no-abbrev", "--no-color", "--no-ext-diff", "--no-textconv",
    "--no-relative", "--src-prefix=a/", "--dst-prefix=b/", "--inter-hunk-context=0", "--submodule=short",
    "--diff-filter=u", "-M", "-U" .. context,
  }
  if cached then
    args[#args + 1] = "--cached"
  end
  return args
end

---Parse `git status --porcelain=v2 -z --branch`.
function M.parse_status(out)
  local files, branch = {}, nil
  local recs = vim.split(out, "\0", { plain = true })
  local i = 1
  while i <= #recs do
    local r = recs[i]
    local kind = r:sub(1, 1)
    if kind == "#" then
      branch = r:match("^# branch%.head (.*)$") or branch
    elseif kind == "1" then
      local xy, path = r:match("^1 (..) %S+ %S+ %S+ %S+ %S+ %S+ (.*)$")
      files[#files + 1] = { path = path, x = xy:sub(1, 1), y = xy:sub(2, 2) }
    elseif kind == "2" then
      local xy, path = r:match("^2 (..) %S+ %S+ %S+ %S+ %S+ %S+ %S+ (.*)$")
      i = i + 1
      files[#files + 1] = { path = path, orig = recs[i], x = xy:sub(1, 1), y = xy:sub(2, 2) }
    elseif kind == "u" then
      local path = r:match("^u .. %S+ %S+ %S+ %S+ %S+ %S+ %S+ %S+ (.*)$")
      files[#files + 1] = { path = path, x = ".", y = "U", conflict = true }
    elseif kind == "?" then
      files[#files + 1] = { path = r:sub(3), x = ".", y = "?", untracked = true }
    end
    i = i + 1
  end
  return files, branch
end

---Parse `git diff --raw --patch -z` into sections keyed by path.
function M.parse_diff(out, staged)
  local entries, pos = {}, 1
  while out:sub(pos, pos) == ":" do
    local e = out:find("\0", pos, true)
    local om, nm, os, ns, st = out:sub(pos, e - 1):match("^:(%d+) (%d+) (%x+) (%x+) (%a)")
    local e2 = out:find("\0", e + 1, true)
    local path, orig = out:sub(e + 1, e2 - 1), nil
    if st == "R" or st == "C" then
      local e3 = out:find("\0", e2 + 1, true)
      orig, path = path, out:sub(e2 + 1, e3 - 1)
      e2 = e3
    end
    entries[#entries + 1] = {
      path = path, orig = orig, staged = staged, status = st, old_mode = om, new_mode = nm,
      old_sha = os, new_sha = ns, hunks = {}, add = 0, del = 0,
      whole = st == "A" or st == "D" or st == "T" or om == "160000" or nm == "160000",
    }
    pos = e2 + 1
  end
  while out:sub(pos, pos) == "\0" or out:sub(pos, pos) == "\n" do
    pos = pos + 1
  end

  local lines = vim.split(out:sub(pos), "\n", { plain = true })
  if lines[#lines] == "" then
    lines[#lines] = nil
  end
  local idx, sec, hunk = 0, nil, nil
  for _, l in ipairs(lines) do
    if l:sub(1, 11) == "diff --git " then
      hunk = nil
      -- An entry can have no patch, and a type change has two.
      local function matches(e)
        return e and vim.endswith(l, " b/" .. e.path)
      end
      if not matches(entries[idx]) then
        repeat
          idx = idx + 1
        until idx > #entries or matches(entries[idx])
      end
      sec = entries[idx]
    elseif sec then
      local c = l:sub(1, 1)
      if c == "@" then
        local a, b, x, y, func = l:match("^@@ %-(%d+),?(%d*) %+(%d+),?(%d*) @@ ?(.*)$")
        hunk = {
          old_start = tonumber(a), old_count = tonumber(b) or 1,
          new_start = tonumber(x), new_count = tonumber(y) or 1,
          func = func, header = l, lines = {},
        }
        sec.hunks[#sec.hunks + 1] = hunk
      elseif hunk then
        hunk.lines[#hunk.lines + 1] = l
        if c == "+" then
          sec.add = sec.add + 1
        elseif c == "-" then
          sec.del = sec.del + 1
        end
      elseif l:sub(1, 12) == "Binary files" then
        sec.binary = true
      end
    end
  end

  local by_path = {}
  for _, e in ipairs(entries) do
    if e.binary then
      e.note = "Binary file"
    elseif #e.hunks == 0 then
      if e.old_mode ~= e.new_mode and e.status == "M" then
        e.note = ("Mode changed %s → %s"):format(e.old_mode, e.new_mode)
      elseif e.orig then
        e.note = "Renamed without changes"
      elseif e.status == "A" or e.status == "D" then
        e.note = "Empty file"
      else
        e.note = "No text changes"
      end
    end
    by_path[e.path] = e
  end
  return by_path
end

function M.split_lines(text)
  if text == "" then
    return {}
  end
  local lines = vim.split(text, "\n", { plain = true })
  if lines[#lines] == "" then
    lines[#lines] = nil
  end
  return lines
end

local MAX_READ = 5 * 1024 * 1024

---Contents of a working-tree file, or nil and the reason.
function M.read_worktree(root, path)
  local full = root .. "/" .. path
  local st = vim.uv.fs_lstat(full)
  if not st then
    return nil, "File is gone"
  end
  if st.type == "link" then
    return vim.uv.fs_readlink(full) or ""
  end
  if st.type ~= "file" then
    return nil, st.type == "directory" and "Nested repository" or "Special file"
  end
  if st.size > MAX_READ then
    return nil, ("Large file (%.1f MB)"):format(st.size / 1024 / 1024)
  end
  local f = io.open(full, "rb")
  if not f then
    return nil, "File cannot be read"
  end
  local s = f:read("*a")
  f:close()
  return s
end

local function untracked_section(root, path)
  local sec = {
    path = path, staged = false, status = "?", untracked = true, whole = true,
    hunks = {}, add = 0, del = 0,
  }
  local text, why = M.read_worktree(root, path)
  if not text then
    sec.note = why
  elseif text:sub(1, 8000):find("\0", 1, true) then
    sec.note, sec.binary = "Binary file", true
  elseif text == "" then
    sec.note = "Empty file"
  else
    local lines = M.split_lines(text)
    local hunk = {
      old_start = 0, old_count = 0, new_start = 1, new_count = #lines, func = "",
      header = ("@@ -0,0 +1,%d @@"):format(#lines), lines = {},
    }
    for i, l in ipairs(lines) do
      hunk.lines[i] = "+" .. l
    end
    if text:sub(-1) ~= "\n" then
      hunk.lines[#hunk.lines + 1] = "\\ No newline at end of file"
    end
    sec.hunks, sec.add = { hunk }, #lines
  end
  return sec
end

---async: load the whole repository state. Returns nil, err on failure.
function M.load(root, context)
  local res = M.all(root, {
    { "status", "--porcelain=v2", "-z", "--branch", "--untracked-files=all" },
    diff_args(false, context),
    diff_args(true, context),
  })
  for _, r in ipairs(res) do
    if r.code ~= 0 then
      return nil, M.message(r)
    end
  end
  local files, branch = M.parse_status(res[1].stdout)
  local unstaged = M.parse_diff(res[2].stdout, false)
  local staged = M.parse_diff(res[3].stdout, true)
  local sig = { res[1].stdout, res[2].stdout, res[3].stdout }
  for _, f in ipairs(files) do
    local function blank(is_staged, status, note)
      return {
        path = f.path, orig = f.orig, staged = is_staged, status = status, hunks = {},
        add = 0, del = 0, whole = true, note = note,
      }
    end
    if f.conflict then
      f.unstaged = blank(false, "U", "Merge conflict: resolve it in the file, then stage it")
    elseif f.untracked then
      f.unstaged = untracked_section(root, f.path)
      local st = vim.uv.fs_lstat(root .. "/" .. f.path)
      sig[#sig + 1] = st and ("%d.%d.%d"):format(st.size, st.mtime.sec, st.mtime.nsec) or "-"
    else
      if f.y ~= "." then
        f.unstaged = unstaged[f.path] or blank(false, f.y, "No text changes")
      end
      if f.x ~= "." then
        f.staged = staged[f.path] or blank(true, f.x, "No text changes")
      end
    end
    f.state = f.unstaged and (f.staged and "partial" or "unstaged") or "staged"
    f.add = (f.unstaged and f.unstaged.add or 0) + (f.staged and f.staged.add or 0)
    f.del = (f.unstaged and f.unstaged.del or 0) + (f.staged and f.staged.del or 0)
  end
  return { files = files, branch = branch, signature = table.concat(sig, "\1") }
end

---async: text of one side ("old" or "new") of a section, or nil.
function M.content(root, sec, side)
  local sha = sec[side .. "_sha"]
  if side == "new" and not sec.staged and sec.status ~= "D" then
    return (M.read_worktree(root, sec.path))
  end
  if not sha or sha:match("^0+$") or sec[side .. "_mode"] == "160000" then
    return nil
  end
  local res = M.run(root, { "cat-file", "blob", sha })
  return res.code == 0 and res.stdout or nil
end

local function quote(path)
  if not path:find('[%c"\\]') then
    return path, path:find(" ", 1, true) and "\t" or ""
  end
  return nil
end

local function header_path(prefix, path)
  local plain, tail = quote(path)
  if plain then
    return prefix .. plain, tail
  end
  local s = (prefix .. path):gsub('[%c"\\]', function(c)
    return (c == '"' or c == "\\") and "\\" .. c or ("\\%03o"):format(c:byte())
  end)
  return '"' .. s .. '"', ""
end

---A patch holding a single hunk of a section. `reverse` when it will be
---applied backwards, to the side that already has the change.
function M.hunk_patch(sec, hunk, reverse)
  local a, ta = header_path("a/", sec.path)
  local b, tb = header_path("b/", sec.path)
  local os, ns = hunk.old_start, hunk.new_start
  -- Git looks for the hunk near its target line. The other hunks are not part
  -- of this patch, so their offset has to go or a repeated block could match.
  if hunk.old_count > 0 and hunk.new_count > 0 then
    if reverse then
      os = ns
    else
      ns = os
    end
  end
  local out = {
    ("diff --git %s %s"):format(a, b),
    "--- " .. a .. ta,
    "+++ " .. b .. tb,
    ("@@ -%d,%d +%d,%d @@"):format(os, hunk.old_count, ns, hunk.new_count),
  }
  vim.list_extend(out, hunk.lines)
  return table.concat(out, "\n") .. "\n"
end

---async: stage or unstage one hunk (a staged section is unstaged).
function M.toggle_hunk(root, sec, hunk)
  local args = { "apply", "--cached", "--whitespace=nowarn" }
  if sec.staged then
    args[#args + 1] = "--reverse"
  end
  args[#args + 1] = "-"
  return M.run(root, args, { stdin = M.hunk_patch(sec, hunk, sec.staged), write = true })
end

---async: undo one unstaged hunk in the working tree.
function M.discard_hunk(root, sec, hunk)
  return M.run(root, { "apply", "--reverse", "--whitespace=nowarn", "-" }, {
    stdin = M.hunk_patch(sec, hunk, true), write = true,
  })
end

---Why the unstaged changes of a file cannot be discarded, or nil when they can.
function M.discard_blocker(file)
  local sec = file.unstaged
  if not sec then
    return "is staged: unstage it first"
  elseif file.conflict then
    return "has a merge conflict"
  elseif sec.old_mode == "160000" or sec.new_mode == "160000" then
    return "is a submodule"
  elseif file.untracked then
    return vim.endswith(file.path, "/") and "is a nested repository" or nil
  elseif sec.status ~= "M" and sec.status ~= "D" and sec.status ~= "T" then
    return "was added with git add -N: stage or reset it first"
  end
end


local PATHS = { "--pathspec-from-file=-", "--pathspec-file-nul" }

---async: stage whole files.
function M.stage(root, files)
  local paths = {}
  for _, f in ipairs(files) do
    paths[#paths + 1] = f.path
  end
  return M.run(root, vim.list_extend({ "add", "-A" }, PATHS), { stdin = table.concat(paths, "\0"), write = true })
end

---async: put files back to their staged or committed state; delete new ones.
function M.discard(root, files)
  local paths, new = {}, {}
  for _, f in ipairs(files) do
    table.insert(f.untracked and new or paths, f.path)
  end
  if #paths > 0 then
    local res = M.run(root, vim.list_extend({ "restore", "--worktree" }, PATHS), {
      stdin = table.concat(paths, "\0"), write = true,
    })
    if res.code ~= 0 then
      return res
    end
  end
  local errors = {}
  for _, p in ipairs(new) do
    local ok, err = vim.uv.fs_unlink(root .. "/" .. p)
    if not ok then
      errors[#errors + 1] = err
    end
  end
  return { code = #errors > 0 and 1 or 0, stdout = "", stderr = table.concat(errors, "\n") }
end

---async: unstage whole files.
function M.unstage(root, files)
  local paths = {}
  for _, f in ipairs(files) do
    paths[#paths + 1] = f.path
    -- A rename also staged the removal of the old name; a copy did not.
    if f.orig and f.staged and f.staged.status == "R" then
      paths[#paths + 1] = f.orig
    end
  end
  local has_head = M.run(root, { "rev-parse", "--verify", "-q", "HEAD" }).code == 0
  local args = has_head and { "reset", "-q" } or { "rm", "--cached", "-q", "-f" }
  return M.run(root, vim.list_extend(args, PATHS), { stdin = table.concat(paths, "\0"), write = true })
end

---async: commit the index.
function M.commit(root, message)
  return M.run(root, { "-c", "core.commentChar=#", "commit", "--cleanup=strip", "-F", "-" }, { stdin = message, write = true })
end

---async: the remote to push a branch to: the one set for it in Git's
---configuration, else the only one, else origin.
local function push_remote(root, branch)
  -- Covers branch.<name>.pushRemote, remote.pushDefault and branch.<name>.remote.
  local res = M.run(root, { "for-each-ref", "--format=%(push:remotename)", "refs/heads/" .. branch })
  local name = vim.trim(res.stdout)
  -- "." means the branch tracks another local branch.
  if res.code == 0 and name ~= "" and name ~= "." then
    return name
  end
  local remotes = vim.split(vim.trim(M.run(root, { "remote" }).stdout), "\n", { plain = true })
  return #remotes == 1 and remotes[1] ~= "" and remotes[1] or "origin"
end

---async: push the current branch under its own name. Also returns the branch
---and the remote.
function M.push(root)
  local head = M.run(root, { "branch", "--show-current" })
  if head.code ~= 0 then
    return head
  end
  local branch = vim.trim(head.stdout)
  if branch == "" then
    return { code = 1, stdout = "", stderr = "Not on a branch: HEAD is detached" }
  end
  local remote = push_remote(root, branch)
  -- Detached from the terminal, so ssh fails instead of asking for a
  -- passphrase on top of Neovim's screen.
  return M.run(root, { "push", remote, branch }, { write = true, detach = true }), branch, remote
end

return M
