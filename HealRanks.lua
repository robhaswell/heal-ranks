-- HealRanks: a stack of the player's Healing Wave ranks beside the party frames. Hover a rank and
-- press one of the hover-cast keys (or click left / right / middle) to put that rank on that key,
-- in combat too.
--
-- How it plugs in:
-- * Three hidden SecureActionButtons, HealRanks1..3 (type spell, unit mouseover), each casting one
--   chosen rank by spell ID. On Forever "/cast Healing Wave" always casts the top rank, so a lower
--   rank needs its spell ID (the path EllesmereUI's pinned ranks and Blizzard's rank flyout take).
-- * The player's hover keys run macros "/click HealRanks1" etc. (EllesmereUI click-cast, Macro
--   bindings; `/healranks macros` makes them), so EllesmereUI still decides when a key is a hover
--   cast and HealRanks only decides which rank it casts.
-- * Picking: a rank button's secure OnEnter sets override bindings for the hover keys that click
--   it with a virtual button (HealRanksSlot1..3), its OnLeave / OnHide clears them, and its secure
--   OnClick sets that cast button's "spell" attribute. Restricted snippets may do all of this in
--   combat; insecure code only redraws text and badges (CallMethod "Picked").
-- Nothing here casts or clicks by itself: every cast and every pick is one key press or click.
-- Never call game APIs from a coroutine on this client (there are none here).

local _, ns = ...
local R = ns.Ranks

local BASE_SPELL = 331 -- Healing Wave rank 1; its name finds every rank in the spellbook
local ROW_H = 18
local BADGE_W = 17
-- Text columns after the key badges: width (sized for "R10", "1334", "1059/s", "12.34/m" in the
-- small font) and the gap before each. The row is as wide as they are.
local COLUMNS = {
  { key = "rankText", w = 24, gap = 4, justify = "LEFT" },
  { key = "avgText", w = 36, gap = 0, justify = "RIGHT" },
  { key = "hpsText", w = 46, gap = 8, justify = "RIGHT" },
  { key = "hpmText", w = 46, gap = 8, justify = "RIGHT" },
}
local COLUMNS_X = 2 + R.SLOTS * BADGE_W
local ROW_W = COLUMNS_X + 6
for _, c in ipairs(COLUMNS) do
  ROW_W = ROW_W + c.gap + c.w
end
local SLOT_COLOURS = { { 0.30, 0.85, 0.40 }, { 0.30, 0.60, 1.00 }, { 1.00, 0.60, 0.20 } }
local PREFIX = "|cff4fc3f7HealRanks|r: "

local db, char -- HealRanksDB, and this character's table in it (char.slots = the player's picks)
local active = {} -- [slot] = the rank ID each cast button has: the pick, or a default while it isn't known
local header -- the secure parent of the rank rows; its visibility follows a state driver
local grip -- the drag bar shown while unlocked
local casts = {} -- [slot] = HealRanks<slot>
local rows = {} -- rank buttons, bottom (lowest rank) first
local ranks = {} -- ascending: { id, rank, stats }
local pending = {} -- work deferred until combat ends: rebuild, stats, show, stopMove
local statsQueued = false
local retries = 0

-- --------------------------------------------------------------------------- helpers

local function say(msg)
  if DEFAULT_CHAT_FRAME then
    DEFAULT_CHAT_FRAME:AddMessage(PREFIX .. msg)
  end
end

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
  return InCombatLockdown and InCombatLockdown()
end

-- --------------------------------------------------------------------------- spells

-- Every known Healing Wave rank: { id, rank } in rank order.
local function readRanks()
  local out = {}
  local book = C_SpellBook
  if not (book and book.GetNumSpellBookSkillLines and book.GetSpellBookSkillLineInfo and book.GetSpellBookItemInfo) then
    return out
  end
  local name = C_Spell and C_Spell.GetSpellName and plain(C_Spell.GetSpellName(BASE_SPELL))
  if type(name) ~= "string" or name == "" then
    return out
  end
  local bank = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player or 0
  local spellKind = Enum and Enum.SpellBookItemType and Enum.SpellBookItemType.Spell
  local seen = {}
  for line = 1, (book.GetNumSpellBookSkillLines() or 0) do
    local li = book.GetSpellBookSkillLineInfo(line)
    if type(li) == "table" and not li.offSpecID and li.itemIndexOffset and li.numSpellBookItems then
      for slot = li.itemIndexOffset + 1, li.itemIndexOffset + li.numSpellBookItems do
        local info = book.GetSpellBookItemInfo(slot, bank)
        local id = type(info) == "table" and plain(info.spellID)
        if type(id) == "number" and not seen[id] and plain(info.name) == name
          and (spellKind == nil or info.itemType == nil or info.itemType == spellKind) then
          seen[id] = true
          local sub = plain(info.subName)
          if (type(sub) ~= "string" or sub == "") and C_Spell.GetSpellSubtext then
            sub = plain(C_Spell.GetSpellSubtext(id))
          end
          out[#out + 1] = { id = id, rank = R.RankNumber(sub) }
        end
      end
    end
  end
  return R.SortRanks(out)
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

-- One rank's numbers from its live tooltip (healing power included; no crits or overheal), or
-- nil while the client hasn't loaded the text.
local function readStats(id)
  local desc = C_Spell.GetSpellDescription and plain(C_Spell.GetSpellDescription(id))
  local lo, hi = R.ParseHeal(desc)
  if not lo then
    if C_Spell.RequestLoadSpellData then
      C_Spell.RequestLoadSpellData(id)
    end
    return nil
  end
  local info = C_Spell.GetSpellInfo and C_Spell.GetSpellInfo(id)
  local castMs = type(info) == "table" and plain(info.castTime) or nil
  return R.Stats(lo, hi, castMs, manaCost(id))
end

-- --------------------------------------------------------------------------- drawing

local function slotOf(id)
  local on = {}
  for slot = 1, R.SLOTS do
    if active[slot] == id then
      on[#on + 1] = slot
    end
  end
  return on
end

-- Text and badges only: safe in combat.
local function redraw()
  for _, row in ipairs(rows) do
    local r = row.rankData
    if r then
      local s = r.stats
      row.rankText:SetText(r.rank and ("R" .. r.rank) or "R?")
      row.avgText:SetText(s and R.Fmt(s.avg) or "?")
      row.hpsText:SetText(s and (s.hps and (R.Fmt(s.hps) .. "/s") or "?") or "")
      row.hpmText:SetText(s and s.hpm and (R.Fmt(s.hpm, 2) .. "/m") or "")
      for slot = 1, R.SLOTS do
        local badge = row.badges[slot]
        local lit = active[slot] == r.id
        local c = SLOT_COLOURS[slot]
        badge.bg:SetColorTexture(c[1], c[2], c[3], lit and 0.9 or 0.12)
        badge.label:SetText(R.KeyLabel(db.keys[slot]))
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
  GameTooltip:AddLine("Healing Wave" .. (r.rank and (" (Rank " .. r.rank .. ")") or ""))
  local s = r.stats
  if s then
    GameTooltip:AddLine(string.format("Heals %d to %d (average %s)", s.min, s.max, R.Fmt(s.avg)), 1, 1, 1)
    GameTooltip:AddLine(string.format("%s s cast, %s mana", R.Fmt(s.cast, 1), R.Fmt(s.cost)), 1, 1, 1)
    GameTooltip:AddLine(string.format("%s healing per second of casting, %s per mana", R.Fmt(s.hps),
      s.hpm and R.Fmt(s.hpm, 2) or "?"), 1, 1, 1)
    GameTooltip:AddLine("From the spell's tooltip: your healing power, no crits or overheal.", 0.6, 0.6, 0.6, true)
  else
    GameTooltip:AddLine("Numbers not read yet (they refresh out of combat).", 0.6, 0.6, 0.6, true)
  end
  local on = slotOf(r.id)
  if #on > 0 then
    local keys = {}
    for i, slot in ipairs(on) do
      keys[i] = db.keys[slot]
    end
    GameTooltip:AddLine("On " .. table.concat(keys, ", "), 0.3, 1, 0.4)
  end
  GameTooltip:AddLine("Press " .. table.concat(db.keys, " / ")
    .. " (or click left / right / middle) to put this rank on that key.", 1, 0.82, 0, true)
  GameTooltip:Show()
end

-- --------------------------------------------------------------------------- secure snippets

local ON_ENTER = string.format([[
  local name = self:GetName()
  for slot = 1, %d do
    local key = self:GetAttribute("hr-key" .. slot)
    if key and key ~= "" then
      self:SetBindingClick(true, key, name, "HealRanksSlot" .. slot)
    end
  end
]], R.SLOTS)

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

local function createCasts()
  for slot = 1, R.SLOTS do
    -- Same set-up as EllesmereUI's rank proxies: a 1 px invisible button the macro /clicks.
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
  header:SetSize(ROW_W, ROW_H)
  header:SetMovable(true)
  header:SetClampedToScreen(true)
  placeHeader()

  grip = CreateFrame("Frame", nil, header)
  grip:SetSize(ROW_W, 14)
  grip:SetPoint("BOTTOMLEFT", header, "TOPLEFT", 0, 1)
  grip:EnableMouse(true)
  local bg = grip:CreateTexture(nil, "BACKGROUND")
  bg:SetAllPoints()
  bg:SetColorTexture(0.2, 0.5, 0.8, 0.7)
  local label = grip:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  label:SetPoint("CENTER")
  label:SetText("Drag, then /healranks lock")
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

local function text(row, x, w, justify)
  local fs = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  fs:SetPoint("LEFT", row, "LEFT", x, 0)
  fs:SetWidth(w)
  fs:SetJustifyH(justify)
  return fs
end

local function createRow(i)
  local row = CreateFrame("Button", "HealRanksRank" .. i, header,
    "SecureHandlerClickTemplate, SecureHandlerEnterLeaveTemplate, SecureHandlerShowHideTemplate")
  row:SetSize(ROW_W, ROW_H - 1)
  row:RegisterForClicks("AnyUp", "AnyDown") -- a pick is idempotent, so either edge may set it
  for slot = 1, R.SLOTS do
    row:SetFrameRef("hr-cast" .. slot, casts[slot])
    row:SetAttribute("hr-slot-" .. R.SlotButton(slot), slot)
  end
  for button, slot in pairs(R.CLICK_SLOTS) do
    row:SetAttribute("hr-slot-" .. button, slot)
  end
  row:SetAttribute("_onenter", ON_ENTER)
  row:SetAttribute("_onleave", CLEAR)
  row:SetAttribute("_onhide", CLEAR)
  row:SetAttribute("_onclick", ON_CLICK)

  local bg = row:CreateTexture(nil, "BACKGROUND")
  bg:SetAllPoints()
  bg:SetColorTexture(0, 0, 0, 0.6)
  local hl = row:CreateTexture(nil, "HIGHLIGHT")
  hl:SetAllPoints()
  hl:SetColorTexture(1, 1, 1, 0.12)

  row.badges = {}
  for slot = 1, R.SLOTS do
    local badge = {}
    badge.bg = row:CreateTexture(nil, "ARTWORK")
    badge.bg:SetSize(BADGE_W - 2, ROW_H - 5)
    badge.bg:SetPoint("LEFT", row, "LEFT", 2 + (slot - 1) * BADGE_W, 0)
    badge.label = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    badge.label:SetPoint("CENTER", badge.bg, "CENTER")
    row.badges[slot] = badge
  end
  local x = COLUMNS_X
  for _, c in ipairs(COLUMNS) do
    x = x + c.gap
    row[c.key] = text(row, x, c.w, c.justify)
    x = x + c.w
  end

  -- Called from the secure OnClick through CallMethod, so in combat too: record and redraw only.
  function row:Picked(slot)
    if self.rankData and char and slot and casts[slot] then
      char.slots[slot] = self.rankData.id
      active[slot] = self.rankData.id
      redraw()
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

-- --------------------------------------------------------------------------- out-of-combat updates

local function applyKeys()
  for _, row in ipairs(rows) do
    for slot = 1, R.SLOTS do
      row:SetAttribute("hr-key" .. slot, db.keys[slot])
    end
  end
end

local function applySlots()
  -- Resolved into `active` only: a spellbook read that misses a rank (still loading) must not
  -- overwrite the saved pick, which comes back once the rank is seen again.
  active = R.ResolveSlots(char.slots, ranks)
  for slot = 1, R.SLOTS do
    casts[slot]:SetAttribute("spell", active[slot])
  end
end

local function applyVisibility()
  local rule
  if #ranks == 0 then
    rule = "hide"
  elseif not db.locked or db.show == "always" then
    rule = "show"
  else
    rule = "[group] show; hide"
  end
  RegisterStateDriver(header, "visibility", rule)
  if db.locked then
    grip:Hide()
  else
    grip:Show()
  end
end

-- Rows for the known ranks, lowest at the bottom.
local function layout()
  for i, r in ipairs(ranks) do
    local row = rows[i] or createRow(i)
    row.rankData = r
    row:SetAttribute("hr-spell", r.id)
    row:ClearAllPoints()
    row:SetPoint("BOTTOMLEFT", header, "BOTTOMLEFT", 0, (i - 1) * ROW_H)
    row:Show()
  end
  for i = #ranks + 1, #rows do
    rows[i].rankData = nil
    rows[i]:Hide()
  end
  header:SetHeight(math.max(1, #ranks) * ROW_H)
end

local scheduleStats

local function refreshStats()
  statsQueued = false
  if inCombat() then
    pending.stats = true
    return
  end
  local missing = false
  for _, r in ipairs(ranks) do
    local s = readStats(r.id)
    if s then
      r.stats = s
    else
      missing = true
    end
  end
  redraw()
  if missing and retries < 5 then
    retries = retries + 1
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

local function rebuild()
  if inCombat() then
    pending.rebuild = true
    return
  end
  local old = {}
  for _, r in ipairs(ranks) do
    old[r.id] = r.stats
  end
  ranks = readRanks()
  for _, r in ipairs(ranks) do
    r.stats = old[r.id]
  end
  layout()
  applyKeys()
  applySlots()
  applyVisibility()
  retries = 0
  refreshStats()
end

local function afterCombat()
  if pending.stopMove then
    pending.stopMove = nil
    header:StopMovingOrSizing()
    savePoint()
  end
  if pending.rebuild then
    pending.rebuild, pending.show, pending.stats = nil, nil, nil
    rebuild()
    return
  end
  if pending.show then
    pending.show = nil
    applyVisibility()
  end
  if pending.stats then
    pending.stats = nil
    refreshStats()
  end
end

-- --------------------------------------------------------------------------- slash command

local function makeMacros()
  if inCombat() then
    say("can't make macros in combat.")
    return
  end
  local icon = C_Spell.GetSpellTexture and C_Spell.GetSpellTexture(BASE_SPELL) or 136052
  for slot = 1, R.SLOTS do
    local name = "HealRanks" .. slot
    if GetMacroIndexByName(name) == 0 then
      local _, perChar = GetNumMacros()
      if (perChar or 0) >= (MAX_CHARACTER_MACROS or 18) then
        say("no free character macro slot for " .. name .. ".")
        return
      end
      CreateMacro(name, icon, "/click " .. name, true)
      say("made the character macro " .. name .. ": /click " .. name)
    else
      say(name .. " already exists.")
    end
  end
  say("Now bind them in EllesmereUI's click-cast as Macro hover keys (" .. table.concat(db.keys, ", ") .. ").")
end

local function status()
  local parts = {}
  for slot = 1, R.SLOTS do
    local id = active[slot]
    local label = "?"
    for _, r in ipairs(ranks) do
      if r.id == id then
        label = "rank " .. (r.rank or "?")
      end
    end
    parts[slot] = db.keys[slot] .. " = " .. label
  end
  say(table.concat(parts, ", ") .. (#ranks == 0 and " (no Healing Wave ranks known)" or ""))
  say("/healranks lock | unlock | show group | show always | keys 1 2 3 | macros | reset")
end

local function slash(msg)
  local words = {}
  for w in (msg or ""):gmatch("%S+") do
    words[#words + 1] = w
  end
  local cmd = (words[1] or ""):lower()
  if cmd == "lock" or cmd == "unlock" then
    db.locked = cmd == "lock"
    if inCombat() then
      pending.show = true
      say("after combat.")
    else
      applyVisibility()
    end
  elseif cmd == "show" and (words[2] == "group" or words[2] == "always") then
    db.show = words[2]
    if inCombat() then
      pending.show = true
      say("after combat.")
    else
      applyVisibility()
    end
  elseif cmd == "keys" and #words == R.SLOTS + 1 then
    if inCombat() then
      say("change keys out of combat.")
      return
    end
    local keys, seen = {}, {}
    for slot = 1, R.SLOTS do
      local key = words[slot + 1]:upper()
      if not R.ValidKey(key) or seen[key] then
        say("not a usable set of keys: " .. key .. " (three different keys, modifiers SHIFT-, CTRL-, ALT-).")
        return
      end
      seen[key], keys[slot] = true, key
    end
    db.keys = keys
    applyKeys()
    redraw()
    say("picker keys: " .. table.concat(db.keys, ", "))
  elseif cmd == "macros" then
    makeMacros()
  elseif cmd == "reset" then
    if inCombat() then
      say("not in combat.")
      return
    end
    db.point = nil
    placeHeader()
  else
    status()
  end
end

-- --------------------------------------------------------------------------- events

local events = CreateFrame("Frame")

-- Events past the basics are registered only when the client says they exist.
local CORE_EVENTS = { SPELLS_CHANGED = true, PLAYER_REGEN_ENABLED = true, PLAYER_EQUIPMENT_CHANGED = true }

local function register(event)
  local valid = C_EventUtils and C_EventUtils.IsEventValid
  if CORE_EVENTS[event] or (valid and valid(event)) then
    events:RegisterEvent(event)
  end
end

local function init()
  HealRanksDB = type(HealRanksDB) == "table" and HealRanksDB or {}
  db = HealRanksDB
  if type(db.keys) ~= "table" or #db.keys ~= R.SLOTS then
    db.keys = { unpack(R.DEFAULT_KEYS) }
  end
  if db.locked == nil then
    db.locked = false -- unlocked until first placed
  end
  db.show = db.show == "always" and "always" or "group"
  db.chars = type(db.chars) == "table" and db.chars or {}
  local key = charName()
  if key == "?" then
    char = {} -- name not known yet: picks last this session only
  else
    db.chars[key] = type(db.chars[key]) == "table" and db.chars[key] or {}
    char = db.chars[key]
  end
  char.slots = type(char.slots) == "table" and char.slots or {}

  SLASH_HEALRANKS1 = "/healranks"
  SLASH_HEALRANKS2 = "/hranks"
  SlashCmdList.HEALRANKS = slash

  createCasts()
  createHeader()
  rebuild()
  for _, e in ipairs({ "SPELLS_CHANGED", "PLAYER_REGEN_ENABLED", "PLAYER_EQUIPMENT_CHANGED", "PLAYER_DAMAGE_DONE_MODS",
    "TRAIT_CONFIG_UPDATED", "PLAYER_TALENT_UPDATE", "SPELL_DATA_LOAD_RESULT" }) do
    register(e)
  end
  events:RegisterUnitEvent("UNIT_AURA", "player")
end

events:RegisterEvent("PLAYER_LOGIN")
events:SetScript("OnEvent", function(_, event)
  if event == "PLAYER_LOGIN" then
    local _, class = UnitClass("player")
    if class == "SHAMAN" then
      init()
    end
  elseif event == "SPELLS_CHANGED" then
    rebuild()
  elseif event == "PLAYER_REGEN_ENABLED" then
    afterCombat()
  else
    scheduleStats()
  end
end)

-- For the tests.
ns.internal = { rows = rows, casts = casts, ranks = function() return ranks end, active = function() return active end }
