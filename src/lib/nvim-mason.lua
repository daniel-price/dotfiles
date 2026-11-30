-- Wait for LazyVim's Mason installations during headless bootstrap.
-- Mason installs asynchronously; quitting before they settle aborts other packages.
require("lazy").load({ plugins = { "mason.nvim", "mason-lspconfig.nvim", "nvim-treesitter" } })

local registry = require("mason-registry")
local expected = {}
for _, name in ipairs(LazyVim.opts("mason.nvim").ensure_installed or {}) do
  expected[name] = true
end
local failed = {}
local all_packages
local registry_error
local deadline = vim.uv.now() + 600000

registry:on("package:install:failed", function(package, err)
  failed[package.name] = tostring(err or "installation failed")
end)

-- LazyVim refreshes the registry asynchronously before scheduling installations.
-- Wait for the registry as well, so a fresh machine cannot appear idle too early.
registry.refresh(function(success)
  if success == false then
    registry_error = "could not refresh Mason registry"
    return
  end
  local ok, result = pcall(registry.get_all_packages)
  if ok then
    all_packages = result
  else
    registry_error = tostring(result)
  end
end)

local function wait_until(predicate)
  return vim.wait(math.max(0, deadline - vim.uv.now()), predicate, 200)
end

local registry_ready = wait_until(function()
  return all_packages ~= nil or registry_error ~= nil
end)

if registry_ready and not registry_error then
  -- LazyVim computes the LSP installation list in nvim-lspconfig's config,
  -- normally when the first file opens. Loading mason-lspconfig alone does
  -- not run that config. Wait for the registry before resolving server names.
  require("lazy").load({ plugins = { "nvim-lspconfig" } })
  local servers = require("mason-lspconfig.settings").current.ensure_installed
  local mapping = require("mason-lspconfig.mappings").get_mason_map().lspconfig_to_package
  assert(type(servers) == "table" and type(mapping) == "table", "Unsupported Mason LSP configuration API")
  for _, identifier in ipairs(servers) do
    local server = require("mason-core.package").Parse(identifier)
    local name = mapping[server]
    if name then
      expected[name] = true
    else
      failed[identifier] = "LSP server has no Mason package mapping"
    end
  end

  -- mason-lspconfig intentionally skips automatic installation in headless
  -- sessions. Run its configured installer explicitly (including version
  -- suffixes); it skips packages already installed or being installed.
  require("mason-lspconfig.features.ensure_installed")()
end

local function pending()
  local names = {}
  for name in pairs(expected) do
    local ok, package = pcall(registry.get_package, name)
    if not ok then
      failed[name] = "package not found in Mason registry"
    elseif not package:is_installed() and not failed[name] then
      names[#names + 1] = name
    end
  end
  table.sort(names)
  return names
end

local idle_since
local last_progress = vim.uv.now()
local finished = registry_ready and (registry_error ~= nil or wait_until(function()

  local remaining = pending()
  if vim.uv.now() - last_progress >= 10000 then
    io.stderr:write("[nvim] Mason waiting for: " .. (#remaining > 0 and table.concat(remaining, ", ") or "active installations") .. "\n")
    io.stderr:flush()
    last_progress = vim.uv.now()
  end

  -- A failed package is settled, not a reason to cancel the remaining installs.
  if #remaining > 0 then
    idle_since = nil
    return false
  end

  -- Other LazyVim plugins may trigger Mason installs beyond ensure_installed
  -- (e.g. tree-sitter-cli). Do not terminate those jobs either.
  for _, package in ipairs(all_packages) do
    if package:is_installing() then
      idle_since = nil
      return false
    end
  end

  -- Let deferred install callbacks run before declaring the session idle.
  idle_since = idle_since or vim.uv.now()
  return vim.uv.now() - idle_since >= 1000
end))

local missing = {}
if all_packages then
  for name in pairs(expected) do
    local ok, package = pcall(registry.get_package, name)
    if not ok or not package:is_installed() then
      missing[#missing + 1] = name
    end
  end
end

if not finished or registry_error or next(failed) or #missing > 0 then
  local failures = {}
  for name, reason in pairs(failed) do
    failures[#failures + 1] = name .. " (" .. reason .. ")"
  end
  table.sort(failures)
  table.sort(missing)
  local details = {}
  if registry_error then
    details[#details + 1] = "Registry: " .. registry_error .. "."
  end
  if #failures > 0 then
    details[#details + 1] = "Failed: " .. table.concat(failures, ", ") .. "."
  end
  if #missing > 0 then
    details[#details + 1] = "Missing: " .. table.concat(missing, ", ") .. "."
  end
  if not finished then
    details[#details + 1] = "Timed out."
  end
  vim.api.nvim_err_writeln(
    "Mason installations did not complete. "
      .. table.concat(details, " ")
      .. " See :MasonLog for installer errors."
  )
  -- Bootstrap reads this outside the captured Neovim output so quiet runs can
  -- name the failed packages on the terminal without parsing installer logs.
  if vim.env.DOTFILES_NVIM_FAILURE_FILE and #details > 0 then
    vim.fn.writefile({ table.concat(details, " ") }, vim.env.DOTFILES_NVIM_FAILURE_FILE)
  end
  vim.cmd("cquit 1")
end
