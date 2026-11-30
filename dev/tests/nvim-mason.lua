-- Run the real bootstrap Mason script against a deterministic fake registry.
local script = assert(arg[1], "expected Mason bootstrap script path")

local function run(scenario)
  local now = 0
  local ready = false
  local configured = false
  local invoked = false
  local failure_handler
  local failure_summary
  local quit = {}
  local settings = { current = { ensure_installed = {} } }
  local packages = {}

  local function package(name, installed, installing)
    local p = { name = name, installed = installed, installing = installing }
    function p:is_installed()
      return self.installed
    end
    function p:is_installing()
      return self.installing
    end
    packages[name] = p
    return p
  end

  local formatter = package("stylua", false, true)
  local server = package("lua-language-server", scenario == "installed", false)
  local slow = package("marksman", false, false)
  local refresh_callback
  local registry = {
    on = function(_, event, callback)
      assert(event == "package:install:failed")
      failure_handler = callback
    end,
    refresh = function(callback)
      refresh_callback = callback
    end,
    get_all_packages = function()
      assert(ready)
      return { formatter, server, slow }
    end,
    get_package = function(name)
      return assert(packages[name], "unknown package: " .. name)
    end,
  }

  local modules = {
    lazy = {
      load = function(opts)
        for _, plugin in ipairs(opts.plugins) do
          if plugin == "nvim-lspconfig" then
            assert(ready, "LSP configured before registry refresh")
            assert(failure_handler, "failure listener registered too late")
            configured = true
            settings.current.ensure_installed = { "lua_ls@1.2.3", "marksman" }
          end
        end
      end,
    },
    ["mason-registry"] = registry,
    ["mason-lspconfig.settings"] = settings,
    ["mason-lspconfig.mappings"] = {
      get_mason_map = function()
        assert(ready and configured)
        return { lspconfig_to_package = { lua_ls = "lua-language-server", marksman = "marksman" } }
      end,
    },
    ["mason-core.package"] = {
      Parse = function(identifier)
        return identifier:match("^[^@]+")
      end,
    },
    ["mason-lspconfig.features.ensure_installed"] = function()
      assert(configured)
      assert(settings.current.ensure_installed[1] == "lua_ls@1.2.3")
      invoked = true
      if not server.installed and scenario ~= "missing" then
        server.installing = true
      end
      slow.installing = true
    end,
  }

  local function tick()
    if not ready then
      ready = true
      refresh_callback(scenario ~= "registry")
    end
    if now >= 400 then
      formatter.installing = false
      formatter.installed = true
    end
    if now >= 600 and server.installing then
      server.installing = false
      if scenario == "failure" then
        failure_handler(server, "download failed")
      else
        server.installed = true
      end
    end
    if now >= 1600 and slow.installing then
      slow.installing = false
      slow.installed = true
    end
  end

  local env = setmetatable({
    require = function(name)
      return assert(modules[name], "unexpected require: " .. name)
    end,
    LazyVim = {
      opts = function(name)
        assert(name == "mason.nvim")
        return { ensure_installed = { "stylua" } }
      end,
    },
    vim = {
      uv = { now = function() return now end },
      wait = function(timeout, predicate, interval)
        local deadline = now + timeout
        repeat
          if predicate() then
            return true
          end
          now = now + interval
          tick()
        until now >= deadline
        return false
      end,
      env = { DOTFILES_NVIM_FAILURE_FILE = "fake" },
      api = { nvim_err_writeln = function() end },
      fn = {
        writefile = function(lines, path)
          assert(path == "fake")
          failure_summary = lines[1]
          return 0
        end,
      },
      cmd = function(command)
        assert(command == "cquit 1")
        error(quit)
      end,
    },
  }, { __index = _G })

  local ok, err = pcall(setfenv(assert(loadfile(script)), env))
  if scenario == "registry" then
    assert(not ok and err == quit)
    assert(not configured and not invoked)
    assert(failure_summary:find("Registry:", 1, true))
    return
  end

  assert(configured and invoked, "LSP configuration/installer was skipped")
  assert(formatter.installed and slow.installed, "other installs were cancelled")
  if scenario == "success" or scenario == "installed" then
    assert(ok, tostring(err))
    assert(server.installed and not failure_summary)
  else
    assert(not ok and err == quit, tostring(err))
    assert(failure_summary:find("Missing: lua-language-server.", 1, true))
    if scenario == "failure" then
      assert(failure_summary:find("lua-language-server (download failed)", 1, true))
      assert(not failure_summary:find("Timed out.", 1, true))
    else
      assert(failure_summary:find("Timed out.", 1, true))
    end
  end
end

for _, scenario in ipairs({ "success", "installed", "failure", "missing", "registry" }) do
  run(scenario)
end
print("Mason bootstrap scenarios passed")
