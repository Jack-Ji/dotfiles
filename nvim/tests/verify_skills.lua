-- Validate repository skill navigation and the executable fixtures it points to.
local tests = vim.fs.dirname(vim.fs.abspath(debug.getinfo(1, "S").source:sub(2)))
local root = vim.fs.dirname(vim.fs.dirname(tests))
local skills = vim.fs.joinpath(root, ".agents", "skills")
local seen, errors, count, links = {}, {}, 0, 0

local function check(ok, file, reason)
  if not ok then errors[#errors + 1] = file .. " - " .. reason end
end

local function inspect(path)
  path = vim.fs.normalize(path)
  if seen[path] then return end
  seen[path] = true
  local body = table.concat(vim.fn.readfile(path), "\n")
  if vim.fs.basename(path) == "SKILL.md" then
    count = count + 1
    local header = body:match("^%-%-%-\n(.-)\n%-%-%-\n") or ""
    local name = header:match("^name:%s*([%w%-]+)\n")
    check(name == vim.fs.basename(vim.fs.dirname(path)), path, "frontmatter name must match directory")
    check(header:match("\ndescription:%s*[>|%-]*%s*[^%s>|%-]"), path, "missing description")
  end
  for href in body:gmatch("%]%(([^%)]+)%)") do
    local ref = href:match("^[^#]+")
    if ref and not ref:match("^%a+:") then
      links = links + 1
      local target = vim.fs.normalize(vim.fs.joinpath(vim.fs.dirname(path), ref))
      if vim.fn.filereadable(target) == 0 then
        check(false, path, "broken link " .. href)
      elseif target:match("%.md$") and vim.fs.relpath(skills, target) then
        inspect(target)
      end
    end
  end
  for fixture in body:gmatch("([%w_%-]+%.[%a]+)") do
    if fixture:match("^verify_") or fixture:match("^mock_") or fixture:match("^test_helpers%.") then
      check(vim.fn.filereadable(vim.fs.joinpath(tests, fixture)) == 1, path, "missing fixture " .. fixture)
    end
  end
end

local entry = vim.fs.joinpath(skills, "inkstone-dev", "SKILL.md")
inspect(entry)
for dir, kind in vim.fs.dir(skills) do
  if kind == "directory" and (dir:match("^inkstone%-") or dir == "kaiju-upstream-sync") then
    local base = vim.fs.joinpath(skills, dir)
    check(seen[vim.fs.normalize(vim.fs.joinpath(base, "SKILL.md"))], dir, "unreachable from inkstone-dev")
    for rel, ty in vim.fs.dir(base, { depth = math.huge }) do
      local path = vim.fs.normalize(vim.fs.joinpath(base, rel))
      if ty == "file" and rel:match("%.md$") then
        check(seen[path], rel, "unlinked skill document")
      elseif ty == "file" and rel:match("%.lua$") then
        local chunk, err = loadfile(path)
        check(chunk, rel, tostring(err))
      end
    end
  end
end
for _, err in ipairs(errors) do io.stderr:write("FAIL: " .. err .. "\n") end
print(string.format("Skill navigation: %d skills, %d links, %d failures", count, links, #errors))
if #errors > 0 then os.exit(1) end
