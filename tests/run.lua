-- Offline test runner (Lua 5.1 / LuaJIT, no dependencies). From the repo root:
--   luajit tests/run.lua
local testDir = (arg and arg[0] or ""):match("^(.*[/\\])") or "./"

local T = { testDir = testDir }

local function show(v)
  if type(v) == "string" then
    return string.format("%q", v)
  end
  return tostring(v)
end

local function deepEqual(a, b)
  if type(a) ~= type(b) then
    return false
  end
  if type(a) ~= "table" then
    return a == b
  end
  for k, v in pairs(a) do
    if not deepEqual(v, b[k]) then
      return false
    end
  end
  for k in pairs(b) do
    if a[k] == nil then
      return false
    end
  end
  return true
end

local function dump(v, indent)
  indent = indent or ""
  if type(v) ~= "table" then
    return show(v)
  end
  local keys = {}
  for k in pairs(v) do
    keys[#keys + 1] = k
  end
  table.sort(keys, function(x, y) return tostring(x) < tostring(y) end)
  local parts = {}
  for _, k in ipairs(keys) do
    parts[#parts + 1] = indent .. "  [" .. show(k) .. "] = " .. dump(v[k], indent .. "  ")
  end
  return "{\n" .. table.concat(parts, ",\n") .. "\n" .. indent .. "}"
end

function T.eq(actual, expected, msg)
  if not deepEqual(actual, expected) then
    error((msg and msg .. ": " or "") .. "expected " .. dump(expected) .. ", got " .. dump(actual), 2)
  end
end

function T.ok(value, msg)
  if not value then
    error(msg or "expected a true value", 2)
  end
end

local files = { "test_healranks.lua" }
local passed, failed = 0, 0
for _, file in ipairs(files) do
  local suite = assert(loadfile(testDir .. file))(T)
  local names = {}
  for name in pairs(suite) do
    names[#names + 1] = name
  end
  table.sort(names)
  for _, name in ipairs(names) do
    local ok, err = pcall(suite[name])
    if ok then
      passed = passed + 1
    else
      failed = failed + 1
      print("FAIL " .. file .. " :: " .. name .. "\n  " .. tostring(err))
    end
  end
end
print(string.format("%d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
