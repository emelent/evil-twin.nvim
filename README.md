# Evil Twin

Review, stage and commit Git changes inside Neovim. No dependencies.

> **Disclaimer:** this project is entirely AI-coded, written by
> [Claude Code](https://claude.com/claude-code) under human direction. Review it
> before relying on it.

## Install (lazy.nvim)

```lua
{
  dir = "~/code/claude/twin",
  name = "evil-twin",
  cmd = "EvilTwin",
  keys = { { "<leader>gt", "<cmd>EvilTwin<cr>", desc = "Evil Twin" } },
  opts = {},
}
```

To try it without touching your config, run `scripts/try-clean.fish`. It opens
a throwaway sample repository.

## Keys

| Key | Action |
| --- | --- |
| `J` / `K` | Next / previous hunk |
| `]` / `[` | Next / previous file |
| `Space` | Stage or unstage the hunk, or the file or folder in the sidebar |
| `M` | Stage or unstage the whole file |
| `d` | Discard the unstaged hunk, or the file or folder in the sidebar; asks first |
| `D` in the diff | Discard all unstaged changes in the file; asks first |
| `l` / `Enter` in the sidebar | Show only that file's changes; on `/`, show every file's |
| `Enter` in the diff | Open the source at this line; `:EvilTwin` brings you back |
| `Esc` | Go from the diff to the sidebar |
| `;` / `Tab` | Switch between the sidebar and the diff |
| `f` | Show or hide the sidebar |
| `s` / `F` | Side-by-side / full file |
| `c` | Commit |
| `P` | Push the current branch to its remote |
| `?` / `q` | All keys / close |

## Quirks

- If `Space` is your leader key, leader mappings don't work inside Evil Twin's
  windows. To get them back, bind `stage` to another key.
- Staged changes leave the diff. Select their file in the sidebar to see them.
- New, deleted and binary files are staged and discarded whole, not by hunk.
- Discarding never touches staged changes; unstage them first. On a new file it
  deletes the file. It cannot be undone.
- `P` pushes to the remote Git has configured for the branch, else the only
  remote, else `origin`. The branch keeps its name there, even if it tracks one
  with another name. It never forces.
- Diffs over 5000 lines per file stay hidden until you press `Enter` on them.
- Syntax colours need a Treesitter parser for the language.
- The cursor is hidden in the sidebar. This needs `termguicolors`.

## Options

Pass options through `opts`. See [`config.lua`](lua/evil-twin/config.lua) for
all of them.

To change keys, set only the ones you want; the rest keep their defaults. Each
action takes a key, a list of keys, or `false` to unbind it:

```lua
opts = {
  keys = {
    common = { focus = ";", quit = { "q", "<C-c>" } }, -- diff and sidebar
    diff = { stage = "<CR>", open = "o" },
    tree = { collapse_all = false },
  },
}
```

`?` shows the keys in use. These are all the actions and their defaults:

```lua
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
}
```

## Tests

`make test`

## Versions

Every commit pushed to `main` gets a version tag from a GitHub Action. It
raises the patch version, unless the commit message contains `[minor]` or
`[major]`.
