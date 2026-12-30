# Evil Twin

Review, stage and commit local Git changes inside Neovim. The look follows
[Hunk](https://github.com/modem-dev/hunk) in the colours of your own colour
scheme, the motions follow ghpr.

Developed and tested on Neovim 0.12; uses no other plugins. Syntax colours need
a Treesitter parser for the language.

## Try it without touching your config

```fish
scripts/try-clean.fish      # nvim --clean, nothing of yours is loaded
scripts/try-appname.fish    # separate, lasting config in ~/.config/evil-twin-test
```

Both use the terafox colour scheme if nightfox.nvim is installed through
lazy.nvim. They open a new throwaway repository with sample changes. Pass a path to use a
real one; staging and committing there is real.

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

`:EvilTwin [path]` opens the viewer in its own tab. After you jump to a source
file, `:EvilTwin` brings you back to the same place. In the viewer it closes it.

## Keys

| Key | Action |
| --- | --- |
| `J` / `K` | Next / previous hunk |
| `]` / `[` | Next / previous file |
| `Space` | Stage or unstage the hunk; in the sidebar, the file or directory |
| `M` | Stage or unstage the whole file |
| `Enter`, `o` | Open the source at this line; on a `▸` row, expand it |
| `s` | Unified / side-by-side |
| `F` | Full file / hunks only, for the current file |
| `f` | Show / hide the sidebar |
| `Esc` | From the diff, back to the sidebar |
| `Tab` | Switch between sidebar and diff |
| `t` | Sidebar as tree / flat list |
| `h` / `l`, `H` / `L` | In the sidebar: fold / unfold a directory, or all |
| `c` | Commit; `Ctrl-s` or `:w` submits, `q` closes and keeps the draft |
| `R` | Refresh (also happens on save, on focus and when you return) |
| `?` / `q` | Help / close |

If `Space` is your leader key, leader mappings do not work inside the viewer's
windows. Bind `stage` to another key to get them back.

Everything else is plain Vim: `j`, `k`, `gg`, `G`, `Ctrl-d`, `/`, `n`, `y`, `V`.

## Staged changes

The sidebar reads like Lazygit's: green names are staged, amber ones partly
staged, plain ones not staged. The two letters are Git's status, staged then
unstaged. `Space` on the top `/` row stages everything. 
Staged changes leave the diff, so what you see is what is left to do. Select a
file in the sidebar, or go to it with `]` / `[`, to see its staged changes too.
They come after its unstaged ones, under a green file name, and `Space` there
unstages them.

## Options

Defaults are in [`lua/evil-twin/config.lua`](lua/evil-twin/config.lua). For example:

```lua
require("evil-twin").setup({
  view = "split",          -- "unified", "split" or "auto"
  theme = "hunk",          -- Hunk's own colours instead of your colour scheme's
  sidebar = { width = 40 },
  keys = { diff = { stage = "m" }, common = { help = "g?" } },
})
```

## Tests

`make test` runs everything; `make only T="commit"` runs matching tests.
