local M = {}

M.defaults = {
  -- "colorscheme" takes its colours from your Neovim colour scheme; "hunk" uses
  -- Hunk's own dark palette.
  theme = "colorscheme",
  -- "unified", "split", or "auto" (split when the diff area is wide enough).
  view = "auto",
  split_min_width = 160,
  context = 3,
  sidebar = { visible = true, width = 36, flat = false },
  -- Files with more diff lines than this stay hidden until you press <CR>.
  max_lines = 5000,
  -- Files bigger than this are shown without syntax highlighting.
  max_highlight_bytes = 300000,
  -- Each action takes a key, a list of keys, or false to unbind it.
  keys = {
    -- Both the diff and the sidebar.
    common = {
      next_hunk = "J",
      prev_hunk = "K",
      next_file = "]",
      prev_file = "[",
      toggle_sidebar = "f",
      focus = { "<Tab>", ";" },
      split = "s",
      full_file = "F",
      tree_flat = "t",
      commit = "c",
      push = "P",
      refresh = "R",
      help = "?",
      quit = "q",
    },
    diff = {
      stage = "<Space>",
      stage_file = "M",
      discard = "d",
      discard_file = "D",
      open = { "<CR>", "o" },
      sidebar = "<Esc>",
    },
    tree = {
      stage = { "<Space>", "M" },
      discard = "d",
      open = { "<CR>", "l", "<Right>" },
      source = "o",
      collapse = { "h", "<Left>" },
      collapse_all = "H",
      expand_all = "L",
    },
    commit = {
      submit = "<C-s>",
      cancel = "q",
    },
  },
}

M.options = vim.deepcopy(M.defaults)

function M.setup(opts)
  opts = opts or {}
  for ctx, actions in pairs(opts.keys or {}) do
    if not M.defaults.keys[ctx] then
      error(("evil-twin: unknown key context %q"):format(ctx))
    end
    for action in pairs(actions) do
      if M.defaults.keys[ctx][action] == nil then
        error(("evil-twin: unknown action keys.%s.%s"):format(ctx, action))
      end
    end
  end
  M.options = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), opts)
end

---Keys bound to an action, always as a list.
function M.keys(ctx, action)
  local k = M.options.keys[ctx][action]
  if not k then
    return {}
  end
  return type(k) == "table" and k or { k }
end

return M
