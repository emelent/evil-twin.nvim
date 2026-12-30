local highlights = require("evil-twin.highlights")
local M = {}

---Treesitter highlight spans of a file's text: spans[line] = { {s, e, group} },
---lines counted from 1, columns in bytes from 0. Nil when there is no parser.
function M.spans(path, text)
  local ft = vim.filetype.match({ filename = path, contents = vim.split(text:sub(1, 2000), "\n", { plain = true }) })
  local lang = ft and vim.treesitter.language.get_lang(ft)
  if not lang then
    return nil
  end
  local loaded, added = pcall(vim.treesitter.language.add, lang)
  if not loaded or added == nil or added == false then
    return nil
  end
  local spans = {}
  local ok = pcall(function()
    local parser = assert(vim.treesitter.get_string_parser(text, lang))
    parser:parse(true)
    parser:for_each_tree(function(tree, ltree)
      local l = ltree:lang()
      local query = vim.treesitter.query.get(l, "highlights")
      if not query then
        return
      end
      for id, node in query:iter_captures(tree:root(), text) do
        local group = highlights.capture(query.captures[id], l)
        if group then
          local sr, sc, er, ec = node:range()
          for r = sr, er do
            local e = r == er and ec or -1
            if e ~= 0 then
              spans[r + 1] = spans[r + 1] or {}
              table.insert(spans[r + 1], { r == sr and sc or 0, e, group })
            end
          end
        end
      end
    end)
  end)
  return ok and spans or nil
end

return M
