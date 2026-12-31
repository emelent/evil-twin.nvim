# Evil Twin: Neovim Git Diff Plugin

**Version:** 0.2 — First implementation

## Overview

A native Neovim plugin focused on Git diff visualisation, code review, staging, unstaging and committing changes. Inspired by Hunk and LazyGit, it should provide seamless navigation between reviewing changes and editing source code. It is not intended to be a comprehensive Git client.

## Features

### Diff viewer

- Display current repository changes, including staged and unstaged changes.
- Toggle between unified (single-pane) and side-by-side (dual-pane) diffs.
- Toggle between full-file view and hunk-only view with surrounding context.
- Navigate between changed files and hunks.

### File tree

- Display changed files hierarchically in a left-hand pane.
- Toggle the visibility of the tree.
- Indicate unstaged, partially staged and fully staged files.
- Manually expand and collapse directories.
- Automatically collapse a parent directory when all descendant changed files are fully staged.
- Do not automatically collapse directories containing unstaged or partially staged files.
- Navigate seamlessly using Neovim-style navigation (such as `j`, `k` and arrow keys), updating the displayed diff as the selected file changes.

### Staging and unstaging

- Stage and unstage entire files from the file tree.
- Stage and unstage individual hunks from the diff viewer, similar to LazyGit.
- Support partially staged files.
- Refresh the diff, staging indicators and automatic directory collapse state after staging operations.

### Source code integration

- Jump directly from a changed line to its corresponding source location.
- Edit source files using normal Neovim functionality.
- Return easily to the diff viewer after editing.

### Committing

- Commit staged changes without leaving the plugin.
- Provide an interface for entering a commit message.
- Refresh repository state after a successful commit.
- Display Git errors when a commit fails.

## Additional behaviour (implemented, not yet confirmed)

- Automatically refresh the diff after saving source changes.
- Preserve the selected file, hunk and cursor position when refreshing, where possible.
- Preserve manually expanded and collapsed directories when refreshing.
- Automatically expand a directory if it acquires new unstaged changes.

## Design principles

- Keyboard-first interaction.
- Native Neovim experience.
- Minimal friction between reviewing and editing code.
- Clear distinction between staged and unstaged changes.
- Focused functionality rather than a general-purpose Git client.

## Out of initial scope

- Branch and remote management.
- Fetching and pulling; pushing anything but the current branch.
- Rebasing, merge management and stash management.

## Decisions in the first implementation

- **Look:** modelled on Hunk: one continuous stream of files, coloured rail. Colours come from the active Neovim colour scheme. No top bar, only a sidebar that can be hidden.
- **Keybindings:** Vim motions plus ghpr's (`J`/`K` hunks, `]`/`[` files, `s`, `F`, `f`, `t`). `Space` stages, as in LazyGit; leader mappings on `Space` are therefore off inside the viewer. All can be changed.
- **Window layout:** a tab of its own. Sidebar on the left; one diff window, or two scroll-bound ones for side-by-side.
- **Staged and unstaged:** staged changes leave the stream. Navigating to a file reveals them again, below its unstaged ones and under a green file name.
- **One file or all:** opening a file from the sidebar limits the diff to that file, staged changes included; `]`/`[` and moving in the sidebar then switch file. Opening the `/` row shows all files again. The `/` row does not fold.
- **Discarding:** `d` discards an unstaged hunk, file or directory, `D` the whole file from the diff. Always asks first, with "No" as the default. Staged changes are never touched; untracked files are deleted.
- **Hunk navigation:** crosses files and lands on the first changed line.
- **File tree:** drawn like Lazygit's: a `/` root row, `▼`/`▶` arrows, Git's two status letters, the whole row highlighted. Directories first, by name. Colour alone shows staging: plain is unstaged, amber partly staged, green staged.
- **Commit message:** a `gitcommit` buffer below the diff. A failed commit brings the message back.
- **Pushing:** `P` runs `git push <remote> <current branch>`. The remote is the one Git has configured for the branch, else the only one, else `origin`. No confirmation, never forces and does not set an upstream.
- **Special files:** renamed, binary, empty, mode-only, submodule and untracked files are shown with a note and staged whole.
- **Architecture:** Lua, no dependencies, Neovim 0.11 or newer. The `git` command line does all Git work, asynchronously.
- **Tests:** headless Neovim against temporary repositories (`make test`).

## Open questions

- [ ] Staging selected lines rather than whole hunks.
- [ ] Amending the last commit.
