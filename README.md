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
| `l` / `Enter` in the sidebar | Show only that file's changes; on `/`, show every file's |
| `Enter` in the diff | Open the source at this line; `:EvilTwin` brings you back |
| `Esc` / `H` | Go from the diff to the sidebar |
| `Tab` | Switch sides |
| `f` | Show or hide the sidebar |
| `s` / `F` | Side-by-side / full file |
| `c` | Commit |
| `?` / `q` | All keys / close |

## Quirks

- If `Space` is your leader key, leader mappings don't work inside Evil Twin's
  windows. To get them back, bind `stage` to another key.
- Staged changes leave the diff. Select their file in the sidebar to see them.
- New, deleted and binary files are staged whole, not by hunk.
- Diffs over 5000 lines per file stay hidden until you press `Enter` on them.
- Syntax colours need a Treesitter parser for the language.
- The cursor is hidden in the sidebar. This needs `termguicolors`.

## Options

Pass options through `opts`. See [`config.lua`](lua/evil-twin/config.lua) for
all of them, including keys.

## Tests

`make test`

## Versions

Every commit pushed to `main` gets a version tag from a GitHub Action. It
raises the patch version, unless the commit message contains `[minor]` or
`[major]`.
