-- Minimal test runner for the pure-Lua parts of the addon.
-- Usage (from repo root):  luajit tests/run.lua
local ADDON_DIR = "MirabellasCalendar/"
local ns = {}

local function load(path)
  local chunk = assert(loadfile(ADDON_DIR .. path))
  chunk("MirabellasCalendar", ns)
end

load("Data/Util.lua")
load("Data/Recurrence.lua")
load("Data/Signups.lua")
load("Data/Model.lua")
load("Data/Activities.lua")

local passed, failed = 0, 0
local current = ""

local T = {}
function T.eq(actual, expected, msg)
  if actual ~= expected then
    error(string.format("%s: expected %s, got %s", msg or "eq", tostring(expected), tostring(actual)), 2)
  end
end
function T.same(actual, expected, msg)
  local a = table.concat(actual, ",")
  local e = table.concat(expected, ",")
  if a ~= e then error(string.format("%s:\n  expected {%s}\n  got      {%s}", msg or "same", e, a), 2) end
end
function T.ok(v, msg) if not v then error(msg or "expected truthy", 2) end end

function T.describe(name, fn) current = name; fn() end
function T.it(name, fn)
  local ok, err = pcall(fn)
  if ok then
    passed = passed + 1
  else
    failed = failed + 1
    print(string.format("FAIL  %s > %s\n      %s", current, name, err))
  end
end

for _, spec in ipairs({ "util_spec", "recurrence_spec", "signups_spec", "model_spec", "activities_spec" }) do
  local chunk = assert(loadfile("tests/" .. spec .. ".lua"))
  chunk(T, ns)
end

print(string.format("%d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
