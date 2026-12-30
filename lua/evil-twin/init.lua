local M = {}

function M.setup(opts)
  require("evil-twin.config").setup(opts)
end

---Open the viewer for the repository holding `path`, the current file or the
---working directory.
function M.open(path)
  require("evil-twin.ui").open(path)
end

function M.close()
  require("evil-twin.ui").close()
end

---Open the viewer, go back to it when it is open in another tab, or close it
---when it is the current tab.
function M.toggle(path)
  require("evil-twin.ui").toggle(path)
end

return M
