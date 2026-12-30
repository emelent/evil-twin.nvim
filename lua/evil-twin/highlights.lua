local M = {}

-- Colours sampled from Hunk 0.27's default dark theme (github-dark-default). The
-- word and cursor-line shades are stronger so both stay readable together.
local hunk = {
  Normal = { fg = "#e6edf3", bg = "#0d1117" },
  Panel = { fg = "#e6edf3", bg = "#1e2329" },
  Selected = { bg = "#34465a", bold = true },
  SelectedInactive = { bg = "#272b31" },
  Border = { fg = "#34393f", bg = "#1e2329" },
  Rule = { fg = "#34393f", bg = "#1e2329" },
  File = { fg = "#e6edf3", bg = "#1e2329" },
  FileMuted = { fg = "#adaeb1", bg = "#1e2329" },
  FileStaged = { fg = "#77c185", bg = "#1e2329" },
  Hunk = { fg = "#adaeb1", bg = "#272b31" },
  HunkCursor = { bg = "#34393f" },
  Filler = { bg = "#272b31" },
  Num = { fg = "#878c92", bg = "#0d1117" },
  NumAdd = { fg = "#2ea043", bg = "#12251d" },
  NumDel = { fg = "#f85149", bg = "#3c1e21" },
  Add = { bg = "#12251d" },
  Del = { bg = "#3c1e21" },
  AddWord = { bg = "#1f5a34" },
  DelWord = { bg = "#6e2a2e" },
  CtxCursor = { bg = "#1e2329" },
  AddCursor = { bg = "#1c3a2c" },
  DelCursor = { bg = "#57292d" },
  Rail = { fg = "#43484e", bg = "#1e2329" },
  RailAdd = { fg = "#244f32", bg = "#1e2329" },
  RailDel = { fg = "#6a3334", bg = "#1e2329" },
  RailActive = { fg = "#878c92", bg = "#1e2329" },
  RailAddActive = { fg = "#2ea043", bg = "#1e2329" },
  RailDelActive = { fg = "#f85149", bg = "#1e2329" },
  StatAdd = { fg = "#77c185" },
  StatDel = { fg = "#fa8e89" },
  Staged = { fg = "#77c185" },
  Partial = { fg = "#d3ac5f" },
  Muted = { fg = "#878c92" },
}

local function blend(from, to, amount)
  local out = 0
  for shift = 16, 0, -8 do
    local a, b = bit.band(bit.rshift(from, shift), 255), bit.band(bit.rshift(to, shift), 255)
    out = out * 256 + math.floor(a + (b - a) * amount + 0.5)
  end
  return out
end

---The first colour the current scheme gives one of these groups.
local function pick(attr, groups, fallback)
  for _, g in ipairs(groups) do
    local hl = vim.api.nvim_get_hl(0, { name = g, link = false })
    local c = hl[attr]
    if hl.reverse then
      c = hl[attr == "fg" and "bg" or "fg"]
    end
    if c then
      return c
    end
  end
  return fallback
end

---The palette in the current colour scheme's own colours.
local function from_colorscheme()
  local dark = vim.o.background == "dark"
  local own_bg = pick("bg", { "Normal" })
  local bg = own_bg or (dark and 0x101010 or 0xf8f8f8)
  local fg = pick("fg", { "Normal" }, dark and 0xe0e0e0 or 0x202020)
  local green = pick("fg", { "diffAdded", "GitSignsAdd", "Added" }, 0x2ea043)
  local red = pick("fg", { "diffRemoved", "GitSignsDelete", "Removed" }, 0xf85149)
  local amber = pick("fg", { "DiagnosticWarn", "WarningMsg" }, 0xbb8009)
  local muted = pick("fg", { "Comment" }, blend(bg, fg, 0.5))
  local num = pick("fg", { "LineNr" }, muted)
  local function tint(n)
    return blend(bg, fg, n)
  end
  local panel, bar = tint(0.04), tint(0.09)
  return {
    -- No background of its own keeps a transparent editor transparent.
    Normal = { fg = fg, bg = own_bg },
    Panel = { fg = fg, bg = panel },
    Selected = { bg = blend(pick("bg", { "Visual" }, tint(0.2)), fg, 0.12), bold = true },
    SelectedInactive = { bg = tint(0.12) },
    Border = { fg = tint(0.18), bg = panel },
    Rule = { fg = tint(0.18), bg = panel },
    File = { fg = fg, bg = panel },
    FileMuted = { fg = muted, bg = panel },
    FileStaged = { fg = green, bg = panel },
    Hunk = { fg = muted, bg = bar },
    HunkCursor = { bg = tint(0.16) },
    Filler = { bg = tint(0.06) },
    Num = { fg = num, bg = own_bg },
    NumAdd = { fg = green, bg = blend(bg, green, 0.2) },
    NumDel = { fg = red, bg = blend(bg, red, 0.2) },
    Add = { bg = blend(bg, green, 0.2) },
    Del = { bg = blend(bg, red, 0.2) },
    AddWord = { bg = blend(bg, green, 0.45) },
    DelWord = { bg = blend(bg, red, 0.45) },
    CtxCursor = { bg = tint(0.08) },
    AddCursor = { bg = blend(bg, green, 0.3) },
    DelCursor = { bg = blend(bg, red, 0.3) },
    Rail = { fg = tint(0.2), bg = panel },
    RailAdd = { fg = blend(bg, green, 0.4), bg = panel },
    RailDel = { fg = blend(bg, red, 0.4), bg = panel },
    RailActive = { fg = blend(bg, fg, 0.55), bg = panel },
    RailAddActive = { fg = green, bg = panel },
    RailDelActive = { fg = red, bg = panel },
    StatAdd = { fg = green },
    StatDel = { fg = red },
    Staged = { fg = green },
    Partial = { fg = amber },
    Muted = { fg = muted },
  }
end

-- Used with the "colorscheme" theme when the terminal has no true colour.
local links = {
  Normal = "Normal", Panel = "NormalFloat", Selected = "Visual", SelectedInactive = "CursorLine", Border = "WinSeparator",
  Rule = "WinSeparator", File = "Title", FileMuted = "Comment",
  FileStaged = "Added", Hunk = "Folded", HunkCursor = "Visual", Filler = "NonText", Num = "LineNr",
  NumAdd = "DiffAdd", NumDel = "DiffDelete", Add = "DiffAdd", Del = "DiffDelete", AddWord = "DiffText",
  DelWord = "DiffText", CtxCursor = "CursorLine", AddCursor = "Visual", DelCursor = "Visual",
  Rail = "LineNr", RailAdd = "Added", RailDel = "Removed", RailActive = "CursorLineNr",
  RailAddActive = "Added", RailDelActive = "Removed", StatAdd = "Added", StatDel = "Removed",
  Staged = "Added", Partial = "Changed", Muted = "Comment",
}

-- Treesitter captures, looked up by longest dotted prefix.
local syntax = {
  ["keyword"] = "#ff7b72", ["operator"] = "#ff7b72", ["function"] = "#d2a8ff", ["constructor"] = "#ffa657",
  ["number"] = "#79c0ff", ["boolean"] = "#79c0ff", ["constant"] = "#79c0ff", ["string"] = "#a5d6ff",
  ["string.escape"] = "#79c0ff", ["character"] = "#a5d6ff", ["comment"] = "#8b949e", ["type"] = "#ffa657",
  ["module"] = "#ffa657", ["property"] = "#79c0ff", ["attribute"] = "#79c0ff", ["tag"] = "#7ee787",
  ["tag.attribute"] = "#79c0ff", ["variable"] = "#e6edf3", ["variable.builtin"] = "#79c0ff",
  ["variable.parameter"] = "#ffa657", ["variable.member"] = "#79c0ff", ["punctuation"] = "#e6edf3",
  ["label"] = "#79c0ff", ["markup.heading"] = "#79c0ff", ["markup.raw"] = "#a5d6ff", ["markup.link"] = "#a5d6ff",
  ["markup.list"] = "#ffa657",
}

local theme = "hunk"

function M.setup(name)
  theme = name
  local palette = hunk
  if name ~= "hunk" then
    palette = vim.o.termguicolors and from_colorscheme() or nil
  end
  for group, def in pairs(palette or hunk) do
    if not palette then
      def = { link = links[group] }
    end
    def = vim.tbl_extend("force", def, { default = false })
    -- A group the user defined themselves in EvilTwinUser<Name> wins.
    if vim.fn.hlexists("EvilTwinUser" .. group) == 1 then
      def = { link = "EvilTwinUser" .. group }
    end
    vim.api.nvim_set_hl(0, "EvilTwin" .. group, def)
  end
  vim.api.nvim_set_hl(0, "EvilTwinHiddenCursor", { blend = 100, nocombine = true })
  for cap, fg in pairs(syntax) do
    vim.api.nvim_set_hl(0, "EvilTwinSyntax." .. cap, { fg = fg, italic = cap == "comment" or nil })
  end
end

---Highlight group for a treesitter capture, or nil to leave it plain.
function M.capture(cap, lang)
  if cap:sub(1, 1) == "_" or cap == "spell" or cap == "nospell" or cap == "conceal" or cap == "none" then
    return nil
  end
  if theme ~= "hunk" then
    return "@" .. cap .. "." .. lang
  end
  while cap do
    if syntax[cap] then
      return "EvilTwinSyntax." .. cap
    end
    cap = cap:match("^(.*)%.[^.]*$")
  end
end

return M
