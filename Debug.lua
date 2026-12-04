-- HealRanks debug build (branch `debug`, never released): every time a shown rank's numbers are
-- worked out for the first time in a session or change, record what changed and why in
-- HealRanksDB.debugLog (saved at /reload or logout), and say it in chat when it's a change.
-- `/healranks debug` prints every shown rank's figures with the inputs behind them.
--
-- Each entry: when (clock, t = time()), session (counts logins), why (the events and causes since
-- the last read, with counts), spell, rank, id, first (first read this session), changes ("cost 76
-- -> 40", ...), now (the figures), row (the text the stack drew for it), desc (the spell's text),
-- costs (every GetSpellPowerCost entry), level, healing (bonus healing), buffs (the player's).
-- Read only out of combat, like the stats themselves (values can be secret in combat).

local _, ns = ...
local R = ns.Ranks

local D = {}
ns.Debug = D

local MAX_ENTRIES = 1000
local PREFIX = "|cffff9f40HealRanks debug|r: "
-- The inputs compared between reads; per second and per mana follow from them.
local INPUTS = { "min", "max", "cost", "cast", "over", "targets", "factor", "source" }

local function plain(v)
  if issecretvalue and issecretvalue(v) then
    return nil
  end
  return v
end

local function chat(msg)
  if DEFAULT_CHAT_FRAME then
    DEFAULT_CHAT_FRAME:AddMessage(PREFIX .. msg)
  end
end

local function store()
  if type(HealRanksDB) ~= "table" then
    return nil
  end
  if type(HealRanksDB.debugLog) ~= "table" then
    HealRanksDB.debugLog = {}
  end
  return HealRanksDB.debugLog
end

local function push(entry)
  local log = store()
  if not log then
    return
  end
  log[#log + 1] = entry
  while #log > MAX_ENTRIES do
    table.remove(log, 1)
  end
end

local function num(v, decimals)
  if type(v) == "string" then
    return v
  end
  if type(v) ~= "number" then
    return "-"
  end
  if decimals then
    return R.Fmt(v, decimals)
  end
  return v == math.floor(v) and tostring(v) or R.Fmt(v, 2)
end

-- Every power cost entry the game gives for a spell, as text.
local function costText(id)
  local costs = C_Spell.GetSpellPowerCost and C_Spell.GetSpellPowerCost(id)
  if type(costs) ~= "table" then
    return "none"
  end
  local parts = {}
  for _, c in ipairs(costs) do
    local bits = {}
    for _, k in ipairs({ "name", "type", "cost", "minCost", "costPercent", "costPerSec", "requiredAuraID" }) do
      local v = plain(c[k])
      if v ~= nil and v ~= 0 then
        bits[#bits + 1] = k .. "=" .. tostring(v)
      end
    end
    parts[#parts + 1] = table.concat(bits, " ")
  end
  return #parts > 0 and table.concat(parts, "; ") or "none"
end

local function buffText()
  local get = C_UnitAuras and C_UnitAuras.GetAuraDataByIndex
  if not get then
    return "?"
  end
  local parts = {}
  for i = 1, 40 do
    local a = get("player", i, "HELPFUL")
    if not a then
      break
    end
    local name, id = plain(a.name), plain(a.spellId)
    local stacks = plain(a.applications)
    parts[#parts + 1] = tostring(name or "?") .. " " .. tostring(id or "?")
      .. ((type(stacks) == "number" and stacks > 1) and (" x" .. stacks) or "")
  end
  return table.concat(parts, ", ")
end

local function healingBonus()
  return type(GetSpellBonusHealing) == "function" and plain(GetSpellBonusHealing()) or nil
end

local function figures(s)
  if not s then
    return "no numbers"
  end
  return string.format("%s-%s avg %s%s, %s mana, %s s -> %s/s %s/m", num(s.min), num(s.max), num(s.avg, 0),
    s.targets and string.format(" (all %d targets %s)", s.targets, num(s.total, 0)) or "", num(s.cost),
    num(s.cast, 2), num(s.hps, 0), num(s.hpm, 2)) .. " [" .. (s.source or "live") .. "]"
end
D.Figures = figures

-- What differs between two reads of a rank, as text; empty when nothing does.
function D.Changes(old, new)
  local out = {}
  if not old and not new then
    return out
  end
  if not new then
    out[1] = "numbers lost (kept the old ones on screen)"
    return out
  end
  if not old then
    return out
  end
  for _, k in ipairs(INPUTS) do
    if old[k] ~= new[k] then
      out[#out + 1] = k .. " " .. num(old[k]) .. " -> " .. num(new[k])
    end
  end
  if #out > 0 then
    out[#out + 1] = "per second " .. num(old.hps, 0) .. " -> " .. num(new.hps, 0)
    out[#out + 1] = "per mana " .. num(old.hpm, 2) .. " -> " .. num(new.hpm, 2)
  end
  return out
end

local session = 0

-- A login: a marker entry, so each session's first reads are easy to find.
function D.Login(version)
  local log = store()
  session = 0
  if log then
    for i = #log, 1, -1 do
      if type(log[i].session) == "number" then
        session = log[i].session
        break
      end
    end
  end
  session = session + 1
  push({ clock = date("%Y-%m-%d %H:%M:%S"), t = time(), session = session, login = true, version = version,
    level = plain(UnitLevel("player")), healing = healingBonus(), buffs = buffText() })
end

-- One rank read: `r` is the book entry ({ id, rank }), `spell` its name, `old`/`new` R.Stats (new nil
-- when the read gave nothing), `why` the causes, `row` the stack's text for it. Logs first reads
-- and changes; returns the chat summary of a change, or nil.
function D.Read(spell, r, old, new, first, why, row)
  local changes = D.Changes(old, new)
  if not first and #changes == 0 then
    return nil
  end
  push({
    clock = date("%Y-%m-%d %H:%M:%S"), t = time(), session = session, why = why, spell = spell, rank = r.rank,
    id = r.id, first = first or nil, changes = #changes > 0 and changes or nil, now = figures(new or old),
    row = row, desc = C_Spell.GetSpellDescription and plain(C_Spell.GetSpellDescription(r.id)) or nil,
    costs = costText(r.id), level = plain(UnitLevel("player")), healing = healingBonus(), buffs = buffText(),
    instance = IsInInstance and select(2, IsInInstance()) or nil,
  })
  if first or #changes == 0 then
    return nil
  end
  return spell .. " R" .. tostring(r.rank or "?") .. ": " .. table.concat(changes, ", ")
end

-- The chat line for one read pass's changes.
function D.Report(lines, why)
  if #lines > 0 then
    chat(table.concat(lines, "; ") .. " (after " .. why .. ")")
  end
end

-- `/healranks debug`: every shown rank's figures and inputs in chat.
function D.Dump(shown, stats, rowText)
  local log = store()
  chat(string.format("level %s, bonus healing %s, buffs: %s", tostring(plain(UnitLevel("player")) or "?"),
    tostring(healingBonus() or "?"), buffText()))
  for _, g in ipairs(shown) do
    for _, r in ipairs(g.ranks) do
      chat(string.format("%s R%s (%d): %s | drawn: %s | cost: %s", g.name, tostring(r.rank or "?"), r.id,
        figures(stats[r.id]), rowText(r.id) or "-", costText(r.id)))
    end
  end
  chat(string.format("%d entries in the log (HealRanksDB.debugLog, saved at /reload or logout).", log and #log or 0))
end
