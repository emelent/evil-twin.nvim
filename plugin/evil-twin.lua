if vim.g.loaded_evil_twin then
  return
end
vim.g.loaded_evil_twin = true

vim.api.nvim_create_user_command("EvilTwin", function(a)
  require("evil-twin").toggle(a.args ~= "" and a.args or nil)
end, { nargs = "?", complete = "dir", desc = "Review, stage and commit local Git changes" })
