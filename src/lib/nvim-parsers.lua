-- Run each operation in a fresh headless session. A parser already loaded into
-- Neovim cannot be replaced in that session merely by updating its file on disk.
local M = {}

local function runtime_languages()
  local languages = {}
  for _, path in ipairs(vim.api.nvim_get_runtime_file("parser/*", true)) do
    local lang = path:match("/parser/([^/]+)%.so$")
    if lang then
      languages[lang] = true
    end
  end
  return languages
end

function M.sync()
  local ts = require("nvim-treesitter")
  local timeout = 300000
  assert(ts.update(nil, { summary = true }):wait(timeout), "Tree-sitter parser update failed")

  local managed = {}
  for _, lang in ipairs(ts.get_installed("parsers")) do
    managed[lang] = true
  end
  -- Bundled parsers (notably Vimscript) can be older than plugin queries and
  -- are not necessarily included in TSUpdate. Install the managed version.
  local runtime = runtime_languages()
  local missing = {}
  for _, lang in ipairs(ts.get_available()) do
    if runtime[lang] and not managed[lang] then
      missing[#missing + 1] = lang
    end
  end
  table.sort(missing)
  if #missing > 0 then
    assert(ts.install(missing, { force = true, summary = true }):wait(timeout),
      "Tree-sitter parser installation failed: " .. table.concat(missing, ", "))
  end
end

function M.verify()
  local languages = runtime_languages()
  for _, lang in ipairs(require("nvim-treesitter").get_installed("parsers")) do
    languages[lang] = true
  end
  for lang in pairs(languages) do
    local ok, loaded, reason = pcall(vim.treesitter.language.add, lang)
    assert(ok and loaded, "Tree-sitter parser unavailable: " .. lang .. " (" .. tostring(reason or loaded) .. ")")
  end

  -- Compile effective queries (including inherited/extended queries), not
  -- individual .scm files. Ignore query-only languages without a parser.
  local checked = {}
  for _, path in ipairs(vim.api.nvim_get_runtime_file("queries/*/*.scm", true)) do
    local lang, query = path:match("/queries/([^/]+)/([^/]+)%.scm$")
    if lang and languages[lang] and not checked[lang .. "/" .. query] then
      local key = lang .. "/" .. query
      checked[key] = true
      local ok, err = pcall(vim.treesitter.query.get, lang, query)
      assert(ok, "Tree-sitter query failed: " .. key .. "\n" .. tostring(err))
    end
  end
end

return M
