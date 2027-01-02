-- Run from a checkout with nvim -l. Only compilation requires the Go toolchain.
local fs, uv, join = vim.fs, vim.uv, vim.fs.joinpath
local script = fs.abspath(debug.getinfo(1, "S").source:sub(2))
local repo = assert(fs.root(script, "AGENTS.md"), "missing Inkstone checkout")
local platform = dofile(join(repo, "nvim/lua/inkstone/core/platform.lua"))
local os_name = platform.is_win and "windows" or platform.is_mac and "darwin" or "linux"

local function env(key)
  local value = vim.trim(vim.env[key] or "")
  if value ~= "" then return value end
end

local function plugins_dir(home)
  local base
  if platform.is_win then
    base = env("APPDATA") and join(env("APPDATA"), "../Local") or env("LOCALAPPDATA") or join(home, "AppData/Local")
  elseif platform.is_mac then
    base = join(home, "Library/Application Support")
  else
    base = env("XDG_CONFIG_HOME") or join(home, ".config")
  end
  return join(base, "KaijuEngine/Editor/plugins")
end

local function options(args)
  local opts = { tags = "debug,editor,filedrop" }
  local i = 1
  while i <= #args do
    local a = args[i]
    local key, value = a:match("^%-%-?([^=]+)=?(.*)$")
    if key == "dry-run" then
      assert(value == "" or value == "true" or value == "false", "invalid dry-run value")
      opts.dry = value ~= "false"
    elseif key == "dir" or key == "plugins-dir" or key == "tags" then
      if value == "" then i = i + 1; value = args[i] end
      assert(value and value ~= "", "missing value for " .. a)
      opts[key] = value
    elseif not key and not opts.source then
      opts.source = a
    else
      error("unexpected argument: " .. a)
    end
    i = i + 1
  end
  return opts
end

local function read(path)
  return table.concat(vim.fn.readfile(path, "b"), "\n")
end

local function write(path, text)
  assert(vim.fn.writefile(vim.split(text, "\n", { plain = true }), path, "b") == 0, path)
end

local function discover(dir)
  local names, imports, additions = {}, {}, {}
  if vim.fn.isdirectory(dir) == 0 then return names, imports, additions end
  for _, name in ipairs(vim.fn.readdir(dir)) do
    local path = join(dir, name)
    local config, mod = join(path, "plugin.json"), join(path, "go.mod")
    if vim.fn.filereadable(config) == 1 and vim.fn.filereadable(mod) == 1 then
      local cfg = vim.json.decode(read(config))
      if cfg.Enabled == true and (not cfg.Type or cfg.Type == "" or cfg.Type == "go")
        and vim.trim(cfg.PackageName or "") ~= "" then
        local module = ("\n" .. read(mod)):match("\n%s*module%s+(%S+)")
        assert(module, "missing module declaration in " .. mod)
        names[#names + 1] = module
        imports[#imports + 1] = "\t_ " .. vim.json.encode(module)
        additions[#additions + 1] = "require " .. module .. " v0.0.0-00010101000000-000000000000"
        additions[#additions + 1] = "replace " .. module .. " => " .. vim.json.encode(path)
      end
    end
  end
  return names, imports, additions
end

local function copy_source(src, dst)
  local function include(rel)
    return rel ~= ".cache" and fs.basename(rel) ~= ".git"
  end
  for rel, kind, err in fs.dir(src, { depth = math.huge, skip = include, err = true, plain = true }) do
    assert(not err, err)
    local target = join(dst, rel)
    if kind == "directory" and include(rel) then
      assert(uv.fs_mkdir(target, 0x1ed))
    elseif kind == "file" and rel ~= "src.zip" then
      assert(uv.fs_copyfile(join(src, rel), target))
    end
  end
end

-- Keep the flag in the packed editor's own MCP rebuild command, too.
local function configure_rebuild(stage)
  local path = join(stage, "editor/editor_plugin_data.go")
  local src = read(path)
  local command = 'gobuild.Command("run", "./generators/embed_src",'
  local start, last = src:find(command, 1, true)
  assert(start and not src:find(command, last + 1, true), "unexpected plugin build command in " .. path)
  local stop = src:find("\n", last, true) or #src + 1
  local line = src:sub(start, stop - 1)
  if line:find('"-buildvcs=false"', 1, true) then return end
  local updated, count = line:gsub('"build",', '"build", "-buildvcs=false",')
  assert(count == 1, "unexpected embed_src arguments in " .. path)
  write(path, src:sub(1, start - 1) .. updated .. src:sub(stop))
end

local function install(tmp, output)
  if not platform.is_win then
    assert(uv.fs_chmod(tmp, 0x1ed))
    return assert(uv.fs_rename(tmp, output))
  end
  local old = tmp .. ".old"
  local exists = uv.fs_stat(output)
  if exists then assert(uv.fs_rename(output, old)) end
  local ok, err = uv.fs_rename(tmp, output)
  if exists then
    if ok then uv.fs_unlink(old) else assert(uv.fs_rename(old, output)) end
  end
  assert(ok, err)
end

local function main(args)
  local opts = options(args)
  local home = assert(uv.os_homedir())
  local dir = fs.abspath(opts.dir or opts.source or env("KAIJU_SOURCE_DIR") or join(home, "dev/kaiju"))
  local src = join(dir, "src")
  assert(vim.fn.filereadable(join(src, "go.mod")) == 1, "Kaiju source not found at " .. src)
  local plugins = fs.normalize(fs.abspath(opts["plugins-dir"] or env("KAIJU_PLUGINS_DIR") or plugins_dir(home)), { plain = true })
  local output = join(dir, platform.is_win and "kaijuengine.com.exe" or "kaijuengine.com")
  local embed = vim.fn.filereadable(join(src, "generators/embed_src/main.go")) == 1
  local names, imports, additions = discover(plugins)
  local modules = "[" .. table.concat(names, " ") .. "]"
  local extra = "// Local enabled native Go plugins\n" .. table.concat(additions, "\n") .. "\n"
  if opts.dry then
    io.write("GOOS=", os_name, "\nKaijuDir=", dir, "\nPluginsDir=", plugins, "\nOutputBinary=", output,
      "\nBuildTags=", opts.tags, "\nUseEmbedSrc=", tostring(embed), "\nEnabledLocalGoPlugins=", modules, "\n")
    if #names > 0 then io.write("--- go.mod additions ---\n", extra) end
    return
  end

  local go = vim.fn.exepath("go")
  assert(go ~= "", "go command not found in PATH")
  local stage = vim.fn.tempname()
  local tmp = output .. "." .. uv.os_getpid() .. ".tmp"
  local function run(...)
    local result = vim.system({ go, ... }, {
      cwd = stage, env = { GOWORK = "off", CGO_ENABLED = env("KAIJU_CGO_ENABLED") },
    }):wait()
    io.stdout:write(result.stdout or "")
    io.stderr:write(result.stderr or "")
    assert(result.code == 0 and result.signal == 0, "go " .. (...) .. " failed")
  end
  assert(uv.fs_mkdir(stage, 0x1ed))
  local ok, err = pcall(function()
    copy_source(src, stage)
    if embed then configure_rebuild(stage) end
    write(join(stage, "editor_plugin_registry.go"), "// Code generated by rebuild_kaiju_editor.lua; DO NOT EDIT.\n\npackage main\n\nimport (\n"
      .. table.concat(imports, "\n") .. "\n)\n")
    if #names > 0 then
      local mod = join(stage, "go.mod")
      write(mod, read(mod):gsub("[\r\n]+$", "") .. "\n\n" .. extra)
    end
    print("Enabled local Go plugins: " .. modules)
    run("mod", "tidy", "-e")
    local tags = "-tags=" .. opts.tags
    if embed then
      run("run", "./generators/embed_src", tags, "build", "-buildvcs=false", "-o", tmp, ".")
    else
      run("build", "-buildvcs=false", tags, "-o", tmp, ".")
    end
    install(tmp, output)
  end)
  if not ok then uv.fs_unlink(tmp) end
  fs.rm(stage, { recursive = true })
  assert(ok, err)
  print("Rebuilt " .. output)
end

main(... or arg)
