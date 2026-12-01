-- HealRanks: pure logic, and the addon against small stubs of its own (not stubs.lua). The stubs
-- refuse insecure changes to protected frames in combat, run secure snippets in an empty
-- environment with frame handles only, and keep override bindings per owner.
local T = ...
local tests = {}
local dir = T.testDir .. "../"

local function loadRanks()
  local ns = {}
  assert(loadfile(dir .. "Ranks.lua"))("HealRanks", ns)
  return ns.Ranks
end

-- --------------------------------------------------------------------------- pure logic

function tests.parse_heal()
  local R = loadRanks()
  T.eq({ R.ParseHeal("Heals a friendly target for 718 to 817.") }, { 718, 817 })
  T.eq({ R.ParseHeal("Heals a friendly target for 1,023 to 1,190.") }, { 1023, 1190 })
  T.eq({ R.ParseHeal("Heals a friendly target for 500.") }, { 500, 500 })
  T.eq(R.ParseHeal("Something else."), nil)
  T.eq(R.ParseHeal(nil), nil)
  T.eq(R.RankNumber("Rank 12"), 12)
  T.eq(R.RankNumber(""), nil)
end

function tests.stats()
  local R = loadRanks()
  local s = R.Stats(718, 817, 2609, 323)
  T.eq(s.avg, 767.5)
  T.ok(math.abs(s.hps - 767.5 / 2.609) < 1e-9, "hps over the cast time")
  T.ok(math.abs(s.hpm - 767.5 / 323) < 1e-9, "hpm")
  local quick = R.Stats(40, 50, 1304, 24)
  T.eq(quick.hps, 45 / 1.5, "a cast under the GCD counts as a GCD")
  T.eq(R.Stats(10, 20, 1000, 0).hpm, nil)
  T.eq(R.Stats(nil, 20), nil)
  local noCast = R.Stats(10, 20, nil, 5)
  T.eq({ noCast.cast, noCast.hps, noCast.hpm }, { nil, nil, 3 }, "unknown cast time: no per-second figure")
end

function tests.default_and_saved_slots()
  local R = loadRanks()
  local ranks = {}
  for i = 1, 7 do
    ranks[i] = { id = 100 + i, rank = i }
  end
  T.eq(R.DefaultSlots(ranks, 3), { 104, 105, 107 }, "ranks 4, 5, 7: the user's own set-up")
  T.eq(R.DefaultSlots(ranks, 1), { 104 }, "a key's default doesn't depend on the count")
  T.eq(R.DefaultSlots(ranks, 2), { 104, 105 })
  T.eq(R.DefaultSlots(ranks, 5), { 104, 105, 107, 107, 107 }, "extra keys: the top rank")
  T.eq(R.DefaultSlots({ { id = 1 }, { id = 2 } }, 9)[1], 1, "never below rank 1")
  T.eq(R.DefaultSlots({ { id = 1 }, { id = 2 } }, 3), { 1, 1, 2 })
  T.eq(R.DefaultSlots({}, 3), {})
  T.eq(R.ResolveSlots({ 106, 999, nil }, ranks, 3), { 106, 105, 107 })
  T.eq(R.ResolveSlots({ 106, 999, nil, 101 }, ranks, 4), { 106, 105, 107, 101 })
  T.eq(R.ResolveSlots(nil, ranks, 3), { 104, 105, 107 })
  T.eq({ R.ClampCount(0), R.ClampCount(12), R.ClampCount("4"), R.ClampCount(nil), R.ClampCount(2.7) }, { 1, 9, 4, 3, 2 })
  T.eq({ R.KeyRange(1), R.KeyRange(3) }, { "1", "1-3" })
  local sorted = R.SortRanks({ { id = 3, rank = 3 }, { id = 9 }, { id = 1, rank = 1 }, { id = 8 } })
  T.eq({ sorted[1].id, sorted[2].id, sorted[3].id, sorted[4].id }, { 1, 3, 9, 8 })
end

function tests.visibility_rules()
  local R = loadRanks()
  T.eq(R.VisibilityRule("group", true, true), "[group] show; hide")
  T.eq(R.VisibilityRule("party", true, true), "[group:raid] hide; [group] show; hide")
  T.eq(R.VisibilityRule("groupcombat", true, true), "[group,combat] show; hide")
  T.eq(R.VisibilityRule("combat", true, true), "[combat] show; hide")
  T.eq(R.VisibilityRule("always", true, true), "show")
  T.eq(R.VisibilityRule("never", true, true), "hide")
  T.eq(R.VisibilityRule("never", false, true), "show", "unlocked: shown to be placed")
  T.eq(R.VisibilityRule("always", false, false), "hide", "no ranks known")
  T.eq(R.VisibilityRule("bogus", true, true), "[group] show; hide")
end

-- --------------------------------------------------------------------------- stubs

-- Healing Wave ranks as a level 44 shaman's capture of 2026-12-01 has them.
local HW = {
  { 331, 1, 40, 51, 1304, 24 }, { 332, 2, 73, 88, 1739, 43 }, { 547, 3, 140, 165, 2174, 76 },
  { 913, 4, 283, 326, 2609, 147 }, { 939, 5, 385, 440, 2609, 190 }, { 959, 6, 531, 604, 2609, 252 },
  { 8005, 7, 718, 817, 2609, 323 },
}
local RANK8 = { 10395, 8, 900, 1000, 2609, 400 }

local function newEnv(opts)
  opts = opts or {}
  local env = { combat = false, secure = false, bindings = {}, timers = {}, messages = {}, drivers = {}, macros = {},
    class = opts.class or "SHAMAN", spells = {}, secret = {} }
  for _, s in ipairs(HW) do
    env.spells[#env.spells + 1] = s
  end

  local function guard(frame, what)
    if frame.protected and env.combat and not env.secure then
      error("insecure " .. what .. " on protected " .. tostring(frame.name) .. " in combat", 3)
    end
  end

  local Region = {}
  Region.__index = Region
  for _, m in ipairs({ "SetAllPoints", "SetSize", "SetJustifyH" }) do
    Region[m] = function() end
  end
  function Region:SetPoint(_, _, _, x) self.x = x end
  function Region:ClearAllPoints() self.x = nil end
  function Region:Show() self.shown = true end
  function Region:Hide() self.shown = false end
  function Region:SetWidth(w) self.w = w end
  function Region:SetColorTexture(r, g, b, a) self.color = { r, g, b, a } end
  function Region:SetText(t) self.text = t end
  function Region:GetText() return self.text end
  function Region:SetAlpha(a) self.alpha = a end

  local Frame = {}
  Frame.__index = Frame
  function Frame:GetName() return self.name end
  function Frame:SetAttribute(k, v) guard(self, "SetAttribute") self.attrs[k] = v end
  function Frame:GetAttribute(k) return self.attrs[k] end
  function Frame:SetFrameRef(k, f) guard(self, "SetFrameRef") self.refs[k] = f end
  function Frame:SetSize(w, h) guard(self, "SetSize") self.w, self.h = w, h end
  function Frame:SetHeight(h) guard(self, "SetHeight") self.h = h end
  function Frame:SetPoint(...) guard(self, "SetPoint") self.points[#self.points + 1] = { ... } end
  function Frame:ClearAllPoints() guard(self, "ClearAllPoints") self.points = {} end
  function Frame:GetPoint(i) local p = self.points[i or 1] if p then return p[1], p[2], p[3], p[4], p[5] end end
  function Frame:Show()
    guard(self, "Show")
    local was = self.shown
    self.shown = true
    if not was and self.scripts.OnShow then
      self.scripts.OnShow(self)
    end
  end
  function Frame:Hide()
    guard(self, "Hide")
    if self.shown and self.attrs._onhide then
      env.runSecure(self, "_onhide")
    end
    self.shown = false
  end
  function Frame:IsShown() return self.shown end
  function Frame:SetAlpha(a) self.alpha = a end
  function Frame:EnableMouse() end
  function Frame:SetMovable() end
  function Frame:SetClampedToScreen() end
  function Frame:StartMoving() guard(self, "StartMoving") self.moving = true end
  function Frame:StopMovingOrSizing() self.moving = false end
  function Frame:RegisterForClicks(...) self.clicks = { ... } end
  function Frame:RegisterUnitEvent(e, unit)
    self.events[e] = true
    self.unit = unit
  end
  function Frame:RegisterEvent(e)
    if env.unknownEvents and env.unknownEvents[e] then
      error("Attempt to register unknown event \"" .. e .. "\"")
    end
    self.events[e] = true
  end
  function Frame:SetScript(k, fn) self.scripts[k] = fn end
  function Frame:HookScript(k, fn) self.hooks[k] = fn end
  function Frame:SetFrameStrata() end
  function Frame:RegisterForDrag() end
  function Frame:SetText(t) self.text = t end
  function Frame:SetEnabled(on) self.enabled = on and true or false end
  function Frame:SetChecked(on) self.checked = on and true or false end
  function Frame:GetChecked() return self.checked end
  -- A user click on a button or check box: no-op when disabled, a check box toggles first.
  function Frame:UserClick()
    if self.enabled == false then
      return
    end
    if self.kind == "CheckButton" then
      self.checked = not self.checked
    end
    self.scripts.OnClick(self)
  end
  function Frame:CreateTexture() return setmetatable({}, Region) end
  function Frame:CreateFontString() return setmetatable({}, Region) end

  env.frames = {}
  _G.HealRanksFrame, _G.HealRanksOptions = nil, nil
  for i = 1, 10 do
    _G["HealRanks" .. i] = nil
    _G["HealRanksRank" .. i] = nil
  end
  _G.UIParent = setmetatable({ name = "UIParent", attrs = {}, points = {} }, Frame)
  _G.CreateFrame = function(kind, name, parent, template)
    local f = setmetatable({ kind = kind, name = name, parent = parent, template = template, attrs = {}, refs = {},
      points = {}, scripts = {}, hooks = {}, events = {}, shown = true, children = {} }, Frame)
    if parent and parent.children then
      parent.children[#parent.children + 1] = f
    end
    f.protected = template ~= nil and template:find("Secure", 1, true) ~= nil
    if name then
      _G[name] = f
    end
    env.frames[#env.frames + 1] = f
    return f
  end

  -- A restricted-environment handle: only the methods snippets may use.
  local function handle(f)
    if not f then
      return nil
    end
    return {
      GetName = function() return f.name end,
      GetAttribute = function(_, k) return f.attrs[k] end,
      SetAttribute = function(_, k, v) f.attrs[k] = v end,
      GetFrameRef = function(_, k) return handle(f.refs[k]) end,
      SetBindingClick = function(_, priority, key, target, button)
        env.bindings[key] = { owner = f, target = target, button = button, priority = priority }
      end,
      ClearBindings = function()
        for key, b in pairs(env.bindings) do
          if b.owner == f then
            env.bindings[key] = nil
          end
        end
      end,
      CallMethod = function(_, m, ...) f[m](f, ...) end,
    }
  end

  function env.runSecure(f, attr, ...)
    local body = f.attrs[attr]
    if not body then
      return
    end
    local chunk = assert(loadstring("local self, button, down = ...\n" .. body))
    setfenv(chunk, {})
    local was = env.secure
    env.secure = true
    local ok, err = pcall(chunk, handle(f), ...)
    env.secure = was
    assert(ok, err)
  end

  function env.enter(f)
    env.runSecure(f, "_onenter")
    if f.hooks.OnEnter then
      f.hooks.OnEnter(f)
    end
  end
  function env.leave(f)
    env.runSecure(f, "_onleave")
    if f.hooks.OnLeave then
      f.hooks.OnLeave(f)
    end
  end
  function env.click(f, button)
    env.runSecure(f, "_onclick", button, true)
    env.runSecure(f, "_onclick", button, false)
  end
  -- A key press: the override binding's CLICK if there is one, else nothing.
  function env.press(key)
    local b = env.bindings[key]
    if b then
      env.click(_G[b.target], b.button)
      return true
    end
    return false
  end

  function env.fire(event, ...)
    for _, f in ipairs(env.frames) do
      if f.events[event] and f.scripts.OnEvent then
        f.scripts.OnEvent(f, event, ...)
      end
    end
  end
  function env.runTimers()
    local due = env.timers
    env.timers = {}
    for _, fn in ipairs(due) do
      fn()
    end
  end

  _G.InCombatLockdown = function() return env.combat end
  _G.RegisterStateDriver = function(f, attr, rule)
    guard(f, "RegisterStateDriver")
    env.drivers[f.name .. ":" .. attr] = rule
  end
  _G.issecretvalue = function(v) return env.secret[v] == true end
  _G.UnitClass = function() return "Shaman", env.class end
  _G.UNKNOWNOBJECT = "Unknown"
  _G.UnitName = function() return opts.first or "Test", opts.last or "Shaman" end
  _G.C_EventUtils = not opts.noEventUtils and {
    IsEventValid = function(e) return not (env.unknownEvents and env.unknownEvents[e]) end,
  } or nil
  _G.Enum = { SpellBookSpellBank = { Player = 0 }, SpellBookItemType = { Spell = 1 }, PowerType = { Mana = 0 } }
  _G.C_Timer = { After = function(_, fn) env.timers[#env.timers + 1] = fn end }
  _G.DEFAULT_CHAT_FRAME = { AddMessage = function(_, m) env.messages[#env.messages + 1] = m end }
  _G.SlashCmdList = {}
  _G.UISpecialFrames = {}
  -- opts.settings: the client's Settings canvas API (Options > AddOns).
  _G.Settings = opts.settings and {
    RegisterCanvasLayoutCategory = function(frame, name)
      env.category = { frame = frame, name = name, GetID = function() return 77 end }
      return env.category
    end,
    RegisterAddOnCategory = function(c) env.addOnCategory = c end,
    OpenToCategory = function(id)
      assert(not env.combat, "Settings opened in combat")
      env.openedCategory = id
      env.category.frame:Show()
    end,
  } or nil
  _G.GameTooltip = {
    SetOwner = function(self) self.lines = {} end,
    AddLine = function(self, l) self.lines[#self.lines + 1] = l end,
    Show = function(self) self.shown = true end,
    Hide = function(self) self.shown = false end,
  }
  _G.GetMacroIndexByName = function(n) return env.macros[n] and n or 0 end -- the name stands in for the index
  _G.GetMacroInfo = function(i) local m = env.macros[i] if m then return i, 1, m.body end end
  _G.GetNumMacros = function() local n = 0 for _ in pairs(env.macros) do n = n + 1 end return 0, n end
  _G.CreateMacro = function(name, _, body, perChar)
    assert(not env.combat, "CreateMacro in combat")
    env.macros[name] = { body = body, perChar = perChar }
  end

  local function find(id)
    for _, s in ipairs(env.spells) do
      if s[1] == id then
        return s
      end
    end
  end
  -- Book: a General line (one spell), then Restoration (Lesser Healing Wave and the Healing Waves).
  _G.C_SpellBook = {
    GetNumSpellBookSkillLines = function() return 2 end,
    GetSpellBookSkillLineInfo = function(line)
      if line == 1 then
        return { name = "General", itemIndexOffset = 0, numSpellBookItems = 1 }
      end
      return { name = "Restoration", itemIndexOffset = 1, numSpellBookItems = #env.spells + 1 }
    end,
    GetSpellBookItemInfo = function(slot)
      if slot == 1 then
        return { spellID = 6603, name = "Attack", itemType = 1 }
      elseif slot == 2 then
        return { spellID = 8004, name = "Lesser Healing Wave", subName = "Rank 1", itemType = 1 }
      end
      local s = env.spells[slot - 2]
      return { spellID = s[1], name = "Healing Wave", subName = "Rank " .. s[2], itemType = 1 }
    end,
  }
  _G.C_Spell = {
    GetSpellName = function(id) return id == 331 and "Healing Wave" or nil end,
    GetSpellSubtext = function() return nil end,
    GetSpellDescription = function(id)
      local s = find(id)
      if not s or env.unloaded then
        return ""
      end
      local d = string.format("Heals a friendly target for %d to %d.", s[3], s[4])
      if env.secretDesc then
        env.secret[d] = true
      end
      return d
    end,
    GetSpellInfo = function(id) local s = find(id) return s and { castTime = s[5] } end,
    GetSpellPowerCost = function(id) local s = find(id) return s and { { type = 0, name = "MANA", cost = s[6] } } end,
    RequestLoadSpellData = function(id) env.requested = id end,
    GetSpellTexture = function() return 136052 end,
  }

  function env.load(saved)
    _G.HealRanksDB = saved
    local ns = {}
    assert(loadfile(dir .. "Ranks.lua"))("HealRanks", ns)
    assert(loadfile(dir .. "HealRanks.lua"))("HealRanks", ns)
    assert(loadfile(dir .. "Options.lua"))("HealRanks", ns)
    env.ns = ns
    env.fire("PLAYER_LOGIN")
    return ns
  end
  return env
end

local function rowFor(env, id)
  for _, row in ipairs(env.ns.internal.rows) do
    if row.rankData and row.rankData.id == id then
      return row
    end
  end
end

local function casting(n)
  local out = {}
  for slot = 1, n do
    out[slot] = _G["HealRanks" .. slot] and _G["HealRanks" .. slot].attrs.spell
  end
  return out
end

-- --------------------------------------------------------------------------- addon

function tests.login_builds_casts_and_rows()
  local env = newEnv()
  env.load(nil)
  for slot = 1, 3 do
    local b = _G["HealRanks" .. slot]
    T.ok(b and b.protected, "cast button " .. slot)
    T.eq(b.attrs.type, "spell")
    T.eq(b.attrs.type1, "spell")
    T.eq(b.attrs.unit, "mouseover")
    T.eq(b.attrs.useOnKeyDown, false)
  end
  T.eq(_G.HealRanks4, nil, "three keys by default")
  T.eq(casting(3), { 913, 939, 8005 }, "default picks")
  local rows = env.ns.internal.rows
  T.eq(#rows, 7)
  T.eq(rows[1].attrs["hr-spell"], 331, "lowest rank at the bottom")
  T.eq(rows[7].attrs["hr-spell"], 8005)
  T.eq(rows[7].rankText.text, "R7")
  T.eq(rows[7].avgText.text, "768") -- 767.5 rounds up
  T.eq(rows[7].hpmText.text, "2.38/m")
  T.eq(rows[1].hpsText.text, "30/s", "rank 1's 1.3 s cast counts as a GCD")
  T.eq(rows[3].attrs["hr-count"], 3)
  T.eq(rows[3].attrs["hr-key2"], "2")
  T.eq(rows[3].attrs["hr-slot-HealRanksSlot3"], 3)
  T.eq(rows[3].attrs["hr-slot-RightButton"], nil, "mouse clicks don't pick")
  T.ok(rows[3].refs["hr-cast1"] == HealRanks1, "frame ref to the cast button")
  T.eq(env.drivers["HealRanksFrame:visibility"], "show", "unlocked until first placed")
  T.eq(rows[7].badges[3].bg.color[4], 0.9, "rank 7 lit on key 3")
  T.eq(rows[7].badges[3].label.text, "3")
  T.eq(rows[6].badges[3].bg.color[4], 0.12)
  T.eq(env.ns.internal.active(), { 913, 939, 8005 })
  T.eq(HealRanksDB.chars["Test Shaman"].slots, {}, "defaults aren't saved as picks")
  T.eq(HealRanksDB.count, 3)
  T.eq(HealRanksDB.show, "group")
end

function tests.columns_fit_the_row()
  for _, n in ipairs({ 1, 3, 9 }) do
    local env = newEnv()
    env.load({ count = n })
    local row = env.ns.internal.rows[7]
    local last = 2 + n * 17
    for _, key in ipairs({ "rankText", "avgText", "hpsText", "hpmText" }) do
      local fs = row[key]
      T.ok(fs.x >= last, key .. " starts after the previous column ends (" .. n .. " keys)")
      last = fs.x + fs.w
    end
    T.ok(last <= row.w, "last column ends inside the row (" .. last .. " > " .. row.w .. ")")
    T.ok(row.hpmText.w >= 44, "room for 12.34/m")
  end
end

function tests.pick_in_combat_with_a_key()
  local env = newEnv()
  env.load(nil)
  env.combat = true
  local row6 = rowFor(env, 959)
  T.eq(env.press("2"), false, "no picker binding before hovering")
  env.enter(row6)
  T.eq(env.bindings["1"].target, "HealRanksRank6")
  T.eq(env.bindings["3"].button, "HealRanksSlot3")
  T.eq(env.bindings["4"], nil, "only as many keys as set")
  T.ok(GameTooltip.shown, "tooltip")
  T.ok(env.press("2"))
  T.eq(HealRanks2.attrs.spell, 959, "key 2 now casts rank 6")
  T.eq(HealRanks1.attrs.spell, 913, "other keys unchanged")
  T.eq(HealRanksDB.chars["Test Shaman"].slots[2], 959)
  T.eq(env.ns.internal.active()[2], 959)
  T.eq(row6.badges[2].bg.color[4], 0.9)
  T.eq(rowFor(env, 939).badges[2].bg.color[4], 0.12, "old rank's badge off")
  env.leave(row6)
  T.eq(next(env.bindings), nil, "bindings cleared on leave")
  T.ok(not GameTooltip.shown)
  T.eq(env.press("2"), false)
end

function tests.mouse_clicks_do_nothing()
  local env = newEnv()
  env.load(nil)
  env.combat = true
  for _, b in ipairs({ "LeftButton", "RightButton", "MiddleButton", "Button4" }) do
    env.click(rowFor(env, 331), b)
  end
  T.eq(casting(3), { 913, 939, 8005 })
end

function tests.five_keys()
  local env = newEnv()
  env.load({ count = 5, locked = true })
  T.eq(casting(5), { 913, 939, 8005, 8005, 8005 })
  T.eq(_G.HealRanks6, nil)
  env.combat = true
  local row = rowFor(env, 331)
  env.enter(row)
  T.ok(env.press("5"))
  T.eq(HealRanks5.attrs.spell, 331)
  T.eq(env.bindings["6"], nil)
  T.eq(#row.badges, 5)
end

function tests.hide_clears_bindings()
  local env = newEnv()
  env.load(nil)
  local row = rowFor(env, 939)
  env.enter(row)
  T.ok(env.bindings["1"])
  row:Hide()
  T.eq(next(env.bindings), nil)
end

function tests.saved_picks_restored_and_checked()
  local env = newEnv()
  env.load({ keys = { "SHIFT-1", "2", "3" }, locked = true, show = "party",
    chars = { ["Test Shaman"] = { slots = { 331, 12345, 959 } } } })
  T.eq(casting(3), { 331, 939, 959 }, "unknown id falls back to the default")
  T.eq(HealRanksDB.chars["Test Shaman"].slots, { 331, 12345, 959 }, "the saved pick is kept")
  T.eq(env.drivers["HealRanksFrame:visibility"], "[group:raid] hide; [group] show; hide")
  T.eq(HealRanksDB.keys, nil, "0.1's custom keys dropped")
  T.eq(rowFor(env, 331).attrs["hr-key1"], "1")
end

function tests.new_rank_in_combat_waits()
  local env = newEnv()
  env.load({ locked = true, chars = { ["Test Shaman"] = { slots = { [3] = 8005 } } } })
  env.combat = true
  env.spells[#env.spells + 1] = RANK8
  env.fire("SPELLS_CHANGED") -- must not touch protected frames now
  T.eq(#env.ns.internal.ranks(), 7)
  env.combat = false
  env.fire("PLAYER_REGEN_ENABLED")
  T.eq(#env.ns.internal.ranks(), 8)
  T.eq(rowFor(env, 10395).avgText.text, "950")
  T.eq(HealRanks3.attrs.spell, 8005, "a saved pick stays on its rank")
  T.eq(HealRanks2.attrs.spell, 959, "an unpicked key follows the new top rank (two below it)")
end

function tests.stats_wait_for_tooltips_and_skip_secrets()
  local env = newEnv()
  env.unloaded = true
  env.load({ locked = true })
  T.eq(rowFor(env, 8005).avgText.text, "?")
  T.ok(env.requested, "asked the client to load spell data")
  env.unloaded = false
  env.runTimers()
  T.eq(rowFor(env, 8005).avgText.text, "768")

  local env2 = newEnv()
  env2.secretDesc = true
  env2.load({ locked = true })
  T.eq(rowFor(env2, 8005).avgText.text, "?", "secret text is not read")
end

function tests.stats_refresh_waits_for_combat_end()
  local env = newEnv()
  env.load({ locked = true })
  env.combat = true
  env.spells[7] = { 8005, 7, 818, 917, 2609, 323 } -- more healing power
  env.fire("UNIT_AURA", "player")
  env.runTimers()
  T.eq(rowFor(env, 8005).avgText.text, "768", "no reads in combat")
  env.combat = false
  env.fire("PLAYER_REGEN_ENABLED")
  T.eq(rowFor(env, 8005).avgText.text, "868")
end

-- The standalone options window (no Settings API).
function tests.options_window()
  local env = newEnv()
  env.load(nil)
  local O = env.ns.Options
  local c = O.controls
  SlashCmdList.HEALRANKS("")
  T.ok(HealRanksOptions:IsShown(), "/healranks opens the options")
  T.eq(c.count.text, "3")
  T.ok(c.modes.group.checked and not c.modes.always.checked)
  T.ok(c.status.text:find("1 = rank 4, 2 = rank 5, 3 = rank 7", 1, true), c.status.text)

  c.plus:UserClick()
  T.eq(HealRanksDB.count, 4)
  T.eq(c.count.text, "4")
  T.eq(casting(4), { 913, 939, 8005, 8005 }, "keys 1-3 keep their defaults")
  T.eq(rowFor(env, 331).attrs["hr-count"], 4)
  T.eq(#rowFor(env, 331).badges, 4)
  c.minus:UserClick()
  c.minus:UserClick()
  T.eq(HealRanksDB.count, 2)
  T.eq(casting(4), { 913, 939, nil, nil }, "keys above the count cast nothing")
  T.ok(not rowFor(env, 331).badges[3].bg.shown, "extra badges hidden")
  T.eq(rowFor(env, 331).attrs["hr-count"], 2)
  c.minus:UserClick()
  T.eq(HealRanksDB.count, 1)
  T.eq(c.minus.enabled, false, "no fewer than one key")
  T.ok(c.macroHint.text:find("HealRanks1 (", 1, true), c.macroHint.text)

  c.lock:UserClick()
  T.eq(HealRanksDB.locked, true)
  c.modes.combat:UserClick()
  T.eq(HealRanksDB.show, "combat")
  T.eq(env.drivers["HealRanksFrame:visibility"], "[combat] show; hide")
  T.ok(c.modes.combat.checked and not c.modes.group.checked, "one mode checked")
  c.modes.combat:UserClick() -- clicking the checked mode again keeps it
  T.ok(c.modes.combat.checked)
  T.eq(HealRanksDB.show, "combat")

  c.macros:UserClick()
  T.eq(env.macros.HealRanks1, { body = "/click HealRanks1", perChar = true })
  T.eq(env.macros.HealRanks2, nil, "macros for the keys in use")
  T.ok(env.messages[#env.messages]:find("macros HealRanks1 are ready", 1, true), env.messages[#env.messages])

  -- Changes made elsewhere show in the open window.
  env.combat = true
  env.enter(rowFor(env, 959))
  env.press("1")
  T.ok(c.status.text:find("1 = rank 6", 1, true), c.status.text)
  env.combat = false
  SlashCmdList.HEALRANKS("unlock")
  T.eq(c.lock.checked, false)

  SlashCmdList.HEALRANKS("")
  T.ok(not HealRanksOptions:IsShown(), "/healranks again closes the window")
end

function tests.options_locked_in_combat()
  local env = newEnv()
  env.load({ locked = true })
  local c = env.ns.Options.controls
  SlashCmdList.HEALRANKS("")
  env.fire("PLAYER_REGEN_DISABLED") -- lockdown not on yet while this runs
  env.combat = true
  T.eq(c.plus.enabled, false)
  T.eq(c.modes.always.enabled, false)
  T.ok(c.combatNote.shown)
  -- Even a click that gets through changes nothing protected.
  c.plus.scripts.OnClick(c.plus)
  T.eq(HealRanksDB.count, 3)
  c.lock.checked = false
  c.lock.scripts.OnClick(c.lock)
  T.eq(HealRanksDB.locked, true)
  T.eq(c.lock.checked, true, "check box put back")
  env.combat = false
  env.fire("PLAYER_REGEN_ENABLED")
  T.eq(c.plus.enabled, true)
  T.ok(not c.combatNote.shown)
end

function tests.options_in_settings()
  local env = newEnv({ settings = true })
  env.load(nil)
  T.eq(env.addOnCategory and env.addOnCategory.name, "HealRanks")
  T.ok(env.category.frame == HealRanksOptions)
  SlashCmdList.HEALRANKS("")
  T.eq(env.openedCategory, 77)
  T.eq(env.ns.Options.controls.count.text, "3")
  env.openedCategory = nil
  env.combat = true
  SlashCmdList.HEALRANKS("")
  T.eq(env.openedCategory, nil, "not opened in combat")
end

function tests.slash_shortcuts()
  local env = newEnv()
  env.load(nil)
  local slash = SlashCmdList.HEALRANKS
  slash("lock")
  T.eq(env.drivers["HealRanksFrame:visibility"], "[group] show; hide")
  env.combat = true
  slash("unlock")
  T.eq(HealRanksDB.locked, true, "refused in combat")
  slash("macros")
  T.eq(next(env.macros), nil, "no macros in combat")
  env.combat = false
  slash("macros")
  T.eq(env.macros.HealRanks3, { body = "/click HealRanks3", perChar = true })
  slash("status")
  T.ok(env.messages[#env.messages]:find("3 = rank 7", 1, true))
end

function tests.macros_checked_before_making()
  local env = newEnv()
  env.load(nil)
  env.macros.HealRanks2 = { body = "/stopmacro [dead]\n/click HealRanks2", perChar = true }
  SlashCmdList.HEALRANKS("macros")
  T.eq(env.macros.HealRanks1.body, "/click HealRanks1")
  T.eq(env.macros.HealRanks2.body, "/stopmacro [dead]\n/click HealRanks2", "the player's macro isn't overwritten")
  T.ok(env.messages[#env.messages]:find("HealRanks2 exists", 1, true), env.messages[#env.messages])

  local env2 = newEnv()
  env2.load(nil)
  _G.MAX_CHARACTER_MACROS = 2 -- two free slots, three macros needed
  SlashCmdList.HEALRANKS("macros")
  _G.MAX_CHARACTER_MACROS = nil
  T.eq(next(env2.macros), nil, "none made when they don't all fit")
end

function tests.partial_spellbook_keeps_saved_picks()
  local env = newEnv()
  env.load({ locked = true, chars = { ["Test Shaman"] = { slots = { 547, 939, 959 } } } })
  local full = env.spells
  env.spells = { full[1], full[2] } -- a read while the book is still loading
  env.fire("SPELLS_CHANGED")
  T.eq(HealRanksDB.chars["Test Shaman"].slots, { 547, 939, 959 })
  env.spells = full
  env.fire("SPELLS_CHANGED")
  T.eq(casting(3), { 547, 939, 959 })
end

function tests.unknown_name_not_saved()
  local env = newEnv({ first = "Unknown", last = "" })
  env.load(nil)
  env.enter(rowFor(env, 331))
  env.press("1")
  T.eq(HealRanks1.attrs.spell, 331)
  T.eq(next(HealRanksDB.chars), nil, "no shared 'Unknown' entry")
end

function tests.drag_finishes_after_combat()
  local env = newEnv()
  env.load(nil)
  local grip
  for _, f in ipairs(env.frames) do
    if f.scripts.OnMouseUp then
      grip = f
    end
  end
  grip.scripts.OnMouseDown(grip)
  T.ok(HealRanksFrame.moving)
  env.combat = true
  grip.scripts.OnMouseUp(grip) -- must not touch the protected header now
  T.ok(HealRanksFrame.moving)
  env.combat = false
  env.fire("PLAYER_REGEN_ENABLED")
  T.ok(not HealRanksFrame.moving)
end

function tests.not_a_shaman()
  local env = newEnv({ class = "MAGE" })
  env.load(nil)
  T.eq(_G.HealRanksFrame, nil)
  T.eq(_G.HealRanks1, nil)
  T.eq(#env.ns.internal.rows, 0)
  T.eq(SlashCmdList.HEALRANKS, nil)
end

function tests.stub_refuses_insecure_changes_in_combat()
  local env = newEnv()
  env.load(nil)
  env.combat = true
  T.ok(not pcall(HealRanks1.SetAttribute, HealRanks1, "spell", 331), "insecure SetAttribute must fail")
  T.ok(not pcall(env.ns.internal.rows[1].Hide, env.ns.internal.rows[1]), "insecure Hide must fail")
  T.ok(not pcall(env.runSecure, { attrs = { _onclick = "UnitName('player')" } }, "_onclick"),
    "snippets see no globals")
end

function tests.unknown_events_skipped()
  local env = newEnv()
  env.unknownEvents = { TRAIT_CONFIG_UPDATED = true }
  env.load(nil)
  T.eq(#env.ns.internal.rows, 7)
  local f = env.frames[1]
  T.ok(f.events.PLAYER_DAMAGE_DONE_MODS and not f.events.TRAIT_CONFIG_UPDATED)
  T.eq(f.unit, "player", "UNIT_AURA for the player only")

  local env2 = newEnv({ noEventUtils = true })
  env2.load(nil)
  local f2 = env2.frames[1]
  T.ok(f2.events.SPELLS_CHANGED and f2.events.PLAYER_REGEN_DISABLED and not f2.events.PLAYER_DAMAGE_DONE_MODS,
    "only the basics without IsEventValid")
end

-- Every test replaces globals (CreateFrame, C_Spell, ...): put them back afterwards so the suites
-- after this one run against their own stubs.
for name, fn in pairs(tests) do
  tests[name] = function()
    local saved = {}
    for k, v in pairs(_G) do
      saved[k] = v
    end
    local ok, err = pcall(fn)
    for k in pairs(_G) do
      if saved[k] == nil then
        _G[k] = nil
      end
    end
    for k, v in pairs(saved) do
      _G[k] = v
    end
    if not ok then
      error(err, 0)
    end
  end
end

return tests
