-- HealRanks' pure logic: no WoW API calls, unit-tested (addon/tests/test_healranks.lua).
local _, ns = ...
local R = {}
ns.Ranks = R

-- Hover keys: key k is the number key k and casts through the button HealRanks<k>.
R.MAX_SLOTS = 9
R.DEFAULT_COUNT = 3
R.GCD = 1.5 -- a cast shorter than the global cooldown still costs a full GCD

-- When the stack shows (a state driver rule each), in the options' order. Unlocked, it always shows.
R.SHOW_MODES = {
  { key = "always", label = "Always", rule = "show" },
  { key = "group", label = "In a party or raid", rule = "[group] show; hide" },
  { key = "party", label = "In a party, not in a raid", rule = "[group:raid] hide; [group] show; hide" },
  { key = "groupcombat", label = "In a party or raid, only in combat", rule = "[group,combat] show; hide" },
  { key = "combat", label = "In combat", rule = "[combat] show; hide" },
  { key = "never", label = "Never (keys keep casting your picks)", rule = "hide" },
}
R.DEFAULT_SHOW = "group"

function R.ShowMode(key)
  for _, m in ipairs(R.SHOW_MODES) do
    if m.key == key then
      return m
    end
  end
  return nil
end

-- The visibility rule for the stack.
function R.VisibilityRule(show, locked, hasRanks)
  if not hasRanks then
    return "hide"
  end
  if not locked then
    return "show" -- being placed
  end
  local m = R.ShowMode(show) or R.ShowMode(R.DEFAULT_SHOW)
  return m.rule
end

-- A key count from saved data or the options: a whole number from 1 to MAX_SLOTS.
function R.ClampCount(n)
  n = tonumber(n)
  if not n then
    return R.DEFAULT_COUNT
  end
  return math.max(1, math.min(R.MAX_SLOTS, math.floor(n)))
end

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

-- How far below the top rank each key's first-use pick is: key 1 three below (a cheap heal), key
-- 2 two below (the usual tank heal), key 3 and any further key the top rank. A key's default
-- doesn't depend on the key count, so changing the count never moves a key the player didn't pick.
local DEFAULT_BELOW_TOP = { 3, 2 }

-- First-use picks for keys 1..count over ranks in ascending order; never below rank 1.
function R.DefaultSlots(ranks, count)
  local n = #ranks
  count = R.ClampCount(count)
  if n == 0 then
    return {}
  end
  local out = {}
  for slot = 1, count do
    out[slot] = ranks[math.max(1, n - (DEFAULT_BELOW_TOP[slot] or 0))].id
  end
  return out
end

-- The saved picks for keys 1..count, each kept while it is still a known rank, else that key's
-- default.
function R.ResolveSlots(saved, ranks, count)
  count = R.ClampCount(count)
  local known = {}
  for _, r in ipairs(ranks) do
    known[r.id] = true
  end
  local defaults = R.DefaultSlots(ranks, count)
  local out = {}
  for slot = 1, count do
    local id = type(saved) == "table" and saved[slot]
    out[slot] = (id and known[id]) and id or defaults[slot]
  end
  return out
end

-- "1" for one key, "1-3" for three.
function R.KeyRange(count)
  count = R.ClampCount(count)
  return count == 1 and "1" or ("1-" .. count)
end

-- Whole numbers with no decimals, small ones with `decimals`.
function R.Fmt(n, decimals)
  if type(n) ~= "number" then
    return "?"
  end
  return string.format("%." .. (decimals or 0) .. "f", n)
end
