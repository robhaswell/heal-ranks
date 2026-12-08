-- HealRanks' pure logic: no WoW API calls, unit-tested (addon/tests/test_healranks.lua).
local _, ns = ...
local R = {}
ns.Ranks = R

-- Keys: key k is the number key k and casts through the button HealRanks<k>.
R.MAX_SLOTS = 9
R.DEFAULT_COUNT = 3
R.GCD = 1.5 -- a cast shorter than the global cooldown still costs a full GCD

-- Spells shown on first use, by class: rank 1 spell IDs (their names find every rank in the
-- spellbook). Other classes start with none and pick theirs in the options.
R.DEFAULT_SPELLS = {
  SHAMAN = { 331 }, -- Healing Wave
  PRIEST = { 2061, 2060, 2054 }, -- Flash Heal, Greater Heal, Heal
  PALADIN = { 635, 19750 }, -- Holy Light, Flash of Light
  DRUID = { 5185, 8936 }, -- Healing Touch, Regrowth
}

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

-- The game's own fonts; LibSharedMedia's are added at run time when it is loaded.
R.FONTS = {
  { name = "Friz Quadrata", path = "Fonts\\FRIZQT__.TTF" },
  { name = "Arial Narrow", path = "Fonts\\ARIALN.TTF" },
  { name = "Morpheus", path = "Fonts\\MORPHEUS.TTF" },
  { name = "Skurri", path = "Fonts\\SKURRI.TTF" },
}
R.DEFAULT_FONT = "Friz Quadrata"
R.FONT_SIZES = { min = 8, max = 18, default = 10 }
R.DEFAULT_ALPHA = 1
R.DEFAULT_BG_ALPHA = 0.6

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

local function clamp(n, lo, hi, default)
  n = tonumber(n)
  if not n then
    return default
  end
  return math.max(lo, math.min(hi, n))
end

-- A key count from saved data or the options: a whole number from 1 to MAX_SLOTS.
function R.ClampCount(n)
  return math.floor(clamp(n, 1, R.MAX_SLOTS, R.DEFAULT_COUNT))
end

function R.ClampFontSize(n)
  return math.floor(clamp(n, R.FONT_SIZES.min, R.FONT_SIZES.max, R.FONT_SIZES.default))
end

-- An opacity from 0 (or `lo`) to 1, in steps of 0.05.
function R.ClampAlpha(a, lo, default)
  a = clamp(a, lo or 0, 1, default)
  return math.floor(a * 20 + 0.5) / 20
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

-- Words after "for N" that make N a duration, distance or percentage, not an amount.
local NOT_AMOUNTS = { sec = true, secs = true, seconds = true, min = true, mins = true, minutes = true, hour = true,
  hours = true, hr = true, yd = true, yds = true, yard = true, yards = true }

-- The amount a spell's text gives: min, max and, for an over-time effect, its seconds.
-- "Heals a friendly target for 718 to 817." -> 718, 817
-- "...causing 29 to 34 Holy damage ... healing all party members ... for 52 to 60." -> 52, 60
-- "Causes 15 to 17 Nature damage." -> 15, 17
-- "Heals the target of 290 damage over 15 sec." -> 290, 290, 15
-- "Heals a friendly target for 500." -> 500, 500
-- A range after "for" wins (Holy Nova: its heal, not its damage), then any range, then an
-- over-time total (a direct range wins over it: Regrowth's direct heal), then "for N" when N isn't a
-- duration or distance ("for 30 min" is not an amount). Thousands separators are dropped. Nil when
-- the text has no amount.
function R.ParseAmount(desc)
  if type(desc) ~= "string" then
    return nil
  end
  local a, b = desc:match("for (%d[%d,]*) to (%d[%d,]*)")
  if not a then
    a, b = desc:match("(%d[%d,]*) to (%d[%d,]*)")
  end
  if a then
    return number(a), number(b)
  end
  local total, secs = desc:match("(%d[%d,]*)%D-over (%d+%.?%d*) sec")
  if total then
    return number(total), number(total), tonumber(secs)
  end
  for n, pct, word in desc:gmatch("for (%d[%d,]*)(%%?)%s*(%a*)") do
    if pct == "" and not NOT_AMOUNTS[word:lower()] then
      return number(n), number(n)
    end
  end
  return nil
end

-- A spell that jumps between targets: how many it hits and each jump's share of the one before.
-- "...jumps to heal additional nearby targets. ... Each jump is 50% as effective as the previous
-- target. Heals 3 total targets." -> 3, 0.5 (Forever's Chain Heal)
-- "Each jump reduces the effectiveness of the heal by 50%." / "Each jump reduces the damage by 30%." -> 0.5 / 0.7
-- A count without a stated falloff counts every target in full. Nil unless it hits 2 or more.
function R.ParseJumps(desc)
  if type(desc) ~= "string" then
    return nil
  end
  local targets = tonumber(desc:match("(%d+) total targets"))
  if not targets or targets < 2 then
    return nil
  end
  local factor = 1
  local share = desc:match("[Jj]ump[^.]-(%d+)%% as effective")
  local cut = desc:match("[Jj]ump[^.]-reduces[^.]- by (%d+)%%")
  if share then
    factor = tonumber(share) / 100
  elseif cut then
    factor = 1 - tonumber(cut) / 100
  end
  return targets, factor
end

-- Every target's share added up: 3 targets at 50% a jump -> 1 + 0.5 + 0.25.
function R.JumpTotal(targets, factor)
  local total, share = 0, 1
  for _ = 1, targets do
    total = total + share
    share = share * factor
  end
  return total
end

local HEAL_WORDS = { heal = true, heals = true, healed = true, healing = true }

-- Whether a spell's text talks about healing ("health" doesn't count).
function R.IsHealText(desc)
  if type(desc) ~= "string" then
    return false
  end
  for word in desc:lower():gmatch("%a+") do
    if HEAL_WORDS[word] then
      return true
    end
  end
  return false
end

-- "Rank 3" -> 3; nil without a number.
function R.RankNumber(subName)
  if type(subName) ~= "string" then
    return nil
  end
  return tonumber(subName:match("(%d+)"))
end

-- Average amount, amount per second of casting (at least a GCD) and per mana, from the text's
-- range, the cast time in ms and the mana cost. `over`: an over-time effect's seconds (the
-- average is its total). `targets`, `factor`: a jumping spell's (R.ParseJumps); its per-second and
-- per-mana figures count every target hit (`total`), its average stays the first target's. Nil
-- without a range.
function R.Stats(minAmount, maxAmount, castMs, cost, over, targets, factor)
  if type(minAmount) ~= "number" or type(maxAmount) ~= "number" then
    return nil
  end
  local avg = (minAmount + maxAmount) / 2
  local s = { min = minAmount, max = maxAmount, avg = avg, total = avg, cost = cost, over = over }
  if type(targets) == "number" and targets >= 2 and type(factor) == "number" then
    s.targets, s.factor = targets, factor
    s.total = avg * R.JumpTotal(targets, factor)
  end
  if type(castMs) == "number" then -- unknown cast time: no per-second figure rather than a wrong one
    s.cast = castMs / 1000
    s.hps = s.total / math.max(s.cast, R.GCD)
  end
  if type(cost) == "number" and cost > 0 then
    s.hpm = s.total / cost
  end
  return s
end

-- Inside dungeons and raids Forever's spell text overstates low ranks (it leaves out the penalty for ranks
-- learned far below your level; the heals themselves don't change: seen 2026-12-08, Ragefire Chasm). So each
-- rank's amount read outside is remembered per level and bonus healing (one set per gear and buff state,
-- shared by every spell), and used inside. A talent or percentage effect that changes heals without
-- changing bonus healing isn't told apart.
R.MAX_READING_SETS = 12

-- The key for a set of readings: level and bonus healing. Nil unless both are known.
function R.StatKey(level, healing)
  if type(level) ~= "number" or type(healing) ~= "number" then
    return nil
  end
  return level .. ":" .. healing
end

-- Remember one rank's outside amount in the set for `key` (level, healing).
-- store: [key] = { n, level, healing, spells = { [id] = { min, max } } }; n orders the sets by last
-- use (a counter, so there are no ties). Keeps the `max` sets used last.
function R.RememberReading(store, key, level, healing, id, minAmount, maxAmount, n, max)
  local set = store[key]
  if type(set) ~= "table" or type(set.spells) ~= "table" then
    set = { spells = {} }
    store[key] = set
  end
  set.n, set.level, set.healing = n, level, healing
  set.spells[id] = { minAmount, maxAmount }
  local count, oldestKey, oldestN = 0, nil, nil
  for k, s in pairs(store) do
    count = count + 1
    local sn = type(s) == "table" and tonumber(s.n) or 0
    if k ~= key and (oldestN == nil or sn < oldestN) then
      oldestKey, oldestN = k, sn
    end
  end
  if count > (max or R.MAX_READING_SETS) and oldestKey then
    store[oldestKey] = nil
  end
end

-- A remembered amount for a rank: min, max, "same" (the set for `key`) or "other", and that set's
-- key. "other" is the best set that has the rank: this level first, then the closest bonus healing,
-- then the one used last. Nil when there is none. A nil key never matches "same".
function R.LookupReading(store, key, id, level, healing)
  local set = key and store[key]
  local r = type(set) == "table" and type(set.spells) == "table" and set.spells[id]
  if type(r) == "table" and r[1] then
    return r[1], r[2], "same", key
  end
  local best, bestKey, bestScore
  for k, s in pairs(store) do
    local x = type(s) == "table" and type(s.spells) == "table" and s.spells[id]
    if type(x) == "table" and x[1] then
      local gap = (type(healing) == "number" and type(s.healing) == "number") and math.abs(s.healing - healing) or 1e6
      -- compared in order: level, healing gap, last use
      local score = { s.level == level and 1 or 0, -gap, tonumber(s.n) or 0 }
      local better = bestScore == nil
      if not better then
        for i = 1, 3 do
          if score[i] ~= bestScore[i] then
            better = score[i] > bestScore[i]
            break
          end
        end
      end
      if better then
        best, bestKey, bestScore = x, k, score
      end
    end
  end
  if best then
    return best[1], best[2], "other", bestKey
  end
  return nil
end

-- Outside, a rank's amount is close to a straight line in bonus healing at one level (base + slope x
-- healing; the low-rank penalty shrinks the slope, and it depends on level). R.FitReading works the
-- amount at `healing` out from the readings at `level` with different bonus healing values. It returns
-- nil when there are fewer than 2, when they span less than FIT_MIN_SPREAD bonus healing (the text's
-- rounding would swamp the slope), when `healing` lies more than the span beyond them, when a slope is
-- negative, when (3 or more readings) one is off the line by more than FIT_TOLERANCE (a percentage
-- effect, a talent or buff, was different, so the line isn't to be trusted), or when the result is not
-- 0 < min <= max.
R.FIT_TOLERANCE = { abs = 2, rel = 0.03 }
R.FIT_MIN_SPREAD = 20

-- Whether an amount agrees with an expected one, within FIT_TOLERANCE.
function R.Agrees(amount, expected)
  return type(amount) == "number" and type(expected) == "number"
    and math.abs(amount - expected) <= math.max(R.FIT_TOLERANCE.abs, R.FIT_TOLERANCE.rel * expected)
end

local function fitLine(xs, ys)
  local n, sx, sy = #xs, 0, 0
  for i = 1, n do
    sx, sy = sx + xs[i], sy + ys[i]
  end
  local mx, my = sx / n, sy / n
  local sxx, sxy = 0, 0
  for i = 1, n do
    sxx = sxx + (xs[i] - mx) ^ 2
    sxy = sxy + (xs[i] - mx) * (ys[i] - my)
  end
  local slope = sxy / sxx
  return my - slope * mx, slope
end

-- On success: { min, max, n (readings), low, high (their bonus healing), keys (the sets used) }.
function R.FitReading(store, id, level, healing)
  if type(level) ~= "number" or type(healing) ~= "number" then
    return nil
  end
  local byHealing = {} -- [healing] = { lo, hi, n, key }: the reading used last for each healing value
  for key, s in pairs(store) do
    local x = type(s) == "table" and type(s.spells) == "table" and s.spells[id]
    if type(x) == "table" and type(x[1]) == "number" and type(x[2]) == "number" and s.level == level
      and type(s.healing) == "number" then
      local had = byHealing[s.healing]
      local n = tonumber(s.n) or 0
      if not had or n > had[3] then
        byHealing[s.healing] = { x[1], x[2], n, key }
      end
    end
  end
  local xs, los, his, keys = {}, {}, {}, {}
  for h, r in pairs(byHealing) do
    xs[#xs + 1], los[#los + 1], his[#his + 1], keys[#keys + 1] = h, r[1], r[2], r[4]
  end
  if #xs < 2 then
    return nil
  end
  local lowest, highest = math.huge, -math.huge
  for _, h in ipairs(xs) do
    lowest, highest = math.min(lowest, h), math.max(highest, h)
  end
  local spread = highest - lowest
  if spread < R.FIT_MIN_SPREAD or healing < lowest - spread or healing > highest + spread then
    return nil
  end
  local out = {}
  for k, ys in ipairs({ los, his }) do
    local a, b = fitLine(xs, ys)
    if b < 0 then
      return nil
    end
    if #xs >= 3 then
      for i = 1, #xs do
        if not R.Agrees(ys[i], a + b * xs[i]) then
          return nil
        end
      end
    end
    out[k] = math.floor(a + b * healing + 0.5)
  end
  if out[1] <= 0 or out[1] > out[2] then
    return nil
  end
  return { min = out[1], max = out[2], n = #xs, low = lowest, high = highest, keys = keys }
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

-- Spellbook entries ({ id, name, rank }) grouped into ranked spells: names with at least one rank
-- number ("Rank 1"), each with all its entries in rank order (one whose rank text hasn't loaded
-- comes after the numbered ones, rank nil), the spells in spellbook order. Returns
-- { order = { name, ... }, byName = { [name] = { name, ranks = { { id, rank }, ... } } } }.
function R.GroupSpells(entries)
  local all, order, ranked = {}, {}, {}
  for _, e in ipairs(entries) do
    if e.name then
      if not all[e.name] then
        all[e.name] = {}
        order[#order + 1] = e.name
      end
      table.insert(all[e.name], { id = e.id, rank = e.rank })
      ranked[e.name] = ranked[e.name] or e.rank ~= nil
    end
  end
  local out = { order = {}, byName = {} }
  for _, name in ipairs(order) do
    if ranked[name] then
      out.order[#out.order + 1] = name
      out.byName[name] = { name = name, ranks = R.SortRanks(all[name]) }
    end
  end
  return out
end

-- How far below the top rank each key's first-use pick is: key 1 three below (a cheap heal), key
-- 2 two below (the usual tank heal), key 3 and any further key the top rank. A key's default
-- doesn't depend on the key count, so changing the count never moves a key the player didn't pick.
local DEFAULT_BELOW_TOP = { 3, 2 }

-- First-use picks for keys 1..count over one spell's ranks in ascending order; never below rank 1.
function R.DefaultSlots(ranks, count)
  local n = #(ranks or {})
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

-- The saved picks for keys 1..count, each kept while the player still knows that spell ID
-- (`known`: a set), else that key's default from `defaults`.
function R.ResolveSlots(saved, known, defaults, count)
  count = R.ClampCount(count)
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

-- Text columns after the key badges at font size 10: width and the gap before each (sized for
-- "R10", "1334", "1059/s", "12.34/m"). Everything scales with the font size.
local COLUMNS = {
  { key = "rankText", w = 24, gap = 4, justify = "LEFT" },
  { key = "avgText", w = 36, gap = 0, justify = "RIGHT" },
  { key = "hpsText", w = 46, gap = 8, justify = "RIGHT" },
  { key = "hpmText", w = 46, gap = 8, justify = "RIGHT" },
}

-- One spell column's geometry for `count` keys at `fontSize`: row height, badge width, the text
-- columns' x and width, and the column's width.
function R.Layout(count, fontSize)
  count = R.ClampCount(count)
  local scale = R.ClampFontSize(fontSize) / 10
  local function px(n)
    return math.ceil(n * scale)
  end
  local out = { rowH = math.max(14, px(18)), badgeW = px(17), columns = {} }
  local x = 2 + count * out.badgeW + 2
  for i, c in ipairs(COLUMNS) do
    x = x + px(c.gap)
    out.columns[i] = { key = c.key, x = x, w = px(c.w), justify = c.justify }
    x = x + px(c.w)
  end
  out.width = x + 6
  return out
end

-- Whole numbers with no decimals, small ones with `decimals`.
function R.Fmt(n, decimals)
  if type(n) ~= "number" then
    return "?"
  end
  return string.format("%." .. (decimals or 0) .. "f", n)
end
