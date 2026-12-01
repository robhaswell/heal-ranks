-- HealRanks' pure logic: no WoW API calls, unit-tested (addon/tests/test_healranks.lua).
local _, ns = ...
local R = {}
ns.Ranks = R

R.SLOTS = 3 -- hover-cast keys, and the cast buttons HealRanks1..3 behind them
R.GCD = 1.5 -- a cast shorter than the global cooldown still costs a full GCD
R.DEFAULT_KEYS = { "1", "2", "3" }
-- Mouse buttons that also pick a slot on a rank button, besides the hover keys.
R.CLICK_SLOTS = { LeftButton = 1, RightButton = 2, MiddleButton = 3 }

-- The virtual mouse button a picker key binding sends to a rank button.
function R.SlotButton(slot)
  return "HealRanksSlot" .. slot
end

local function number(s)
  if not s then
    return nil
  end
  return tonumber((s:gsub(",", "")))
end

-- "Heals a friendly target for 718 to 817." -> 718, 817 (thousands separators dropped).
-- A single amount ("for 718.") gives it twice. Nil when the text has no amount.
function R.ParseHeal(desc)
  if type(desc) ~= "string" then
    return nil
  end
  local a, b = desc:match("(%d[%d,]*) to (%d[%d,]*)")
  if a then
    return number(a), number(b)
  end
  a = desc:match("for (%d[%d,]*)")
  if a then
    return number(a), number(a)
  end
  return nil
end

-- "Rank 3" -> 3; nil without a number.
function R.RankNumber(subName)
  if type(subName) ~= "string" then
    return nil
  end
  return tonumber(subName:match("(%d+)"))
end

-- Average heal, healing per second of casting (at least a GCD) and per mana, from the tooltip's
-- range, the cast time in ms and the mana cost. Nil without a range.
function R.Stats(minHeal, maxHeal, castMs, cost)
  if type(minHeal) ~= "number" or type(maxHeal) ~= "number" then
    return nil
  end
  local avg = (minHeal + maxHeal) / 2
  local s = { min = minHeal, max = maxHeal, avg = avg, cost = cost }
  if type(castMs) == "number" then -- unknown cast time: no per-second figure rather than a wrong one
    s.cast = castMs / 1000
    s.hps = avg / math.max(s.cast, R.GCD)
  end
  if type(cost) == "number" and cost > 0 then
    s.hpm = avg / cost
  end
  return s
end

-- Spellbook entries ({ id, rank }) in rank order; entries without a rank number keep their
-- spellbook order after the numbered ones.
function R.SortRanks(list)
  local order = {}
  for i, r in ipairs(list) do
    order[r] = i
  end
  table.sort(list, function(a, b)
    if a.rank and b.rank and a.rank ~= b.rank then
      return a.rank < b.rank
    end
    if (a.rank ~= nil) ~= (b.rank ~= nil) then
      return a.rank ~= nil
    end
    return order[a] < order[b]
  end)
  return list
end

-- First-use picks for ranks in ascending order: key 1 three below the top (a cheap heal), key 2
-- two below (the usual tank heal), key 3 the top rank.
function R.DefaultSlots(ranks)
  local n = #ranks
  if n == 0 then
    return {}
  end
  local picks = { n - 3, n - 2, n }
  local out = {}
  for slot = 1, R.SLOTS do
    out[slot] = ranks[math.max(1, picks[slot] or n)].id
  end
  return out
end

-- The saved picks, each kept while it is still a known rank, else that slot's default.
function R.ResolveSlots(saved, ranks)
  local known = {}
  for _, r in ipairs(ranks) do
    known[r.id] = true
  end
  local defaults = R.DefaultSlots(ranks)
  local out = {}
  for slot = 1, R.SLOTS do
    local id = type(saved) == "table" and saved[slot]
    out[slot] = (id and known[id]) and id or defaults[slot]
  end
  return out
end

local MODIFIERS = { SHIFT = "s", CTRL = "c", ALT = "a", META = "m" }

-- A binding key the picker can use: modifiers from MODIFIERS, then one key name ("SHIFT-1", "F").
function R.ValidKey(key)
  if type(key) ~= "string" or key == "" then
    return false
  end
  local rest = key
  while true do
    local mod, tail = rest:match("^(%u+)%-(.+)$")
    if not (mod and MODIFIERS[mod]) then
      break
    end
    rest = tail
  end
  return rest ~= "" and not rest:find("-", 1, true) and not MODIFIERS[rest]
end

-- A short label for a binding key: "SHIFT-1" -> "s1", "CTRL-ALT-F" -> "caF".
function R.KeyLabel(key)
  if type(key) ~= "string" or key == "" then
    return "?"
  end
  local prefix = ""
  local rest = key
  while true do
    local mod, tail = rest:match("^(%u+)%-(.+)$")
    if not mod then
      break
    end
    local short = MODIFIERS[mod]
    if not short then
      break
    end
    prefix, rest = prefix .. short, tail
  end
  return prefix .. rest
end

-- Whole numbers with no decimals, small ones with `decimals`.
function R.Fmt(n, decimals)
  if type(n) ~= "number" then
    return "?"
  end
  return string.format("%." .. (decimals or 0) .. "f", n)
end
