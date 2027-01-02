local script = assert(arg[1], "expected parser helper script path")

local function run(scenario)
  local events = {}
  local function event(name)
    events[#events + 1] = name
  end
  local function task(name, result)
    return {
      wait = function(_, timeout)
        assert(timeout == 300000)
        event(name)
        return result
      end,
    }
  end

  package.loaded["nvim-treesitter"] = {
    update = function(languages, opts)
      assert(languages == nil and opts.summary)
      return task("update", scenario ~= "update-failure")
    end,
    get_installed = function(kind)
      assert(kind == "parsers")
      return { "bash" }
    end,
    get_available = function()
      return { "bash", "vim", "python" }
    end,
    install = function(langs, opts)
      assert(table.concat(langs, ",") == "vim", "only missing supported runtime parsers should be installed")
      assert(opts.force and opts.summary)
      return task("install", scenario ~= "install-failure")
    end,
  }

  vim = {
    api = {
      nvim_get_runtime_file = function(pattern, all)
        assert(all)
        if pattern == "parser/*" then
          return { "/site/parser/bash.so", "/runtime/parser/vim.so" }
        end
        assert(pattern == "queries/*/*.scm")
        return {
          "/site/queries/bash/highlights.scm",
          "/runtime/queries/vim/injections.scm",
          "/plugin/queries/vim/injections.scm",
          "/plugin/queries/ecma/highlights.scm",
        }
      end,
    },
    treesitter = {
      language = {
        add = function(lang)
          if scenario == "missing-parser" and lang == "vim" then
            return false, "missing"
          end
          return true
        end,
      },
      query = {
        get = function(lang, query)
          event(lang .. "/" .. query)
          if scenario == "impossible-pattern" and lang == "vim" then
            error("Impossible pattern: name: (command_name) @_name")
          end
          return {}
        end,
      },
    },
  }

  local parsers = dofile(script)
  local ok, err = pcall(parsers.sync)
  if scenario == "update-failure" then
    assert(not ok and tostring(err):find("parser update failed", 1, true))
    assert(table.concat(events, ",") == "update")
    return
  elseif scenario == "install-failure" then
    assert(not ok and tostring(err):find("parser installation failed: vim", 1, true))
    return
  end
  assert(ok, err)
  assert(table.concat(events, ",") == "update,install")

  ok, err = pcall(parsers.verify)
  if scenario == "missing-parser" then
    assert(not ok and tostring(err):find("parser unavailable: vim", 1, true))
  elseif scenario == "impossible-pattern" then
    assert(not ok and tostring(err):find("query failed: vim/injections", 1, true))
    assert(tostring(err):find("Impossible pattern", 1, true))
  else
    assert(ok, err)
    assert(table.concat(events, ",") == "update,install,bash/highlights,vim/injections")
  end
end

for _, scenario in ipairs({ "success", "update-failure", "install-failure", "missing-parser", "impossible-pattern" }) do
  run(scenario)
end
print("Tree-sitter parser scenarios passed")
