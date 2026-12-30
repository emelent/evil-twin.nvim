#!/usr/bin/env fish
# Try Evil Twin with a separate Neovim config, picked through NVIM_APPNAME.
# The config is ~/.config/evil-twin-test/init.lua. It is created on the first
# run and kept, so you can add settings or a colour scheme. Your own config is
# not loaded.
#
#   scripts/try-appname.fish          open a new throwaway sample repository
#   scripts/try-appname.fish PATH     open the repository at PATH

set -l here (path dirname (status filename))
set -l plugin (path resolve $here/..)
set -l repo $argv[1]
test -n "$repo"; or set repo (fish $here/sample-repo.fish); or exit 1

set -l base $XDG_CONFIG_HOME
test -n "$base"; or set base ~/.config
set -l init $base/evil-twin-test/init.lua
if not test -e $init
    mkdir -p (path dirname $init); or exit 1
    printf '%s\n' \
        'vim.g.mapleader = " "' \
        'vim.o.termguicolors = true' \
        "vim.opt.rtp:prepend([[$plugin]])" \
        'require("evil-twin").setup({})' \
        'vim.keymap.set("n", "<leader>gt", "<Cmd>EvilTwin<CR>", { desc = "Evil Twin" })' >$init
    echo "Created $init"
end

# Neovim logs into the current directory when its state directory is missing.
set -l state $XDG_STATE_HOME
test -n "$state"; or set state ~/.local/state
mkdir -p $state/evil-twin-test

# Use the colour scheme from your own Neovim, if its plugin is installed.
set -l data $XDG_DATA_HOME
test -n "$data"; or set data ~/.local/share
set -l nightfox $data/nvim/lazy/nightfox.nvim
set -l colours
if test -d $nightfox; and not grep -q colorscheme $init
    set colours --cmd "lua vim.opt.rtp:append([[$nightfox]])" -c "colorscheme terafox"
end
# Its compiled colours go here instead of into your Neovim cache.
set -lx XDG_CACHE_HOME (mktemp -d)

cd $repo; or exit 1
echo "Repository: $PWD"
NVIM_APPNAME=evil-twin-test exec nvim $colours +EvilTwin
