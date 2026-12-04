-- HealRanks: columns of spell ranks (one per chosen spell) beside the party frames. Hover a rank
-- and press a number key (1 to the number of keys set in the options, default 3) to put that
-- rank on that key, in combat too. Any class; healers start with their main heals shown.
--
-- How it plugs in:
-- * Hidden SecureActionButtons HealRanks1..N (type spell, unit mouseover), each casting one chosen
--   rank by spell ID. "/cast Spell" casts the top rank, so a lower rank needs its spell ID (the
--   path click-cast addons' pinned ranks and Blizzard's rank flyout take).
-- * The player's keys run macros "/click HealRanks1" etc., from an action bar (casting on the unit
--   under the mouse) or as hover keys in a click-cast addon (EllesmereUI, Clique, ...). The options'
--   "Make macros" makes them.
-- * Picking: a rank button's secure OnEnter sets override bindings for the number keys 1..N that
--   click it with a virtual button (HealRanksSlot1..N), its OnLeave / OnHide clears them, and its
--   secure OnClick sets that cast button's "spell" attribute. Restricted snippets may do all of this
--   in combat; insecure code only redraws text and badges (CallMethod "Picked"). Mouse clicks on a
--   rank do nothing.
-- Nothing here casts or clicks by itself: every cast and every pick is one key press.
-- Never call game APIs from a coroutine (there are none here).

local _, ns = ...
local R = ns.Ranks

local SLOT_COLOURS = {
  { 0.30, 0.85, 0.40 }, { 0.30, 0.60, 1.00 }, { 1.00, 0.60, 0.20 }, { 0.85, 0.40, 0.90 }, { 1.00, 0.85, 0.25 },
  { 0.30, 0.85, 0.85 }, { 1.00, 0.40, 0.40 }, { 0.70, 0.70, 0.70 }, { 0.60, 0.45, 0.30 },
}
local COLUMN_GAP = 4
-- Number colours by where a rank's amount came from (readStats): its live text or, in an
-- instance, a reading from outside with these stats ("same"), with other stats, or none.
local SOURCE_COLOURS = {
  live = { 1, 1, 1 }, same = { 1, 1, 1 }, fitted = { 0.7, 0.9, 1 }, other = { 1, 0.82, 0 },
  instance = { 1, 0.5, 0.2 },
}
local SOURCE_NOTES = {
  same = "In an instance: amounts read outside with your current stats (the game's text inside overstates low ranks).",
  fitted = "In an instance: worked out for your current bonus healing from amounts read outside with "
    .. "other gear (each rank's heal grows in a straight line with bonus healing).",
  other = "In an instance: amounts read outside with other gear, buffs or level (none yet with your current "
    .. "bonus healing). Step outside like this to update them.",
  instance = "In an instance with no reading from outside yet: the game's text here overstates low ranks, "
    .. "so these may be too high.",
}
local PREFIX = "|cff4fc3f7HealRanks|r: "

local db, char -- HealRanksDB, and this character's table in it (slots = picks, spells = shown spells)
local class -- UnitClass's file name
local active = {} -- [slot] = the spell ID each cast button has: the pick, or a default while it isn't known
local header -- the secure parent of the rank rows; its visibility follows a state driver
local grip -- the drag bar shown while unlocked
local casts = {} -- [slot] = HealRanks<slot>
local rows = {} -- rank buttons (a pool, reused across spells)
local titles = {} -- spell name above each column (a pool)
local book = { order = {}, byName = {} } -- every ranked spell the player knows (R.GroupSpells)
local shown = {} -- the groups shown, in column order
local known = {} -- [spellID] = true for every rank in the book
local stats = {} -- [spellID] = R.Stats
local isHeal = {} -- [spell name] = its text mentions healing
local pending = {} -- work deferred until combat ends: rebuild, stats, stopMove
local statsQueued = false
local retries = 0
-- Debug build (Debug.lua): why the next stats read happens, and the ranks read this session.
local reasons, reasonOrder, readOnce = {}, {}, {}
local function because(why)
  if not reasons[why] then
    reasonOrder[#reasonOrder + 1] = why
  end
  reasons[why] = (reasons[why] or 0) + 1
end
local function takeReasons()
  local parts = {}
  for _, why in ipairs(reasonOrder) do
    parts[#parts + 1] = why .. (reasons[why] > 1 and (" x" .. reasons[why]) or "")
  end
  reasons, reasonOrder = {}, {}
  return #parts > 0 and table.concat(parts, ", ") or "?"
end
-- At login the client can hand out a spellbook that is still filling in (2026-12-01: Healing Wave
-- and Chain Heal missing, Lesser Healing Wave there) and send no SPELLS_CHANGED once it's done. So
-- after each login, zone-in or spell change the book is read again every few seconds until two reads
-- in a row agree and every chosen spell is there, at most BOOK_RETRIES times per burst (a chosen
-- spell may simply not be learned yet: a priest's Greater Heal). One later read catches a book that
-- held still for a moment while loading.
local BOOK_RETRIES, BOOK_RETRY_DELAY, LATE_REREAD = 10, 3, 20
local settle = { tries = 0, queued = false, size = nil }
local defaultSpells -- below
local readingSettled -- below
local core = {} -- what Options.lua uses
ns.core = core

-- --------------------------------------------------------------------------- helpers

local function say(msg)
  if DEFAULT_CHAT_FRAME then
    DEFAULT_CHAT_FRAME:AddMessage(PREFIX .. msg)
  end
end
core.say = say

-- A value the client hasn't marked secret, else nil.
local function plain(v)
  if issecretvalue and issecretvalue(v) then
    return nil
  end
  return v
end

-- "First Last" (Forever's UnitName returns both), else the one name.
local function charName()
  local first, last = UnitName("player")
  if type(first) ~= "string" or first == "" or first == UNKNOWNOBJECT then
    return "?"
  end
  if type(last) == "string" and last ~= "" and not first:find(" ", 1, true) then
    return first .. " " .. last
  end
  return first
end

local function inCombat()
  return InCombatLockdown and InCombatLockdown() and true or false
end
core.inCombat = inCombat

local function count()
  return db.count
end

local function geometry()
  return R.Layout(db.count, db.fontSize)
end

-- The options page, if it is open, shows the settings and picks again (insecure UI only).
local function refreshOptions()
  if ns.Options then
    ns.Options.Refresh()
  end
end

-- --------------------------------------------------------------------------- fonts

local function sharedMedia()
  return LibStub and LibStub("LibSharedMedia-3.0", true)
end

local function samePath(p)
  return type(p) == "string" and p:lower():gsub("/", "\\") or nil
end

-- Font names for the options: the game's, then LibSharedMedia's (if loaded), no font twice (LSM
-- names the game's fonts differently: "Friz Quadrata TT"), so repeats are found by file.
function core.Fonts()
  local out, seen = {}, {}
  for _, f in ipairs(R.FONTS) do
    out[#out + 1], seen[f.name], seen[samePath(f.path)] = f.name, true, true
  end
  local lsm = sharedMedia()
  if lsm and lsm.List then
    for _, name in ipairs(lsm:List("font") or {}) do
      local path = samePath(lsm.Fetch and lsm:Fetch("font", name, true))
      if not seen[name] and not (path and seen[path]) then
        out[#out + 1], seen[name] = name, true
        if path then
          seen[path] = true
        end
      end
    end
  end
  return out
end

local function fontPath(name)
  for _, f in ipairs(R.FONTS) do
    if f.name == name then
      return f.path
    end
  end
  local lsm = sharedMedia()
  local path = lsm and lsm.Fetch and lsm:Fetch("font", name, true)
  return path or R.FONTS[1].path
end
core.FontPath = fontPath

-- Sets a font string's font, falling back to the game's default when the client can't use the file
-- (SetFont returns false: a missing or broken font, often one another addon registered), and draws
-- its text again: a font file the client hasn't loaded yet can leave the text blank until then.
-- Font strings aren't protected, so this is safe in combat.
-- Returns false when it had to fall back to the default font.
function core.StyleFont(fs, name, size)
  local usable = fs:SetFont(fontPath(name), size, "") ~= false
  if not usable then
    fs:SetFont(R.FONTS[1].path, size, "")
  end
  local text = fs.GetText and fs:GetText()
  if text and text ~= "" then
    fs:SetText("")
    fs:SetText(text)
  end
  return usable
end

-- Font objects for menu entries: the game's menu refuses SetFont on its entries' text but allows
-- SetFontObject (found by the Spoken addon on this client). One per font and size.
local faces, faceCount = {}, 0
function core.FontObject(name, size)
  local key = name .. "\0" .. size
  if not faces[key] then
    faceCount = faceCount + 1
    local face = CreateFont("HealRanksFace" .. faceCount)
    if face:SetFont(fontPath(name), size, "") == false then
      face:SetFont(R.FONTS[1].path, size, "")
    end
    faces[key] = face
  end
  return faces[key]
end

local function styleFont(fs)
  core.StyleFont(fs, db.font, db.fontSize)
end

-- Every font the options offer, drawn once so the client has loaded the files before one is picked
-- (a font's first use can draw nothing). On screen but all but invisible (a region off screen or at
-- alpha 0 may not be drawn at all), with letters and digits, and hidden again after a few seconds.
-- LibSharedMedia's list can grow as addons load, so this runs again when the options open; each font
-- is drawn once.
local PRELOAD_TEXT = "Healing Wave R0123456789 /s /m ?"
local preloader, preloaded = nil, {}
function core.PreloadFonts()
  if not preloader then
    preloader = CreateFrame("Frame", nil, UIParent)
    preloader:SetSize(1, 1)
    preloader:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", 0, 0)
    preloader:SetAlpha(0.01)
  end
  local added = false
  for _, name in ipairs(core.Fonts()) do
    if not preloaded[name] then
      -- A template gives it a font from the start; the font goes on before the text (SetText on a
      -- font string with no font raises "Font not set", which stopped 0.3.3 loading).
      local fs = preloader:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
      fs:SetPoint("BOTTOMLEFT", preloader, "BOTTOMLEFT", 0, 0)
      core.StyleFont(fs, name, 12)
      fs:SetText(PRELOAD_TEXT)
      preloaded[name] = fs
      added = true
    end
  end
  if added then
    preloader:Show()
    C_Timer.After(5, function()
      preloader:Hide()
    end)
  end
end

-- --------------------------------------------------------------------------- spells

-- Every ranked spell the player knows (all ranks, passives left out), grouped by name.
local function readBook()
  local entries = {}
  local sb = C_SpellBook
  if not (sb and sb.GetNumSpellBookSkillLines and sb.GetSpellBookSkillLineInfo and sb.GetSpellBookItemInfo) then
    return R.GroupSpells(entries)
  end
  local bank = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player or 0
  local spellKind = Enum and Enum.SpellBookItemType and Enum.SpellBookItemType.Spell
  local seen = {}
  for line = 1, (sb.GetNumSpellBookSkillLines() or 0) do
    local li = sb.GetSpellBookSkillLineInfo(line)
    if type(li) == "table" and not li.offSpecID and li.itemIndexOffset and li.numSpellBookItems then
      for slot = li.itemIndexOffset + 1, li.itemIndexOffset + li.numSpellBookItems do
        local info = sb.GetSpellBookItemInfo(slot, bank)
        local id = type(info) == "table" and plain(info.spellID)
        if type(id) == "number" and not seen[id] and not info.isPassive
          and (spellKind == nil or info.itemType == nil or info.itemType == spellKind) then
          seen[id] = true
          local sub = plain(info.subName)
          if (type(sub) ~= "string" or sub == "") and C_Spell.GetSpellSubtext then
            sub = plain(C_Spell.GetSpellSubtext(id))
          end
          entries[#entries + 1] = { id = id, name = plain(info.name), rank = R.RankNumber(sub) }
        end
      end
    end
  end
  return R.GroupSpells(entries)
end

local function manaCost(id)
  local costs = C_Spell.GetSpellPowerCost and C_Spell.GetSpellPowerCost(id)
  if type(costs) ~= "table" then
    return nil
  end
  local manaType = Enum and Enum.PowerType and Enum.PowerType.Mana or 0
  for _, c in ipairs(costs) do
    if plain(c.type) == manaType or plain(c.name) == "MANA" then
      return plain(c.cost)
    end
  end
  return nil
end

local function description(id)
  return C_Spell.GetSpellDescription and plain(C_Spell.GetSpellDescription(id))
end

-- In a dungeon or raid, where the spell text overstates low ranks (other instance types weren't seen to,
-- so they use the live text) ...
local function inDungeon()
  if not IsInInstance then
    return false
  end
  local inside, kind = IsInInstance()
  return plain(inside) == true and (kind == "party" or kind == "raid")
end

-- ... and in any instance at all, where nothing is remembered (battlegrounds weren't checked).
local function inAnyInstance()
  if not IsInInstance then
    return false
  end
  return plain((IsInInstance())) == true
end

-- Level and bonus healing (R.StatKey). Out of combat.
local function statParts()
  local level = plain(UnitLevel("player"))
  local healing = type(GetSpellBonusHealing) == "function" and plain(GetSpellBonusHealing()) or nil
  return level, healing
end

local function nextReadingSeq()
  char.readingSeq = (tonumber(char.readingSeq) or 0) + 1
  return char.readingSeq
end

-- One rank's numbers (spell power included; no crits or overheal). Nil, true while the client hasn't
-- loaded the text; nil, false when the text has no amount. `stat` = { key, level, healing, inside,
-- record }. Outside, the amount comes from the live text and, when stat.record, is remembered
-- (R.RememberReading); in a dungeon or raid a remembered one is used and `source` says which: "same"
-- (these stats), "other" (other stats) or "instance" (none remembered: the live text, maybe too high).
-- Cost, cast time and jumps always come from the live spell.
local function readStats(id, stat)
  local desc = description(id)
  local unloaded = type(desc) ~= "string" or desc == ""
  local lo, hi, over = R.ParseAmount(desc)
  local source
  if unloaded then
    -- the text tells the duration and jumps too: wait for it, inside as well
    if C_Spell.RequestLoadSpellData then
      C_Spell.RequestLoadSpellData(id)
    end
    return nil, true
  end
  local fit
  if stat.inside then
    local rlo, rhi, match, rkey = R.LookupReading(char.readings, stat.key, id, stat.level, stat.healing)
    if match ~= "same" then
      -- no reading with these stats: work it out from readings at other bonus healing, if they line up
      local f = R.FitReading(char.readings, id, stat.level, stat.healing)
      if f then
        rlo, rhi, match, rkey = f.min, f.max, "fitted", nil
        fit = f
        for _, k in ipairs(f.keys) do
          char.readings[k].n = nextReadingSeq() -- used: kept
        end
        if R.Agrees(lo, f.min) and R.Agrees(hi, f.max) then
          rlo, rhi = lo, hi -- the live text agrees (a rank the instance doesn't change): exact
        end
      end
    end
    if rlo then
      lo, hi, source = rlo, rhi, match
      if rkey then
        char.readings[rkey].n = nextReadingSeq() -- used: kept
      end
    elseif lo then
      source = "instance"
    end
  elseif lo and stat.record then
    R.RememberReading(char.readings, stat.key, stat.level, stat.healing, id, lo, hi, nextReadingSeq())
  end
  if not lo then
    return nil, false
  end
  local info = C_Spell.GetSpellInfo and C_Spell.GetSpellInfo(id)
  local castMs = type(info) == "table" and plain(info.castTime) or nil
  local s = R.Stats(lo, hi, castMs, manaCost(id), over, R.ParseJumps(desc))
  if s then
    s.source, s.fit = source, fit
  end
  return s
end

-- Which ranked spells heal, from their top rank's text. A text not loaded yet is requested and
-- tried again later; returns true while any is missing.
local function classifySpells()
  local missing = false
  for _, name in ipairs(book.order) do
    if isHeal[name] == nil then
      local ranks = book.byName[name].ranks
      local id = ranks[#ranks].id
      local desc = description(id)
      if type(desc) == "string" and desc ~= "" then
        isHeal[name] = R.IsHealText(desc)
      else
        missing = true
        if C_Spell.RequestLoadSpellData then
          C_Spell.RequestLoadSpellData(id)
        end
      end
    end
  end
  return missing
end

local function spellLabel(id)
  for _, name in ipairs(book.order) do
    for _, r in ipairs(book.byName[name].ranks) do
      if r.id == id then
        return name .. " " .. (r.rank or "?")
      end
    end
  end
  return "?"
end

-- --------------------------------------------------------------------------- drawing

-- Text and badges only: safe in combat.
local function redraw()
  for _, row in ipairs(rows) do
    local r = row.rankData
    if r then
      local s = stats[r.id]
      row.rankText:SetText(r.rank and ("R" .. r.rank) or "R?")
      row.avgText:SetText(s and R.Fmt(s.avg) or "?")
      row.hpsText:SetText(s and (s.hps and (R.Fmt(s.hps) .. "/s") or "?") or "")
      row.hpmText:SetText(s and s.hpm and (R.Fmt(s.hpm, 2) .. "/m") or "")
      local c = SOURCE_COLOURS[s and s.source or "live"]
      for _, key in ipairs({ "avgText", "hpsText", "hpmText" }) do
        row[key]:SetTextColor(c[1], c[2], c[3])
      end
      for slot = 1, count() do
        local badge = row.badges[slot]
        local lit = active[slot] == r.id
        local c = SLOT_COLOURS[slot]
        badge.bg:SetColorTexture(c[1], c[2], c[3], lit and 0.9 or 0.12)
        badge.label:SetAlpha(lit and 1 or 0.35)
      end
    end
  end
end

local function showTooltip(row)
  local r = row.rankData
  if not (r and GameTooltip) then
    return
  end
  GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
  GameTooltip:AddLine(r.spell .. (r.rank and (" (Rank " .. r.rank .. ")") or ""))
  local s = stats[r.id]
  if s then
    local amount = s.min == s.max and R.Fmt(s.min)
      or string.format("%d to %d (average %s)", s.min, s.max, R.Fmt(s.avg))
    GameTooltip:AddLine(amount .. (s.over and (" over " .. s.over .. " sec") or "")
      .. (s.targets and " on the first target" or ""), 1, 1, 1)
    if s.targets then
      GameTooltip:AddLine(string.format("%s on all %d targets (each jump %s%% of the one before)", R.Fmt(s.total),
        s.targets, R.Fmt(s.factor * 100)), 1, 1, 1)
    end
    GameTooltip:AddLine(string.format("%s s cast, %s mana", R.Fmt(s.cast, 1), R.Fmt(s.cost)), 1, 1, 1)
    GameTooltip:AddLine(string.format("%s per second of casting, %s per mana%s", R.Fmt(s.hps),
      s.hpm and R.Fmt(s.hpm, 2) or "?", s.targets and (", all " .. s.targets .. " targets hit") or ""), 1, 1, 1)
    local from = s.source == "same" and "From the spell's text, read outside: your spell power"
      or s.source == "fitted" and "Worked out from the spell's text, read outside at other bonus healing: your spell power"
      or s.source == "other" and "From the spell's text, read outside: the spell power you had then"
      or "From the spell's own text: your spell power"
    GameTooltip:AddLine(from .. ", no crits or overheal.", 0.6, 0.6, 0.6, true)
    if s.source then
      local c = SOURCE_COLOURS[s.source]
      GameTooltip:AddLine(SOURCE_NOTES[s.source], c[1], c[2], c[3], true)
      if s.fit then
        GameTooltip:AddLine(string.format("From %d readings at bonus healing %d to %d.", s.fit.n, s.fit.low,
          s.fit.high), c[1], c[2], c[3], true)
      end
    end
  else
    GameTooltip:AddLine("No numbers (the spell's text has none, or it hasn't loaded).", 0.6, 0.6, 0.6, true)
  end
  local on = {}
  for slot = 1, count() do
    if active[slot] == r.id then
      on[#on + 1] = tostring(slot)
    end
  end
  if #on > 0 then
    GameTooltip:AddLine("On key " .. table.concat(on, ", "), 0.3, 1, 0.4)
  end
  GameTooltip:AddLine("Press " .. R.KeyRange(count()) .. " to put this rank on that key.", 1, 0.82, 0, true)
  GameTooltip:Show()
end

-- --------------------------------------------------------------------------- secure snippets

local ON_ENTER = [[
  local name = self:GetName()
  local n = self:GetAttribute("hr-count") or 0
  for slot = 1, n do
    local key = self:GetAttribute("hr-key" .. slot)
    if key then
      self:SetBindingClick(true, key, name, "HealRanksSlot" .. slot)
    end
  end
]]

local CLEAR = [[ self:ClearBindings() ]]

local ON_CLICK = [[
  local slot = self:GetAttribute("hr-slot-" .. button)
  local spell = self:GetAttribute("hr-spell")
  if not (slot and spell) then
    return
  end
  local cast = self:GetFrameRef("hr-cast" .. slot)
  if not cast then
    return
  end
  cast:SetAttribute("spell", spell)
  self:CallMethod("Picked", slot)
]]

-- --------------------------------------------------------------------------- frames

local function savePoint()
  local point, _, relPoint, x, y = header:GetPoint(1)
  if point then
    db.point = { point, relPoint, x, y }
  end
end

local function placeHeader()
  local p = db.point
  header:ClearAllPoints()
  if type(p) == "table" and p[1] then
    header:SetPoint(p[1], UIParent, p[2] or p[1], p[3] or 0, p[4] or 0)
  else
    header:SetPoint("LEFT", UIParent, "LEFT", 260, 60)
  end
end

-- Cast buttons for keys 1..count (made once each, never removed).
local function ensureCasts()
  for slot = #casts + 1, count() do
    -- A 1 px invisible button the macro /clicks (the set-up EllesmereUI's own rank proxies use).
    local b = CreateFrame("Button", "HealRanks" .. slot, UIParent, "SecureActionButtonTemplate")
    b:SetSize(1, 1)
    b:SetAlpha(0)
    b:EnableMouse(false)
    b:RegisterForClicks("AnyUp")
    b:SetAttribute("type", "spell")
    for i = 1, 5 do
      b:SetAttribute("type" .. i, "spell")
    end
    b:SetAttribute("unit", "mouseover")
    -- Act on the up-click the /click delivers, whatever the cast-on-key-down setting.
    b:SetAttribute("useOnKeyDown", false)
    casts[slot] = b
  end
end

local function createHeader()
  header = CreateFrame("Frame", "HealRanksFrame", UIParent, "SecureHandlerStateTemplate")
  header:SetSize(100, 18)
  header:SetMovable(true)
  header:SetClampedToScreen(true)
  placeHeader()

  grip = CreateFrame("Frame", nil, header)
  grip:SetHeight(14)
  grip:SetPoint("BOTTOMLEFT", header, "TOPLEFT", 0, 1)
  grip:SetPoint("BOTTOMRIGHT", header, "TOPRIGHT", 0, 1)
  grip:EnableMouse(true)
  local bg = grip:CreateTexture(nil, "BACKGROUND")
  bg:SetAllPoints()
  bg:SetColorTexture(0.2, 0.5, 0.8, 0.7)
  grip.label = grip:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  grip.label:SetPoint("CENTER")
  grip.label:SetText("Drag, then lock in /healranks")
  grip:SetScript("OnMouseDown", function()
    if not inCombat() then
      header:StartMoving()
    end
  end)
  grip:SetScript("OnMouseUp", function()
    if inCombat() then
      pending.stopMove = true -- the header is protected: finish the drag after combat
      return
    end
    header:StopMovingOrSizing()
    savePoint()
  end)
  grip:Hide()
end

local function createRow(i)
  local row = CreateFrame("Button", "HealRanksRank" .. i, header,
    "SecureHandlerClickTemplate, SecureHandlerEnterLeaveTemplate, SecureHandlerShowHideTemplate")
  -- Key bindings deliver both edges; a pick is idempotent, so either may set it.
  row:RegisterForClicks("AnyUp", "AnyDown")
  row:SetAttribute("_onenter", ON_ENTER)
  row:SetAttribute("_onleave", CLEAR)
  row:SetAttribute("_onhide", CLEAR)
  row:SetAttribute("_onclick", ON_CLICK)

  row.bg = row:CreateTexture(nil, "BACKGROUND")
  row.bg:SetAllPoints()
  local hl = row:CreateTexture(nil, "HIGHLIGHT")
  hl:SetAllPoints()
  hl:SetColorTexture(1, 1, 1, 0.12)
  row.badges = {}
  for _, key in ipairs({ "rankText", "avgText", "hpsText", "hpmText" }) do
    row[key] = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  end

  -- Called from the secure OnClick through CallMethod, so in combat too: record and redraw only.
  function row:Picked(slot)
    if self.rankData and char and slot and slot <= count() then
      char.slots[slot] = self.rankData.id
      active[slot] = self.rankData.id
      redraw()
      refreshOptions()
    end
  end
  row:HookScript("OnEnter", showTooltip)
  row:HookScript("OnLeave", function()
    if GameTooltip then
      GameTooltip:Hide()
    end
  end)
  rows[i] = row
  return row
end

-- One row's badges (one per key, made as needed, extra ones hidden), fonts, columns, size and the
-- key attributes its snippets read. Out of combat.
local function setupRow(row, g)
  local n = count()
  for slot = #row.badges + 1, n do
    local badge = {}
    badge.bg = row:CreateTexture(nil, "ARTWORK")
    badge.label = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    badge.label:SetPoint("CENTER", badge.bg, "CENTER")
    badge.label:SetText(tostring(slot))
    row.badges[slot] = badge
  end
  for slot, badge in ipairs(row.badges) do
    badge.bg:SetSize(g.badgeW - 2, g.rowH - 5)
    badge.bg:ClearAllPoints()
    badge.bg:SetPoint("LEFT", row, "LEFT", 2 + (slot - 1) * g.badgeW, 0)
    styleFont(badge.label)
    if slot <= n then
      badge.bg:Show()
      badge.label:Show()
    else
      badge.bg:Hide()
      badge.label:Hide()
    end
  end
  for _, c in ipairs(g.columns) do
    local fs = row[c.key]
    styleFont(fs)
    fs:SetWidth(c.w)
    fs:SetJustifyH(c.justify)
    fs:ClearAllPoints()
    fs:SetPoint("LEFT", row, "LEFT", c.x, 0)
  end
  row.bg:SetColorTexture(0, 0, 0, db.bgAlpha)
  row:SetSize(g.width, g.rowH - 1)
  row:SetAttribute("hr-count", n)
  for slot = 1, n do
    row:SetFrameRef("hr-cast" .. slot, casts[slot])
    row:SetAttribute("hr-key" .. slot, tostring(slot))
    row:SetAttribute("hr-slot-" .. R.SlotButton(slot), slot)
  end
end

-- --------------------------------------------------------------------------- out-of-combat updates

local function applySlots()
  -- Resolved into `active` only: a spellbook read that misses a rank (still loading) must not
  -- overwrite the saved pick, which comes back once the rank is seen again.
  local primary = shown[1] and shown[1].ranks
  active = R.ResolveSlots(char.slots, known, R.DefaultSlots(primary, count()), count())
  for slot, cast in ipairs(casts) do
    -- Keys above the count (lowered in the options) cast nothing rather than a stale rank.
    cast:SetAttribute("spell", slot <= count() and active[slot] or nil)
  end
end

local function applyVisibility()
  RegisterStateDriver(header, "visibility", R.VisibilityRule(db.show, db.locked, #shown > 0))
  if db.locked then
    grip:Hide()
  else
    grip:Show()
  end
end

-- One column per shown spell, its name on top and its lowest rank at the bottom.
local function layout()
  local g = geometry()
  local tallest = 0
  for _, group in ipairs(shown) do
    tallest = math.max(tallest, #group.ranks)
  end
  local i = 0
  for col, group in ipairs(shown) do
    local x = (col - 1) * (g.width + COLUMN_GAP)
    local title = titles[col]
    if not title then
      title = header:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
      titles[col] = title
    end
    styleFont(title)
    title:SetWidth(g.width)
    title:SetJustifyH("LEFT")
    title:ClearAllPoints()
    title:SetPoint("BOTTOMLEFT", header, "BOTTOMLEFT", x + 2, tallest * g.rowH + 2)
    title:SetText(group.name)
    title:Show()
    for r, rank in ipairs(group.ranks) do
      i = i + 1
      local row = rows[i] or createRow(i)
      rank.spell = group.name
      row.rankData = rank
      row:SetAttribute("hr-spell", rank.id)
      setupRow(row, g)
      row:ClearAllPoints()
      row:SetPoint("BOTTOMLEFT", header, "BOTTOMLEFT", x, (r - 1) * g.rowH)
      row:Show()
    end
  end
  for j = #shown + 1, #titles do
    titles[j]:Hide()
  end
  for j = i + 1, #rows do
    rows[j].rankData = nil
    rows[j]:Hide()
  end
  local cols = math.max(1, #shown)
  header:SetSize(cols * g.width + (cols - 1) * COLUMN_GAP, (math.max(1, tallest) + 1) * g.rowH)
  header:SetAlpha(db.alpha)
end

local scheduleStats

-- A reading is remembered only once level and bonus healing have held for READING_SETTLE seconds, with
-- no stat-changing event in between (STAT_EVENTS restart the wait), and ZONE_SETTLE seconds have passed
-- since a loading screen: gear swaps and procs pass through brief states, and leaving an instance the
-- text can still be the instance's for a moment. Until then the stats are read again (at most 5 times
-- in a row for one state). Times are GetTime() seconds.
local READING_SETTLE, ZONE_SETTLE = 3, 5
local STAT_EVENTS = { PLAYER_EQUIPMENT_CHANGED = true, PLAYER_DAMAGE_DONE_MODS = true, SPELLS_CHANGED = true,
  TRAIT_CONFIG_UPDATED = true, PLAYER_TALENT_UPDATE = true, PLAYER_ENTERING_WORLD = true }
local zoneAt = -math.huge -- the last PLAYER_ENTERING_WORLD
local keySeen -- { key, since }
local settleQueued = false
local settleRuns = 0

readingSettled = function(key)
  local now = GetTime()
  if not keySeen or keySeen.key ~= key then
    keySeen = { key = key, since = now }
    settleRuns = 0 -- a new state: its own follow-up reads
    return false
  end
  return now - keySeen.since >= READING_SETTLE and now - zoneAt >= ZONE_SETTLE
end

-- The text the stack drew for a rank (debug build).
local function rowText(id)
  for _, row in ipairs(rows) do
    if row.rankData and row.rankData.id == id and row:IsShown() then
      return table.concat({ row.rankText:GetText() or "", row.avgText:GetText() or "", row.hpsText:GetText() or "",
        row.hpmText:GetText() or "" }, " ")
    end
  end
  return nil
end

local function refreshStats()
  statsQueued = false
  if inCombat() then
    pending.stats = true
    return
  end
  local missing = classifySpells()
  local level, healing = statParts()
  local key = R.StatKey(level, healing)
  local stat = { key = key, level = level, healing = healing, inside = inDungeon() }
  local outside = not inAnyInstance()
  -- just out of a dungeon the text may still be the dungeon's: keep its numbers until it settles
  local zoning = not stat.inside and GetTime() - zoneAt < ZONE_SETTLE
  stat.record = outside and key ~= nil and readingSettled(key)
  if stat.inside and key == nil then
    missing = true -- stats not known yet: read again rather than settle for another set
  end
  local reads = {}
  for _, group in ipairs(shown) do
    for _, r in ipairs(group.ranks) do
      local old = stats[r.id]
      local s, unloaded = readStats(r.id, stat)
      if zoning and stats[r.id] and stats[r.id].source ~= nil then
        -- just out of a dungeon: its numbers kept (a follow-up read comes once the zone has settled).
        -- Other loading screens (login, a portal) keep nothing: their first reads are often incomplete.
      elseif s then
        stats[r.id] = s
      else
        if unloaded then
          missing = true
        end
        local old = stats[r.id]
        if old and (old.source ~= nil) ~= stat.inside then
          stats[r.id] = nil -- read in or out of a dungeon, and no longer true
        end
      end
      reads[#reads + 1] = { group = group, r = r, old = old, new = stats[r.id] } -- what is shown
    end
  end
  if ((outside and key ~= nil and not stat.record) or zoning) and not settleQueued and settleRuns < 5 then
    settleRuns = settleRuns + 1
    -- read again once the stats have held, to remember this set
    settleQueued = true
    C_Timer.After(READING_SETTLE + 1, function()
      settleQueued = false
      scheduleStats(0)
    end)
  end
  redraw()
  refreshOptions()
  if ns.Debug then
    local why, lines = takeReasons(), {}
    for _, x in ipairs(reads) do
      -- Per rank: nil (not read yet), "none" (no numbers yet), "ok", "lost" (numbers gone, old kept).
      -- A rank that keeps giving nothing is logged once, not on every read.
      local id = x.r.id
      local state = readOnce[id]
      local first = state == nil or (state == "none" and x.new ~= nil)
      if first or state == "ok" or (state == "lost" and x.new) then
        lines[#lines + 1] = ns.Debug.Read(x.group.name, x.r, x.old, x.new, first, why, rowText(id))
      end
      if x.new then
        readOnce[id] = "ok"
      elseif state == "ok" then
        readOnce[id] = "lost"
      else
        readOnce[id] = state or "none"
      end
    end
    ns.Debug.Report(lines, why)
  end
  if missing and retries < 5 then
    retries = retries + 1
    because("spell text not loaded yet, retry " .. retries)
    scheduleStats(2)
  end
end

function scheduleStats(delay)
  if statsQueued then
    return
  end
  statsQueued = true
  C_Timer.After(delay or 0.5, refreshStats)
end

-- The groups to show: the character's chosen spells that the book has, in the chosen order.
local function pickShown()
  shown = {}
  for _, name in ipairs(char.spells) do
    if book.byName[name] then
      shown[#shown + 1] = book.byName[name]
    end
  end
end

local function rebuild()
  if inCombat() then
    pending.rebuild = true
    return
  end
  book = readBook()
  known = {}
  local size = 0
  for _, name in ipairs(book.order) do
    for _, r in ipairs(book.byName[name].ranks) do
      known[r.id] = true
      size = size + 1
    end
  end
  if char.spellsDefault then
    -- Still the class's default list (never edited): a default whose name the client didn't know
    -- at the first login is added once it does.
    char.spells = defaultSpells()
  end
  pickShown()
  ensureCasts()
  layout()
  applySlots()
  applyVisibility()
  retries = 0
  refreshStats()
  refreshOptions()
  local settled = size == settle.size and #shown == #char.spells
  settle.size = size
  if not settled and settle.tries < BOOK_RETRIES and not settle.queued then
    settle.tries = settle.tries + 1
    settle.queued = true
    C_Timer.After(BOOK_RETRY_DELAY, function()
      settle.queued = false
      because("spellbook re-read " .. settle.tries)
      rebuild()
    end)
  end
end

-- A login, zone-in or spell change: read the book now and keep reading it until it settles.
local function rereadBook()
  settle.tries = 0
  rebuild()
end

local function afterCombat()
  if pending.stopMove then
    pending.stopMove = nil
    header:StopMovingOrSizing()
    savePoint()
  end
  if pending.rebuild then
    pending.rebuild, pending.stats = nil, nil
    rebuild()
    return
  end
  if pending.stats then
    pending.stats = nil
    refreshStats()
  end
end

-- --------------------------------------------------------------------------- settings (Options.lua)

-- Each setter changes protected frames, so it refuses in combat (returns false and says so).
local function outOfCombat()
  if inCombat() then
    say("settings change out of combat.")
    return false
  end
  return true
end

function core.Settings()
  return { count = db.count, show = db.show, locked = db.locked, font = db.font, fontSize = db.fontSize,
    alpha = db.alpha, bgAlpha = db.bgAlpha, listAll = db.listAll }
end

-- Whether the options list every ranked spell, not just heals (display only).
function core.SetListAll(on)
  db.listAll = on and true or false
  return true
end

-- Every ranked spell the player knows, for the options: { name, ranks, shown, heal } in
-- spellbook order.
function core.Spells()
  local on = {}
  for _, name in ipairs(char.spells) do
    on[name] = true
  end
  local out = {}
  for _, name in ipairs(book.order) do
    out[#out + 1] = { name = name, ranks = #book.byName[name].ranks, shown = on[name] or false,
      heal = isHeal[name] or false }
  end
  return out
end

function core.SetSpellShown(name, on)
  if not outOfCombat() then
    return false
  end
  local list = {}
  for _, n in ipairs(char.spells) do
    if n ~= name then
      list[#list + 1] = n
    end
  end
  if on then
    list[#list + 1] = name
  end
  char.spells = list
  char.spellsDefault = nil
  because("options: " .. name .. (on and " shown" or " hidden"))
  rebuild()
  return true
end

function core.SetCount(n)
  if not outOfCombat() then
    return false
  end
  db.count = R.ClampCount(n)
  because("options: number of keys")
  rebuild()
  return true
end

function core.SetShow(mode)
  if not (R.ShowMode(mode) and outOfCombat()) then
    return false
  end
  db.show = mode
  applyVisibility()
  return true
end

function core.SetLocked(locked)
  if not outOfCombat() then
    return false
  end
  db.locked = locked and true or false
  applyVisibility()
  return true
end

-- Every font string the stack draws, styled and drawn again (see core.StyleFont): a moment after a
-- font change, for a font file the client was still loading.
local function restyle()
  for _, row in ipairs(rows) do
    for _, key in ipairs({ "rankText", "avgText", "hpsText", "hpmText" }) do
      styleFont(row[key])
    end
    for _, badge in ipairs(row.badges) do
      styleFont(badge.label)
    end
  end
  for _, title in ipairs(titles) do
    styleFont(title)
  end
  redraw()
  refreshOptions()
end

function core.SetFont(name)
  if not outOfCombat() then
    return false
  end
  db.font = name
  layout()
  redraw()
  C_Timer.After(0.2, restyle)
  return true
end

function core.SetFontSize(n)
  if not outOfCombat() then
    return false
  end
  db.fontSize = R.ClampFontSize(n)
  layout()
  redraw()
  C_Timer.After(0.2, restyle)
  return true
end

function core.SetAlpha(a)
  if not outOfCombat() then
    return false
  end
  db.alpha = R.ClampAlpha(a, 0.1, R.DEFAULT_ALPHA)
  header:SetAlpha(db.alpha)
  return true
end

function core.SetBgAlpha(a)
  if not outOfCombat() then
    return false
  end
  db.bgAlpha = R.ClampAlpha(a, 0, R.DEFAULT_BG_ALPHA)
  for _, row in ipairs(rows) do
    row.bg:SetColorTexture(0, 0, 0, db.bgAlpha)
  end
  return true
end

function core.ResetPosition()
  if not outOfCombat() then
    return false
  end
  db.point = nil
  placeHeader()
  return true
end

function core.MakeMacros()
  if inCombat() then
    say("can't make macros in combat.")
    return false
  end
  local icon = 134400 -- a question mark: "/click" gives the game no spell to take an icon from
  local missing, wrong = {}, {}
  for slot = 1, count() do
    local name = "HealRanks" .. slot
    local index = GetMacroIndexByName(name)
    if index == 0 then
      missing[#missing + 1] = name
    else
      local _, _, body = GetMacroInfo(index)
      if type(body) ~= "string" or body:match("^%s*(.-)%s*$") ~= "/click " .. name then
        wrong[#wrong + 1] = name
      end
    end
  end
  local _, perChar = GetNumMacros()
  local free = (MAX_CHARACTER_MACROS or 18) - (perChar or 0)
  if #missing > free then
    say("needs " .. #missing .. " free character macro slots, there are " .. math.max(0, free) .. "; made none.")
    return false
  end
  for _, name in ipairs(missing) do
    CreateMacro(name, icon, "/click " .. name, true)
    say("made the character macro " .. name .. ": /click " .. name)
  end
  for _, name in ipairs(wrong) do
    say(name .. " exists but isn't just \"/click " .. name .. "\": edit it back, or delete it and make the macros again.")
  end
  if #wrong == 0 then
    say("macros HealRanks" .. R.KeyRange(count()) .. " are ready: the options' Setting up section says where to put them.")
  end
  return #wrong == 0
end

-- "1 = Healing Wave 4, 2 = Healing Wave 5, 3 = Healing Wave 7"
function core.Status()
  local parts = {}
  for slot = 1, count() do
    parts[slot] = slot .. " = " .. spellLabel(active[slot])
  end
  return table.concat(parts, ", ") .. (#shown == 0 and " (no spells shown: tick some in the options)" or "")
end

-- --------------------------------------------------------------------------- slash command

local function slash(msg)
  local cmd = ((msg or ""):match("^%s*(%S*)") or ""):lower()
  if cmd == "lock" or cmd == "unlock" then
    core.SetLocked(cmd == "lock")
    refreshOptions()
  elseif cmd == "macros" then
    core.MakeMacros()
  elseif cmd == "reset" then
    core.ResetPosition()
  elseif cmd == "status" then
    say(core.Status())
  elseif cmd == "debug" and ns.Debug then
    ns.Debug.Dump(shown, stats, rowText)
  elseif ns.Options then
    ns.Options.Open()
  else
    say(core.Status())
  end
end

-- --------------------------------------------------------------------------- events

local events = CreateFrame("Frame")

-- Events past the basics are registered only when the client says they exist.
local CORE_EVENTS = { SPELLS_CHANGED = true, PLAYER_ENTERING_WORLD = true, PLAYER_REGEN_ENABLED = true, PLAYER_REGEN_DISABLED = true,
  PLAYER_EQUIPMENT_CHANGED = true }

local function register(event)
  local valid = C_EventUtils and C_EventUtils.IsEventValid
  if CORE_EVENTS[event] or (valid and valid(event)) then
    events:RegisterEvent(event)
  end
end

-- The class's default spells by name (rank 1 IDs whose names this client knows).
function defaultSpells()
  local out = {}
  for _, id in ipairs(R.DEFAULT_SPELLS[class] or {}) do
    local name = C_Spell.GetSpellName and plain(C_Spell.GetSpellName(id))
    if type(name) == "string" and name ~= "" then
      out[#out + 1] = name
    end
  end
  return out
end

local function init()
  HealRanksDB = type(HealRanksDB) == "table" and HealRanksDB or {}
  db = HealRanksDB
  db.keys = nil -- 0.1.x's custom picker keys: keys are now the numbers 1..count
  db.count = R.ClampCount(db.count)
  if db.locked == nil then
    db.locked = false -- unlocked until first placed
  end
  db.show = R.ShowMode(db.show) and db.show or R.DEFAULT_SHOW
  db.fontSize = R.ClampFontSize(db.fontSize)
  db.font = type(db.font) == "string" and db.font or R.DEFAULT_FONT
  db.alpha = R.ClampAlpha(db.alpha, 0.1, R.DEFAULT_ALPHA)
  db.bgAlpha = R.ClampAlpha(db.bgAlpha, 0, R.DEFAULT_BG_ALPHA)
  db.listAll = db.listAll == true
  db.chars = type(db.chars) == "table" and db.chars or {}
  local key = charName()
  if key == "?" then
    char = {} -- name not known yet: settings last this session only
  else
    db.chars[key] = type(db.chars[key]) == "table" and db.chars[key] or {}
    char = db.chars[key]
  end
  char.slots = type(char.slots) == "table" and char.slots or {}
  char.readings = type(char.readings) == "table" and char.readings or {} -- outside amounts (R.RememberReading)
  if type(char.spells) ~= "table" then
    -- First use. 0.2 and earlier showed Healing Wave only, which is a shaman's default anyway.
    char.spells = defaultSpells()
    char.spellsDefault = true -- topped up as the client learns names; ends once the list is edited
  end

  if ns.Debug then
    local meta = C_AddOns and C_AddOns.GetAddOnMetadata
    ns.Debug.Login(meta and meta("HealRanks", "Version") or nil)
  end

  SLASH_HEALRANKS1 = "/healranks"
  SLASH_HEALRANKS2 = "/hranks"
  SlashCmdList.HEALRANKS = slash

  createHeader()
  rebuild()
  if ns.Options then
    ns.Options.Init(core)
  end
  core.PreloadFonts() -- last: a nicety, it must never stop the stack being built
  C_Timer.After(LATE_REREAD, function()
    because("late spellbook re-read")
    rereadBook()
  end)
  for _, e in ipairs({ "SPELLS_CHANGED", "PLAYER_ENTERING_WORLD", "PLAYER_REGEN_ENABLED", "PLAYER_REGEN_DISABLED", "PLAYER_EQUIPMENT_CHANGED",
    "PLAYER_DAMAGE_DONE_MODS", "TRAIT_CONFIG_UPDATED", "PLAYER_TALENT_UPDATE", "SPELL_DATA_LOAD_RESULT" }) do
    register(e)
  end
  events:RegisterUnitEvent("UNIT_AURA", "player")
end

events:RegisterEvent("PLAYER_LOGIN")
events:SetScript("OnEvent", function(_, event)
  if event == "PLAYER_LOGIN" then
    because("login")
  elseif event == "PLAYER_REGEN_ENABLED" then
    because("end of combat")
  elseif event ~= "PLAYER_REGEN_DISABLED" then
    because(event)
  end
  if event == "PLAYER_LOGIN" then
    class = select(2, UnitClass("player"))
    init()
  elseif event == "SPELLS_CHANGED" or event == "PLAYER_ENTERING_WORLD" then
    if event == "PLAYER_ENTERING_WORLD" then
      zoneAt = GetTime()
      settleRuns = 0
    end
    keySeen = nil -- stats may change: wait for them to hold again
    rereadBook()
  elseif event == "PLAYER_REGEN_ENABLED" then
    afterCombat()
    if ns.Options then
      ns.Options.Refresh(false)
    end
  elseif event == "PLAYER_REGEN_DISABLED" then
    if ns.Options then
      ns.Options.Refresh(true) -- InCombatLockdown is still false while this runs
    end
  else
    if STAT_EVENTS[event] then
      keySeen = nil -- stats may change: wait for them to hold again
    end
    scheduleStats()
  end
end)

-- For the tests.
ns.internal = {
  rows = rows, casts = casts, titles = titles,
  active = function() return active end,
  shown = function() return shown end,
}
