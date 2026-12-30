#!/usr/bin/env fish
# Try Evil Twin in Neovim's clean mode: no user config, plugins or saved state.
#
#   scripts/try-clean.fish          open a new throwaway sample repository
#   scripts/try-clean.fish PATH     open the repository at PATH

set -l here (path dirname (status filename))
set -l plugin (path resolve $here/..)
set -l repo $argv[1]
test -n "$repo"; or set repo (fish $here/sample-repo.fish); or exit 1

# Use the colour scheme from your own Neovim, if its plugin is installed.
set -l data $XDG_DATA_HOME
test -n "$data"; or set data ~/.local/share
set -l nightfox $data/nvim/lazy/nightfox.nvim
set -l colours
if test -d $nightfox
    set colours --cmd "lua vim.opt.rtp:append([[$nightfox]])" -c "colorscheme terafox"
end
# Its compiled colours go here instead of into your Neovim cache.
set -lx XDG_CACHE_HOME (mktemp -d)

cd $repo; or exit 1
echo "Repository: $PWD"
exec nvim --clean --cmd "lua vim.opt.rtp:prepend([[$plugin]])" --cmd "set termguicolors" $colours +EvilTwin
