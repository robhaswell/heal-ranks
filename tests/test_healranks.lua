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

function tests.parse_amount()
  local R = loadRanks()
  T.eq({ R.ParseAmount("Heals a friendly target for 718 to 817.") }, { 718, 817 })
  T.eq({ R.ParseAmount("Heals a friendly target for 1,023 to 1,190.") }, { 1023, 1190 })
  T.eq({ R.ParseAmount("Heals a friendly target for 500.") }, { 500, 500 })
  T.eq({ R.ParseAmount("Heals the target of 45 damage over 15 sec.") }, { 45, 45, 15 })
  T.eq({ R.ParseAmount("Heals a friendly target for 93 to 107 and another 98 over 21 sec.") }, { 93, 107 },
    "a direct range wins over the over-time part")
  T.eq({ R.ParseAmount("Causes 15 to 17 Nature damage to your target.") }, { 15, 17 })
  T.eq(R.ParseAmount("Something else."), nil)
  T.eq({ R.ParseAmount("Causes an explosion of holy light, causing 29 to 34 Holy damage to all enemy targets within"
    .. " 10 yards and healing all party members within 10 yards for 52 to 60.") }, { 52, 60 }, "Holy Nova: its heal")
  T.eq(R.ParseAmount("Increases the target's Intellect by 2 for 30 min."), nil, "a duration isn't an amount")
  T.eq(R.ParseAmount("Absorbs 48 damage. Cannot be shielded again for 15 sec."), nil)
  T.eq(R.ParseAmount("Increases your speed by 40% for 10 yards."), nil)
  T.eq({ R.ParseAmount("Heals the target of 120 damage over 22.5 sec.") }, { 120, 120, 22.5 })
  T.ok(R.IsHealText("Heals a friendly target for 5.") and R.IsHealText("Healing all party members."))
  T.ok(not R.IsHealText("Converts 30 health into 20 mana.") and not R.IsHealText(nil), "health isn't healing")
  T.eq(R.ParseAmount(nil), nil)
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
  T.eq(R.Stats(45, 45, 0, 30, 15).over, 15)
  local chain = R.Stats(299, 336, 2500, 260, nil, 3, 0.5)
  T.eq({ chain.avg, chain.total, chain.targets }, { 317.5, 317.5 * 1.75, 3 }, "average: first target; total: all")
  T.ok(math.abs(chain.hps - 317.5 * 1.75 / 2.5) < 1e-9, "hps counts every target")
  T.ok(math.abs(chain.hpm - 317.5 * 1.75 / 260) < 1e-9, "hpm counts every target")
  T.eq(R.Stats(10, 20, 1000, 5).total, 15)
end

function tests.readings_remembered_and_looked_up()
  local R = loadRanks()
  T.eq(R.StatKey(48, 328), "48:328")
  T.eq(R.StatKey(48, nil), nil, "unknown healing")
  T.eq(R.StatKey(nil, 328), nil)
  local store = {}
  T.eq(R.LookupReading(store, "48:328", 547, 48, 328), nil)
  R.RememberReading(store, "48:328", 48, 328, 547, 206, 240, 1)
  R.RememberReading(store, "48:100", 48, 100, 547, 180, 210, 2)
  R.RememberReading(store, "48:328", 48, 328, 939, 838, 913, 3) -- another spell, same set
  T.eq({ R.LookupReading(store, "48:328", 547, 48, 328) }, { 206, 240, "same", "48:328" })
  T.eq({ R.LookupReading(store, "48:300", 547, 48, 300) }, { 206, 240, "other", "48:328" }, "closest healing")
  T.eq({ R.LookupReading(store, "48:120", 547, 48, 120) }, { 180, 210, "other", "48:100" })
  T.eq({ R.LookupReading(store, nil, 547, 48, nil) }, { 206, 240, "other", "48:328" }, "nil key: used last")
  T.eq(R.LookupReading(store, "48:328", 8005, 48, 328), nil)
  R.RememberReading(store, "49:328", 49, 328, 547, 300, 330, 4)
  T.eq({ R.LookupReading(store, "48:300", 547, 48, 300) }, { 206, 240, "other", "48:328" }, "this level first")
  T.eq({ R.LookupReading(store, "50:328", 547, 50, 328) }, { 300, 330, "other", "49:328" }, "else the closest")
  for i = 1, 20 do
    R.RememberReading(store, "k" .. i, 48, i, 547, i, i, 100 + i, 5)
  end
  local n = 0
  for _ in pairs(store) do
    n = n + 1
  end
  T.eq(n, 5, "only the sets used last kept")
  T.ok(store.k20 and store.k16 and not store.k15 and not store["48:328"])
end

function tests.fit_reading()
  local R = loadRanks()
  local function fit(store, id, level, healing)
    local f = R.FitReading(store, id, level, healing)
    if not f then
      return nil
    end
    table.sort(f.keys)
    return { f.min, f.max, f.n, f.low, f.high, table.concat(f.keys, ",") }
  end
  local store = {}
  R.RememberReading(store, "48:100", 48, 100, 547, 200, 230, 1)
  T.eq(fit(store, 547, 48, 150), nil, "one reading: no line")
  R.RememberReading(store, "48:300", 48, 300, 547, 220, 250, 2)
  T.eq(fit(store, 547, 48, 200), { 210, 240, 2, 100, 300, "48:100,48:300" }, "between")
  T.eq(fit(store, 547, 48, 400), { 230, 260, 2, 100, 300, "48:100,48:300" }, "beyond")
  T.eq(fit(store, 547, 48, 501), nil, "too far beyond")
  T.eq(fit(store, 547, 49, 200), nil, "other levels don't count")
  R.RememberReading(store, "49:100", 49, 100, 547, 300, 330, 3)
  T.eq(fit(store, 547, 48, 200), { 210, 240, 2, 100, 300, "48:100,48:300" })
  R.RememberReading(store, "48:200", 48, 200, 547, 211, 241, 4) -- on the line (within 2)
  T.eq(fit(store, 547, 48, 250), { 215, 245, 3, 100, 300, "48:100,48:200,48:300" })
  R.RememberReading(store, "48:200", 48, 200, 547, 260, 290, 5) -- a buff: off the line
  T.eq(fit(store, 547, 48, 250), nil, "off the line: not trusted")
  local down = {}
  R.RememberReading(down, "a", 48, 100, 547, 250, 260, 1)
  R.RememberReading(down, "b", 48, 300, 547, 200, 210, 2)
  T.eq(fit(down, 547, 48, 200), nil, "a negative slope")
  local close = {}
  R.RememberReading(close, "a", 48, 118, 547, 251, 285, 1)
  R.RememberReading(close, "b", 48, 120, 547, 252, 286, 2)
  T.eq(fit(close, 547, 48, 119), nil, "readings too close together")
  local cross = {}
  R.RememberReading(cross, "a", 48, 100, 547, 100, 104, 1)
  R.RememberReading(cross, "b", 48, 200, 547, 120, 114, 2)
  T.eq(fit(cross, 547, 48, 300), nil, "min passes max")
  local bad = { a = { n = 1, level = 48, healing = 100, spells = { [547] = { 250 } } },
    b = { n = 2, level = 48, healing = 300, spells = { [547] = { 270, 300 } } } }
  T.eq(fit(bad, 547, 48, 200), nil, "a reading without a max is skipped")
  T.eq(fit(store, 547, 48, nil), nil)
  T.ok(R.Agrees(102, 100) and R.Agrees(309, 300) and not R.Agrees(310, 300) and not R.Agrees(13, 10) and not R.Agrees(nil, 1))
end

function tests.parse_jumps()
  local R = loadRanks()
  T.eq({ R.ParseJumps("Heals the friendly target for 299 to 336, then jumps to heal additional nearby targets.  If "
    .. "cast on a party member, the heal will only jump to other party members.  Each jump is 50% as effective as the "
    .. "previous target.  Heals 3 total targets.") }, { 3, 0.5 }, "Forever's Chain Heal")
  T.eq({ R.ParseJumps("Heals the friendly target for 320 to 368, then jumps to heal additional nearby targets.  Each "
    .. "jump reduces the effectiveness of the heal by 50%.  Heals 3 total targets.") }, { 3, 0.5 })
  T.eq({ R.ParseJumps("Hurls a lightning bolt at the enemy, dealing 250 to 279 Nature damage and then jumping to "
    .. "additional nearby enemies.  Each jump reduces the damage by 30%.  Affects 3 total targets.") }, { 3, 0.7 })
  T.eq({ R.ParseJumps("Strikes 4 total targets.") }, { 4, 1 }, "no falloff stated: every target in full")
  T.eq(R.ParseJumps("Heals a friendly target for 718 to 817."), nil)
  T.eq(R.ParseJumps("Hits 1 total targets."), nil)
  T.eq(R.ParseJumps(nil), nil)
  T.eq(R.JumpTotal(3, 0.5), 1.75)
  T.ok(math.abs(R.JumpTotal(3, 0.7) - 2.19) < 1e-9)
end

function tests.default_and_saved_slots()
  local R = loadRanks()
  local ranks, known = {}, {}
  for i = 1, 7 do
    ranks[i] = { id = 100 + i, rank = i }
    known[100 + i] = true
  end
  T.eq(R.DefaultSlots(ranks, 3), { 104, 105, 107 }, "ranks 4, 5, 7: the user's own set-up")
  T.eq(R.DefaultSlots(ranks, 1), { 104 }, "a key's default doesn't depend on the count")
  T.eq(R.DefaultSlots(ranks, 2), { 104, 105 })
  T.eq(R.DefaultSlots(ranks, 5), { 104, 105, 107, 107, 107 }, "extra keys: the top rank")
  T.eq(R.DefaultSlots({ { id = 1 }, { id = 2 } }, 9)[1], 1, "never below rank 1")
  T.eq(R.DefaultSlots({}, 3), {})
  T.eq(R.DefaultSlots(nil, 3), {})
  local d3, d4 = R.DefaultSlots(ranks, 3), R.DefaultSlots(ranks, 4)
  T.eq(R.ResolveSlots({ 106, 999, nil }, known, d3, 3), { 106, 105, 107 })
  T.eq(R.ResolveSlots({ 106, 999, nil, 101 }, known, d4, 4), { 106, 105, 107, 101 })
  T.eq(R.ResolveSlots(nil, known, d3, 3), { 104, 105, 107 })
  T.eq(R.ResolveSlots({ 555 }, { [555] = true }, {}, 2), { 555 }, "any known spell, no defaults")
  T.eq({ R.ClampCount(0), R.ClampCount(12), R.ClampCount("4"), R.ClampCount(nil), R.ClampCount(2.7) }, { 1, 9, 4, 3, 2 })
  T.eq({ R.ClampFontSize(3), R.ClampFontSize(40), R.ClampFontSize(nil), R.ClampFontSize(12) }, { 8, 18, 10, 12 })
  T.eq({ R.ClampAlpha(1.4), R.ClampAlpha(-1), R.ClampAlpha(0.33), R.ClampAlpha(0, 0.1), R.ClampAlpha(nil, 0, 0.6) },
    { 1, 0, 0.35, 0.1, 0.6 })
  T.eq({ R.KeyRange(1), R.KeyRange(3) }, { "1", "1-3" })
  local sorted = R.SortRanks({ { id = 3, rank = 3 }, { id = 9 }, { id = 1, rank = 1 }, { id = 8 } })
  T.eq({ sorted[1].id, sorted[2].id, sorted[3].id, sorted[4].id }, { 1, 3, 9, 8 })
end

function tests.group_spells()
  local R = loadRanks()
  local g = R.GroupSpells({
    { id = 6603, name = "Attack" },
    { id = 332, name = "Healing Wave", rank = 2 },
    { id = 8004, name = "Lesser Healing Wave", rank = 1 },
    { id = 331, name = "Healing Wave", rank = 1 },
  })
  T.eq(g.order, { "Healing Wave", "Lesser Healing Wave" }, "unranked spells left out, book order kept")
  T.eq(g.byName["Healing Wave"].ranks, { { id = 331, rank = 1 }, { id = 332, rank = 2 } })
  local loading = R.GroupSpells({ { id = 333, name = "Healing Wave" }, { id = 331, name = "Healing Wave", rank = 1 } })
  T.eq(loading.byName["Healing Wave"].ranks, { { id = 331, rank = 1 }, { id = 333 } },
    "a rank whose text hasn't loaded stays, after the numbered ones")
end

function tests.layout_fits()
  local R = loadRanks()
  for n = 1, 9 do
    for size = 8, 18 do
      local g = R.Layout(n, size)
      local last = 2 + n * g.badgeW
      for _, c in ipairs(g.columns) do
        T.ok(c.x >= last, c.key .. " overlaps (" .. n .. " keys, size " .. size .. ")")
        last = c.x + c.w
      end
      T.ok(last <= g.width, "columns end inside the row")
      T.ok(g.rowH >= size + 4, "row tall enough for the font")
    end
  end
  T.ok(R.Layout(3, 10).columns[4].w >= 44, "room for 12.34/m at size 10")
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
  T.eq(R.VisibilityRule("always", false, false), "hide", "nothing to show")
  T.eq(R.VisibilityRule("bogus", true, true), "[group] show; hide")
end

-- --------------------------------------------------------------------------- stubs

-- Healing Wave ranks as a level 44 shaman's capture of 2026-12-01 has them: id, rank, min, max, cast ms, mana.
local HW = {
  { 331, 1, 40, 51, 1304, 24 }, { 332, 2, 73, 88, 1739, 43 }, { 547, 3, 140, 165, 2174, 76 },
  { 913, 4, 283, 326, 2609, 147 }, { 939, 5, 385, 440, 2609, 190 }, { 959, 6, 531, 604, 2609, 252 },
  { 8005, 7, 718, 817, 2609, 323 },
}
local RANK8 = { 10395, 8, 900, 1000, 2609, 400 }

local function heal(id, name, rank, lo, hi, cast, cost)
  return { id = id, name = name, rank = rank, desc = string.format("Heals a friendly target for %d to %d.", lo, hi),
    cast = cast, cost = cost }
end

-- A shaman's other spells: Lesser Healing Wave 1-4, Chain Heal 1, a passive and damage spells.
local SHAMAN_OTHERS = {
  heal(8004, "Lesser Healing Wave", 1, 172, 195, 1304, 100), heal(8008, "Lesser Healing Wave", 2, 253, 282, 1304, 138),
  heal(8010, "Lesser Healing Wave", 3, 330, 369, 1304, 176), heal(10466, "Lesser Healing Wave", 4, 434, 485, 1304, 223),
  { id = 1064, name = "Chain Heal", rank = 1, cast = 2500, cost = 260,
    desc = "Heals the friendly target for 299 to 336, then jumps to heal additional nearby targets.  If cast on a "
      .. "party member, the heal will only jump to other party members.  Each jump is 50% as effective as the "
      .. "previous target.  Heals 3 total targets." },
  { id = 16176, name = "Ancestral Healing", rank = 1, passive = true, desc = "Increases your target's armor." },
  { id = 403, name = "Lightning Bolt", rank = 1, desc = "Causes 15 to 17 Nature damage.", cast = 1500, cost = 15 },
  { id = 529, name = "Lightning Bolt", rank = 2, desc = "Causes 28 to 33 Nature damage.", cast = 2000, cost = 30 },
  { id = 8042, name = "Earth Shock", rank = 1, desc = "Instantly shocks the target for 19 to 22 Nature damage.",
    cast = 0, cost = 30 },
  { id = 8056, name = "Frost Shock", rank = 1, desc = "Instantly shocks the target for 95 to 101 Frost damage.",
    cast = 0, cost = 115 },
}
local PRIEST_BOOK = {
  heal(2061, "Flash Heal", 1, 193, 237, 1500, 125), heal(9472, "Flash Heal", 2, 258, 314, 1500, 155),
  { id = 139, name = "Renew", rank = 1, desc = "Heals the target of 45 damage over 15 sec.", cast = 0, cost = 30 },
}
local MAGE_BOOK = {
  { id = 116, name = "Frostbolt", rank = 1, desc = "Launches a bolt of frost that causes 18 to 20 Frost damage.",
    cast = 1500, cost = 25 },
}
local NAMES = { [331] = "Healing Wave", [2061] = "Flash Heal", [2060] = "Greater Heal", [2054] = "Heal" }

local function newEnv(opts)
  opts = opts or {}
  local env = { combat = false, secure = false, bindings = {}, timers = {}, messages = {}, drivers = {}, macros = {},
    class = opts.class or "SHAMAN", spells = {}, secret = {} }
  for _, s in ipairs(HW) do
    env.spells[#env.spells + 1] = s
  end

  -- The spellbook's entries: the class's book (a shaman's Healing Waves come from env.spells).
  function env.entries()
    if env.class == "PRIEST" then
      return PRIEST_BOOK
    elseif env.class == "MAGE" then
      return MAGE_BOOK
    end
    local out = {}
    for i, e in ipairs(SHAMAN_OTHERS) do
      out[#out + 1] = e
      if i == 1 then -- Healing Waves after the first Lesser Healing Wave: book order isn't rank order
        for _, s in ipairs(env.spells) do
          out[#out + 1] = heal(s[1], "Healing Wave", s[2], s[3], s[4], s[5], s[6])
        end
      end
    end
    return out
  end
  local function find(id)
    for _, e in ipairs(env.entries()) do
      if e.id == id then
        return e
      end
    end
  end

  local function guard(frame, what)
    if frame.protected and env.combat and not env.secure then
      error("insecure " .. what .. " on protected " .. tostring(frame.name) .. " in combat", 3)
    end
  end

  local Region = {}
  Region.__index = Region
  for _, m in ipairs({ "SetAllPoints", "SetJustifyH" }) do
    Region[m] = function() end
  end
  function Region:SetPoint(_, _, _, x, y) self.x, self.y = x, y end
  function Region:ClearAllPoints() self.x, self.y = nil, nil end
  function Region:SetWidth(w) self.w = w end
  function Region:SetTextColor(r, g, b) self.color = { r, g, b } end
  function Region:SetSize(w, h) self.w, self.h = w, h end
  function Region:Show() self.shown = true end
  function Region:Hide() self.shown = false end
  -- A font file the client can't use (env.badFonts[path]) fails like the real SetFont: false, font unchanged.
  function Region:SetFont(path, size, flags)
    if env.badFonts and env.badFonts[path] then
      return false
    end
    self.font = { path, size, flags }
    return true
  end
  function Region:GetStringHeight() return 150 end
  function Region:SetColorTexture(r, g, b, a) self.color = { r, g, b, a } end
  function Region:SetFontObject(obj)
    self.fontObject = obj
    self.font = obj.font
  end
  function Region:GetFontObject() return self.fontObject end
  -- Like the game: text on a font string with no font (no template, SetFont or font object) is an error.
  function Region:SetText(t)
    if not (self.template or self.font or self.fontObject) then
      error("FontString:SetText(): Font not set", 2)
    end
    self.text = t
    self.textSets = (self.textSets or 0) + 1
  end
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
  function Frame:GetHeight() return self.h end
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
  function Frame:SetScrollChild(c) self.child = c end
  function Frame:SetWidth(w) self.w = w end
  function Frame:SetupMenu(fn) self.menuGen = fn end
  function Frame:GenerateMenu() self.generated = (self.generated or 0) + 1 end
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
  function Frame:CreateFontString(_, _, template) return setmetatable({ template = template }, Region) end

  env.frames = {}
  _G.HealRanksFrame, _G.HealRanksOptions = nil, nil
  for i = 1, 30 do
    _G["HealRanks" .. i] = nil
    _G["HealRanksRank" .. i] = nil
  end
  _G.CreateFont = function(name) return setmetatable({ name = name }, Region) end
  _G.UIParent = setmetatable({ name = "UIParent", attrs = {}, points = {} }, Frame)
  _G.CreateFrame = function(kind, name, parent, template)
    local f = setmetatable({ kind = kind, name = name, parent = parent, template = template, attrs = {}, refs = {},
      points = {}, scripts = {}, hooks = {}, events = {}, shown = true }, Frame)
    f.protected = template ~= nil and template:find("Secure", 1, true) ~= nil
    if kind == "DropdownButton" then
      f.Text = setmetatable({}, Region)
    end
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
  -- Hover a rank and press a key, then move away.
  function env.pick(row, key)
    env.enter(row)
    env.press(key)
    env.leave(row)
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
  _G.UnitClass = function() return "Class", env.class end
  _G.UnitLevel = function() return env.level or 46 end
  _G.time = function() return env.now or 0 end
  _G.GetTime = function() return env.now or 0 end
  _G.GetSpellBonusHealing = function() return env.healing or 118 end
  _G.IsInInstance = function() return env.instance ~= nil, env.instance or "none" end
  _G.date = function(fmt) return os.date(fmt, env.now or 0) end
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
  -- opts.menu: the client's Blizzard menu (MenuUtil, DropdownButton).
  _G.MenuUtil = opts.menu and {} or nil
  -- Opens a dropdown's menu: its entries ({ text, selected(), pick(), font = what it draws in }).
  function env.openMenu(menu)
    local entries = {}
    local root = { SetScrollMode = function() end }
    function root:CreateRadio(text, isSelected, setSelected)
      local e = { text = text, inits = {}, resets = {} }
      function e:AddInitializer(fn) self.inits[#self.inits + 1] = fn end
      function e:AddResetter(fn) self.resets[#self.resets + 1] = fn end
      e.selected, e.pick = isSelected, setSelected
      entries[#entries + 1] = e
      return e
    end
    menu.menuGen(menu, root)
    -- Each entry on a pooled button whose text starts in the menu's own font object, which the
    -- entry's resetter must put back.
    local own = { name = "MenuFont", font = { "Fonts\\FRIZQT__.TTF", 12, "" } }
    for _, e in ipairs(entries) do
      local fs = setmetatable({}, Region)
      fs:SetFontObject(own)
      local button = { fontString = fs }
      for _, fn in ipairs(e.inits) do
        fn(button)
      end
      e.font = fs.font
      for _, fn in ipairs(e.resets) do
        fn(button)
      end
      e.restored = fs.fontObject == own
    end
    return entries
  end
  _G.LibStub = opts.lsm and function(name)
    if name == "LibSharedMedia-3.0" then
      return {
        List = function() return { "Friz Quadrata TT", "Expressway", opts.lsmBroken and "Broken" or nil } end,
        Fetch = function(_, _, font)
          return ({ Expressway = "Fonts\\Expressway.ttf", ["Friz Quadrata TT"] = "Fonts/FRIZQT__.TTF",
            Broken = "Interface\\AddOns\\Gone\\gone.ttf" })[font]
        end,
      }
    end
  end or nil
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

  -- Book: a General line (Attack), then the class's line.
  _G.C_SpellBook = {
    GetNumSpellBookSkillLines = function() return 2 end,
    GetSpellBookSkillLineInfo = function(line)
      if line == 1 then
        return { name = "General", itemIndexOffset = 0, numSpellBookItems = 1 }
      end
      return { name = "Class", itemIndexOffset = 1, numSpellBookItems = #env.entries() }
    end,
    GetSpellBookItemInfo = function(slot)
      if slot == 1 then
        return { spellID = 6603, name = "Attack", itemType = 1 }
      end
      local e = env.entries()[slot - 1]
      return { spellID = e.id, name = e.name, subName = "Rank " .. e.rank, itemType = 1, isPassive = e.passive }
    end,
  }
  _G.C_Spell = {
    GetSpellName = function(id)
      if env.unknownNames and env.unknownNames[id] then
        return nil
      end
      return NAMES[id] or (find(id) and find(id).name)
    end,
    GetSpellSubtext = function() return nil end,
    GetSpellDescription = function(id)
      local e = find(id)
      if not e or env.unloaded or (env.unloadedIds and env.unloadedIds[id]) then
        return ""
      end
      if env.secretDesc then
        env.secret[e.desc] = true
      end
      return e.desc
    end,
    GetSpellInfo = function(id) local e = find(id) return e and { castTime = e.cast } end,
    GetSpellPowerCost = function(id) local e = find(id) return e and { { type = 0, name = "MANA", cost = e.cost } } end,
    RequestLoadSpellData = function(id) env.requested = id end,
  }

  function env.load(saved)
    _G.HealRanksDB = saved
    local ns = {}
    assert(loadfile(dir .. "Ranks.lua"))("HealRanks", ns)
    if not env.noDebug then
      assert(loadfile(dir .. "Debug.lua"))("HealRanks", ns)
    end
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

local function shownNames(env)
  local out = {}
  for i, g in ipairs(env.ns.internal.shown()) do
    out[i] = g.name
  end
  return out
end

local function spellCheck(env, name)
  for _, c in ipairs(env.ns.Options.controls.spellChecks) do
    if c.spell == name and c.shown ~= false then
      return c
    end
  end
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
  T.eq(shownNames(env), { "Healing Wave" }, "a shaman starts with Healing Wave")
  T.eq(casting(3), { 913, 939, 8005 }, "default picks")
  local rows = env.ns.internal.rows
  T.eq(#rows, 7)
  T.eq(rows[1].attrs["hr-spell"], 331, "lowest rank at the bottom")
  T.eq(rows[7].attrs["hr-spell"], 8005)
  T.eq(rows[7].rankText.text, "R7")
  T.eq(rows[7].avgText.text, "768") -- 767.5 rounds up
  T.eq(rows[7].hpmText.text, "2.38/m")
  T.eq(rows[1].hpsText.text, "30/s", "rank 1's 1.3 s cast counts as a GCD")
  T.eq(rows[1].rankText.font, { "Fonts\\FRIZQT__.TTF", 10, "" })
  T.eq(env.ns.internal.titles[1].text, "Healing Wave")
  T.eq(rows[3].attrs["hr-count"], 3)
  T.eq(rows[3].attrs["hr-key2"], "2")
  T.eq(rows[3].attrs["hr-slot-HealRanksSlot3"], 3)
  T.eq(rows[3].attrs["hr-slot-RightButton"], nil, "mouse clicks don't pick")
  T.ok(rows[3].refs["hr-cast1"] == HealRanks1, "frame ref to the cast button")
  T.eq(env.drivers["HealRanksFrame:visibility"], "show", "unlocked until first placed")
  T.eq(rows[7].badges[3].bg.color[4], 0.9, "rank 7 lit on key 3")
  T.eq(rows[7].badges[3].label.text, "3")
  T.eq(rows[6].badges[3].bg.color[4], 0.12)
  T.eq(rows[6].bg.color[4], 0.6, "background opacity")
  T.eq(HealRanksFrame.alpha, 1)
  T.eq(HealRanksDB.chars["Test Shaman"].slots, {}, "defaults aren't saved as picks")
  T.eq(HealRanksDB.chars["Test Shaman"].spells, { "Healing Wave" })
  T.eq({ HealRanksDB.count, HealRanksDB.show, HealRanksDB.fontSize, HealRanksDB.font }, { 3, "group", 10, "Friz Quadrata" })
end

function tests.columns_fit_the_row()
  for _, n in ipairs({ 1, 3, 9 }) do
    local env = newEnv()
    env.load({ count = n, fontSize = 14 })
    local row = env.ns.internal.rows[7]
    local last = 2 + n * (row.badges[1].bg.w + 2)
    for _, key in ipairs({ "rankText", "avgText", "hpsText", "hpmText" }) do
      local fs = row[key]
      T.ok(fs.x >= last, key .. " starts after the previous column ends (" .. n .. " keys)")
      last = fs.x + fs.w
    end
    T.ok(last <= row.w, "last column ends inside the row (" .. last .. " > " .. row.w .. ")")
  end
end

function tests.pick_in_combat_with_a_key()
  local env = newEnv()
  env.load(nil)
  env.combat = true
  local row6 = rowFor(env, 959)
  T.eq(env.press("2"), false, "no picker binding before hovering")
  env.enter(row6)
  T.eq(env.bindings["1"].target, row6.name)
  T.eq(env.bindings["3"].button, "HealRanksSlot3")
  T.eq(env.bindings["4"], nil, "only as many keys as set")
  T.ok(GameTooltip.shown, "tooltip")
  T.eq(GameTooltip.lines[1], "Healing Wave (Rank 6)")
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

function tests.several_spells_side_by_side()
  local env = newEnv()
  env.load({ locked = true, chars = { ["Test Shaman"] = { spells = { "Healing Wave", "Lesser Healing Wave" } } } })
  T.eq(shownNames(env), { "Healing Wave", "Lesser Healing Wave" })
  T.eq(#env.ns.internal.rows, 11)
  local hw1, lhw1 = rowFor(env, 331), rowFor(env, 8004)
  T.eq(hw1.points[1][4], 0)
  T.eq(lhw1.points[1][4], hw1.w + 4, "second column to the right")
  T.eq(lhw1.points[1][5], 0, "each column's lowest rank at the bottom")
  T.eq(env.ns.internal.titles[2].text, "Lesser Healing Wave")
  T.eq(casting(3), { 913, 939, 8005 }, "defaults from the first column")
  env.combat = true
  env.pick(rowFor(env, 8008), "1")
  T.eq(HealRanks1.attrs.spell, 8008, "a key can hold any shown spell's rank")
  T.eq(rowFor(env, 8008).badges[1].bg.color[4], 0.9)
  T.eq(rowFor(env, 8008).avgText.text, "268") -- (253 + 282) / 2 rounded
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
    chars = { ["Test Shaman"] = { slots = { 331, 12345, 8008 } } } })
  T.eq(casting(3), { 331, 939, 8008 }, "unknown id falls back; a known spell's rank is kept even if not shown")
  T.eq(HealRanksDB.chars["Test Shaman"].slots, { 331, 12345, 8008 }, "the saved pick is kept")
  T.eq(env.drivers["HealRanksFrame:visibility"], "[group:raid] hide; [group] show; hide")
  T.eq(HealRanksDB.keys, nil, "0.1's custom keys dropped")
  T.eq(HealRanksDB.chars["Test Shaman"].spells, { "Healing Wave" }, "0.2's characters get the default spells")
end

function tests.new_rank_in_combat_waits()
  local env = newEnv()
  env.load({ locked = true, chars = { ["Test Shaman"] = { slots = { [3] = 8005 } } } })
  env.combat = true
  env.spells[#env.spells + 1] = RANK8
  env.fire("SPELLS_CHANGED") -- must not touch protected frames now
  T.eq(#env.ns.internal.shown()[1].ranks, 7)
  env.combat = false
  env.fire("PLAYER_REGEN_ENABLED")
  T.eq(#env.ns.internal.shown()[1].ranks, 8, "a newly learned rank gets a row")
  T.eq(rowFor(env, 10395).avgText.text, "950")
  T.eq(HealRanks3.attrs.spell, 8005, "a saved pick stays on its rank")
  T.eq(HealRanks2.attrs.spell, 959, "an unpicked key follows the new top rank (two below it)")
end

function tests.spellbook_still_loading_at_login()
  -- In game (2026-12-01) the login read had Lesser Healing Wave but not Healing Wave, and no
  -- SPELLS_CHANGED came once the book was complete.
  local env = newEnv()
  local full = env.spells
  env.spells = {}
  env.load({ locked = true })
  T.eq(shownNames(env), {})
  env.spells = full
  env.runTimers() -- no event: the re-read after a few seconds finds it
  T.eq(shownNames(env), { "Healing Wave" })
  T.eq(casting(3), { 913, 939, 8005 })
  T.eq(env.drivers["HealRanksFrame:visibility"], "[group] show; hide")
end

function tests.spellbook_with_some_ranks_missing()
  local env = newEnv()
  local full = env.spells
  env.spells = { full[1], full[2], full[3] } -- Healing Wave 1-3 only: the spell is there, ranks missing
  env.load({ locked = true })
  T.eq(#env.ns.internal.shown()[1].ranks, 3)
  env.spells = full
  env.runTimers() -- read again until two reads agree
  T.eq(#env.ns.internal.shown()[1].ranks, 7)
  T.eq(casting(3), { 913, 939, 8005 })
end

function tests.zone_in_starts_new_rereads()
  local env = newEnv({ class = "PRIEST" }) -- Greater Heal and Heal never learned: every burst runs out
  env.load({ locked = true })
  for _ = 1, 30 do
    env.runTimers()
  end
  T.eq(#env.timers, 0)
  env.fire("PLAYER_ENTERING_WORLD")
  T.ok(#env.timers > 0, "a zone-in reads the book again until it settles")
end

function tests.late_default_names_topped_up_until_edited()
  local env = newEnv({ class = "PRIEST" })
  env.unknownNames = { [2060] = true } -- Greater Heal's name not known at the first login
  env.load({ locked = true })
  T.eq(HealRanksDB.chars["Test Shaman"].spells, { "Flash Heal", "Heal" })
  env.unknownNames = nil
  env.fire("SPELLS_CHANGED")
  T.eq(HealRanksDB.chars["Test Shaman"].spells, { "Flash Heal", "Greater Heal", "Heal" }, "added once known")
  SlashCmdList.HEALRANKS("")
  spellCheck(env, "Renew"):UserClick()
  T.eq(HealRanksDB.chars["Test Shaman"].spellsDefault, nil, "an edited list is the player's")
  env.unknownNames = { [2054] = true }
  env.fire("SPELLS_CHANGED")
  T.eq(HealRanksDB.chars["Test Shaman"].spells, { "Flash Heal", "Greater Heal", "Heal", "Renew" })
end

function tests.rereads_stop_for_unlearned_spells()
  local env = newEnv({ class = "PRIEST" }) -- Greater Heal and Heal not learned
  env.load({ locked = true })
  for _ = 1, 30 do
    env.runTimers()
  end
  T.eq(#env.timers, 0, "a bounded number of re-reads")
  T.eq(shownNames(env), { "Flash Heal" })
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

-- Inside an instance the spell text overstates low ranks: the amounts read outside are used.
local function settle(env)
  for _ = 1, 3 do
    env.now = (env.now or 0) + 10
    env.runTimers()
  end
end

local function setRank3(env, factor)
  local s = env.base3 or env.spells[3]
  env.base3 = s
  env.spells[3] = { s[1], s[2], s[3] * factor, s[4] * factor, s[5], s[6] }
end

function tests.instance_uses_amounts_read_outside()
  local env = newEnv()
  env.load({ locked = true })
  settle(env)
  local id = env.spells[3][1]
  local outside = rowFor(env, id).avgText.text
  setRank3(env, 2) -- the in-instance text
  env.instance = "party"
  env.fire("PLAYER_ENTERING_WORLD")
  settle(env)
  local row = rowFor(env, id)
  T.eq(row.avgText.text, outside, "the outside amount")
  T.eq(row.avgText.color, { 1, 1, 1 })
  env.enter(row)
  local text = table.concat(GameTooltip.lines, "\n")
  T.ok(text:find("read outside with your current stats", 1, true) and text:find("text, read outside", 1, true), text)
  env.leave(row)

  env.healing = 300 -- a healing set put on inside
  env.fire("PLAYER_EQUIPMENT_CHANGED")
  settle(env)
  T.eq(row.avgText.text, outside, "the set used last")
  T.eq(row.avgText.color, { 1, 0.82, 0 }, "yellow: other stats")

  env.instance = nil -- out in the new gear: the text is still the instance's for a moment
  env.fire("PLAYER_ENTERING_WORLD")
  env.runTimers()
  setRank3(env, 1.5) -- the real outside text with this gear
  settle(env)
  local newer = row.avgText.text
  T.ok(newer ~= outside, "the live text outside")
  env.instance = "party"
  setRank3(env, 2)
  env.fire("PLAYER_ENTERING_WORLD")
  settle(env)
  T.eq(row.avgText.text, newer, "the outside reading, not the instance text seen while leaving")
  T.eq(row.avgText.color, { 1, 1, 1 }, "read with these stats")
end

function tests.readings_wait_for_stats_to_hold()
  local env = newEnv()
  env.load({ locked = true })
  env.runTimers()
  T.eq(next(HealRanksDB.chars["Test Shaman"].readings), nil, "nothing remembered straight away")
  settle(env)
  T.ok(next(HealRanksDB.chars["Test Shaman"].readings), "remembered once the stats held")
  local sets = 0
  for _ = 1, 5 do -- a gear swap passing through brief states
    env.healing = (env.healing or 118) + 7
    env.fire("PLAYER_EQUIPMENT_CHANGED")
    env.runTimers()
  end
  for _ in pairs(HealRanksDB.chars["Test Shaman"].readings) do
    sets = sets + 1
  end
  T.eq(sets, 1, "brief states aren't remembered")
end

function tests.instance_without_readings_marked()
  local env = newEnv()
  env.instance = "raid"
  env.load({ locked = true })
  settle(env)
  local id = env.spells[3][1]
  local row = rowFor(env, id)
  T.ok(row.avgText.text ~= "?", "the live text")
  T.eq(row.avgText.color, { 1, 0.5, 0.2 }, "orange: may be too high")
  env.enter(row)
  T.ok(table.concat(GameTooltip.lines, "\n"):find("may be too high", 1, true))
  env.leave(row)
  T.eq(next(HealRanksDB.chars["Test Shaman"].readings), nil, "nothing remembered from inside")
  env.instance = "pvp"
  env.fire("PLAYER_ENTERING_WORLD")
  settle(env)
  T.eq(row.avgText.color, { 1, 1, 1 }, "battlegrounds use the live text")
  T.eq(next(HealRanksDB.chars["Test Shaman"].readings), nil, "... and remember nothing")
end

function tests.instance_waits_for_unloaded_text()
  local env = newEnv()
  env.load({ locked = true })
  SlashCmdList.HEALRANKS("")
  spellCheck(env, "Chain Heal"):UserClick()
  settle(env) -- read and remembered outside
  env.instance = "party"
  env.unloadedIds = { [1064] = true } -- in, and its text not loaded yet
  env.fire("PLAYER_ENTERING_WORLD")
  env.runTimers()
  T.eq(rowFor(env, 1064).avgText.text, "?", "no numbers from a reading without the text")
  T.ok(#env.timers > 0, "read again")
  env.unloadedIds = nil
  settle(env)
  T.eq(rowFor(env, 1064).hpsText.text, "222/s", "with the text: all 3 targets")
end

function tests.leaving_keeps_numbers_until_settled()
  local env = newEnv()
  env.load({ locked = true })
  settle(env)
  local id = env.spells[3][1]
  local outside = rowFor(env, id).avgText.text
  setRank3(env, 2)
  env.instance = "party"
  env.fire("PLAYER_ENTERING_WORLD")
  settle(env)
  env.instance = nil -- out, the text still the instance's
  env.fire("PLAYER_ENTERING_WORLD")
  env.runTimers()
  T.eq(rowFor(env, id).avgText.text, outside, "not the instance's text while zoning")
  setRank3(env, 1)
  settle(env)
  T.eq(rowFor(env, id).avgText.text, outside)
  T.eq(rowFor(env, id).avgText.color, { 1, 1, 1 })
end

function tests.login_does_not_hold_first_numbers()
  local env = newEnv()
  env.load({ locked = true })
  env.fire("PLAYER_ENTERING_WORLD")
  env.runTimers()
  local id = env.spells[3][1]
  local first = rowFor(env, id).avgText.text
  setRank3(env, 2) -- talents arrive a moment after login
  env.fire("SPELLS_CHANGED")
  env.runTimers()
  T.ok(rowFor(env, id).avgText.text ~= first, "the new numbers are shown at once")
end

function tests.gear_swap_back_to_a_known_set_waits()
  local env = newEnv()
  env.load({ locked = true })
  settle(env)
  local id = env.spells[3][1]
  local before = HealRanksDB.chars["Test Shaman"].readings["46:118"].spells[id][1]
  setRank3(env, 3) -- the text already shows new gear while bonus healing still reads the old value
  env.fire("PLAYER_EQUIPMENT_CHANGED")
  env.runTimers()
  T.eq(HealRanksDB.chars["Test Shaman"].readings["46:118"].spells[id][1], before, "not recorded mid-swap")
end

local function R_fmt(n)
  return string.format("%.0f", n)
end

function tests.instance_works_out_unseen_gear()
  local env = newEnv()
  env.load({ locked = true })
  local id = env.spells[3][1]
  local base = env.spells[3]
  local function at(healing, extra) -- rank 3's text: +0.1 a point of healing, plus `extra` inside
    env.healing = healing
    local add = math.floor(healing / 10) + (extra or 0)
    env.spells[3] = { base[1], base[2], base[3] + add, base[4] + add, base[5], base[6] }
    env.fire("PLAYER_EQUIPMENT_CHANGED")
    settle(env)
  end
  at(100)
  at(300) -- two outside readings
  env.instance = "party"
  env.fire("PLAYER_ENTERING_WORLD")
  at(200, 250) -- a set never worn outside, inside where the text is inflated
  local row = rowFor(env, id)
  T.eq(row.avgText.text, R_fmt((base[3] + base[4]) / 2 + 20), "worked out: halfway")
  T.eq(row.avgText.color, { 0.7, 0.9, 1 })
  env.enter(row)
  local tip = table.concat(GameTooltip.lines, "\n")
  T.ok(tip:find("From 2 readings at bonus healing 100 to 300", 1, true))
  T.ok(tip:find("Worked out from the spell's text", 1, true))
  env.leave(row)
  -- the live text within a point of the line (a rank the instance doesn't change): it is used, exact
  at(200, 1)
  T.eq(row.avgText.text, R_fmt((base[3] + base[4]) / 2 + 21), "the live text")
  T.eq(row.avgText.color, { 0.7, 0.9, 1 })
  -- the sets used by the fit are kept as used
  local readings = HealRanksDB.chars["Test Shaman"].readings
  T.ok(readings["46:100"].n > 2 and readings["46:300"].n > 2)
end

function tests.later_swaps_still_remembered()
  local env = newEnv()
  env.load({ locked = true })
  for _ = 1, 8 do -- a run of brief states uses up the follow-up reads
    env.healing = (env.healing or 118) + 1
    env.fire("UNIT_AURA", "player")
    env.runTimers()
  end
  env.healing = 400 -- then a healing set, with one event
  env.fire("PLAYER_EQUIPMENT_CHANGED")
  settle(env)
  T.ok(HealRanksDB.chars["Test Shaman"].readings["46:400"], "remembered by the follow-up read")
end

-- Debug build: first reads and changes go to HealRanksDB.debugLog with why; changes also to chat.
function tests.debug_log_first_reads_and_changes()
  local env = newEnv()
  env.load({ locked = true })
  local log = HealRanksDB.debugLog
  T.ok(log[1].login and log[1].session == 1, "a login marker")
  local firsts = 0
  for _, e in ipairs(log) do
    if e.first then
      firsts = firsts + 1
      T.eq(e.why, "login")
    end
  end
  T.eq(firsts, 7, "each shown rank's first read")
  T.eq(log[2].row, "R1 " .. log[2].row:match("^R1 (.*)$"), "the drawn row")
  T.ok(log[2].costs:find("cost=", 1, true), log[2].costs)
  local said = #env.messages
  for _, m in ipairs(env.messages) do
    T.ok(not m:find("HealRanks debug", 1, true), "first reads aren't said in chat: " .. m)
  end

  local n = #log
  env.fire("UNIT_AURA", "player")
  env.fire("UNIT_AURA", "player")
  env.runTimers()
  T.eq(#log, n, "nothing changed, nothing logged")

  local s = env.spells[3]
  env.spells[3] = { s[1], s[2], s[3], s[4], s[5], 40 } -- rank 3 suddenly costs 40
  env.fire("UNIT_AURA", "player")
  env.fire("PLAYER_EQUIPMENT_CHANGED")
  env.fire("UNIT_AURA", "player")
  env.runTimers()
  T.eq(#log, n + 1)
  local e = log[#log]
  T.eq(e.why, "UNIT_AURA x2, PLAYER_EQUIPMENT_CHANGED")
  T.eq({ e.spell, e.rank, e.id, e.first }, { "Healing Wave", 3, s[1], nil })
  T.eq(e.changes[1], "cost " .. s[6] .. " -> 40")
  T.ok(e.changes[3]:find("^per mana "), e.changes[3])
  T.ok(e.row:find("/m", 1, true), e.row)
  T.eq(#env.messages, said + 1, "one chat line")
  local m = env.messages[#env.messages]
  T.ok(m:find("Healing Wave R3: cost " .. s[6] .. " -> 40", 1, true) and m:find("(after UNIT_AURA x2", 1, true), m)

  env.combat = true
  env.spells[3] = s
  env.fire("UNIT_AURA", "player")
  env.runTimers()
  T.eq(#log, n + 1, "no reads in combat")
  env.combat = false
  env.fire("PLAYER_REGEN_ENABLED")
  T.eq(log[#log].why, "UNIT_AURA, end of combat")

  SlashCmdList.HEALRANKS("debug")
  T.ok(env.messages[#env.messages]:find("entries in the log", 1, true), env.messages[#env.messages])
  T.ok(env.messages[#env.messages - 1]:find("drawn: R7", 1, true), env.messages[#env.messages - 1])
end

function tests.debug_rank_without_numbers_logged_once()
  local env = newEnv()
  env.unloadedIds = { [8005] = true }
  env.load({ locked = true })
  local function entries()
    local out = {}
    for _, e in ipairs(HealRanksDB.debugLog) do
      if e.id == 8005 then
        out[#out + 1] = e
      end
    end
    return out
  end
  for _ = 1, 8 do
    env.fire("UNIT_AURA", "player")
    env.runTimers()
  end
  T.eq(#entries(), 1, "logged once while it has no numbers")
  T.eq(entries()[1].now, "no numbers")
  env.unloadedIds = nil
  env.fire("UNIT_AURA", "player")
  env.runTimers()
  T.eq(#entries(), 2)
  T.ok(entries()[2].first and entries()[2].now:find("/m", 1, true), entries()[2].now)
end

function tests.debug_sessions_counted()
  local env = newEnv()
  env.load({ locked = true })
  local saved = HealRanksDB
  local env2 = newEnv()
  env2.load(saved)
  local logins = {}
  for _, e in ipairs(HealRanksDB.debugLog) do
    if e.login then
      logins[#logins + 1] = e.session
    end
  end
  T.eq(logins, { 1, 2 })
end

function tests.priest_defaults_and_over_time_heals()
  local env = newEnv({ class = "PRIEST" })
  env.load({ locked = true })
  T.eq(shownNames(env), { "Flash Heal" }, "the priest defaults it knows (no Greater Heal or Heal yet)")
  T.eq(HealRanksDB.chars["Test Shaman"].spells, { "Flash Heal", "Greater Heal", "Heal" },
    "kept for when they're learned")
  T.eq(casting(3), { 2061, 2061, 9472 })
  SlashCmdList.HEALRANKS("")
  local c = spellCheck(env, "Renew")
  T.ok(c, "Renew listed as a heal")
  c:UserClick()
  T.eq(shownNames(env), { "Flash Heal", "Renew" })
  T.eq(rowFor(env, 139).avgText.text, "45")
  T.eq(rowFor(env, 139).hpsText.text, "30/s", "a HoT's total over a GCD")
  env.enter(rowFor(env, 139))
  T.ok(GameTooltip.lines[2]:find("over 15 sec", 1, true), GameTooltip.lines[2])
end

function tests.chain_heal_counts_every_target()
  local env = newEnv()
  env.load({ locked = true })
  SlashCmdList.HEALRANKS("")
  spellCheck(env, "Chain Heal"):UserClick()
  local row = rowFor(env, 1064)
  T.eq(row.avgText.text, "318", "the first target's average")
  T.eq(row.hpsText.text, "222/s", "317.5 x 1.75 over a 2.5 s cast")
  T.eq(row.hpmText.text, "2.14/m", "317.5 x 1.75 per 260 mana")
  env.enter(row)
  local text = table.concat(GameTooltip.lines, "\n")
  T.ok(text:find("556 on all 3 targets (each jump 50% of the one before)", 1, true), text)
  T.ok(text:find("all 3 targets hit", 1, true), text)
end

function tests.class_without_defaults()
  local env = newEnv({ class = "MAGE" })
  env.load({ locked = true })
  T.eq(shownNames(env), {})
  T.eq(env.drivers["HealRanksFrame:visibility"], "hide", "nothing shown")
  T.eq(casting(3), {}, "keys cast nothing")
  SlashCmdList.HEALRANKS("")
  local c = env.ns.Options.controls
  T.eq(spellCheck(env, "Frostbolt"), nil, "only heals listed at first")
  T.ok(c.noSpells.shown)
  T.ok(c.noSpells.text:find("None of your ranked spells heal", 1, true), c.noSpells.text)
  c.listAll:UserClick()
  T.ok(spellCheck(env, "Frostbolt"), "every ranked spell listed")
  spellCheck(env, "Frostbolt"):UserClick()
  T.eq(shownNames(env), { "Frostbolt" })
  T.eq(casting(3), { 116, 116, 116 })
  T.eq(env.drivers["HealRanksFrame:visibility"], "[group] show; hide")
end

function tests.spell_list_in_options()
  local env = newEnv()
  env.load(nil)
  SlashCmdList.HEALRANKS("")
  local c = env.ns.Options.controls
  T.ok(spellCheck(env, "Healing Wave").checked)
  T.ok(spellCheck(env, "Lesser Healing Wave") and not spellCheck(env, "Lesser Healing Wave").checked)
  T.ok(spellCheck(env, "Chain Heal"))
  T.eq(spellCheck(env, "Lightning Bolt"), nil, "damage spells hidden by default")
  T.eq(spellCheck(env, "Ancestral Healing"), nil, "passives never listed")
  T.ok(spellCheck(env, "Lesser Healing Wave").label.text:find("(4)", 1, true), "rank count shown")
  spellCheck(env, "Chain Heal"):UserClick()
  T.eq(shownNames(env), { "Healing Wave", "Chain Heal" })
  spellCheck(env, "Healing Wave"):UserClick()
  T.eq(shownNames(env), { "Chain Heal" })
  T.eq(casting(3), { 1064, 1064, 1064 }, "unpicked keys take defaults from the first shown spell")
  local before = env.ns.Options.content.h
  c.listAll:UserClick()
  T.ok(spellCheck(env, "Lightning Bolt"))
  T.eq(HealRanksDB.listAll, true)
  T.ok(env.ns.Options.content.h > before, "the page grows with the spell list, so it scrolls to the end")
end

function tests.heal_listed_once_its_text_loads()
  local env = newEnv()
  env.unloadedIds = { [1064] = true } -- Chain Heal's text not loaded at login
  env.load(nil)
  SlashCmdList.HEALRANKS("")
  T.eq(spellCheck(env, "Chain Heal"), nil)
  T.eq(env.requested, 1064, "its text requested")
  env.unloadedIds = nil
  env.runTimers()
  T.ok(spellCheck(env, "Chain Heal"), "listed once the text arrives")
end

function tests.font_and_opacity()
  local env = newEnv({ lsm = true })
  env.load(nil)
  SlashCmdList.HEALRANKS("")
  local c = env.ns.Options.controls
  T.eq(c.font.text, "Friz Quadrata")
  T.eq(env.ns.core.Fonts(), { "Friz Quadrata", "Arial Narrow", "Morpheus", "Skurri", "Expressway" },
    "LibSharedMedia's name for a game font isn't listed twice")
  c.fontNext:UserClick()
  T.eq(HealRanksDB.font, "Arial Narrow")
  T.eq(rowFor(env, 331).avgText.font[1], "Fonts\\ARIALN.TTF")
  c.fontPrev:UserClick()
  c.fontPrev:UserClick()
  T.eq(HealRanksDB.font, "Expressway", "LibSharedMedia's fonts after the game's, wrapping round")
  T.eq(rowFor(env, 331).avgText.font[1], "Fonts\\Expressway.ttf")
  local w10 = rowFor(env, 331).w
  for _ = 1, 4 do
    c.sizePlus:UserClick()
  end
  T.eq(HealRanksDB.fontSize, 14)
  T.eq(rowFor(env, 331).avgText.font[2], 14)
  T.ok(rowFor(env, 331).w > w10, "rows widen with the font")
  for _ = 1, 3 do
    c.alphaMinus:UserClick()
  end
  T.eq(HealRanksDB.alpha, 0.7)
  T.eq(HealRanksFrame.alpha, 0.7)
  T.eq(c.alpha.text, "70%")
  for _ = 1, 10 do
    c.bgMinus:UserClick()
  end
  T.eq(HealRanksDB.bgAlpha, 0)
  T.eq(c.bgMinus.enabled, false)
  T.eq(rowFor(env, 331).bg.color[4], 0)
  -- A font that's gone (LibSharedMedia not loaded next time) falls back to the game's.
  local env2 = newEnv()
  env2.load({ font = "Expressway" })
  T.eq(rowFor(env2, 331).avgText.font[1], "Fonts\\FRIZQT__.TTF")
end

function tests.font_dropdown_with_previews()
  local env = newEnv({ menu = true, lsm = true })
  env.load(nil)
  SlashCmdList.HEALRANKS("")
  local c = env.ns.Options.controls
  T.ok(c.fontMenu and not c.fontNext, "a dropdown when the client has Blizzard's menu")
  local entries = env.openMenu(c.fontMenu)
  local names = {}
  for i, e in ipairs(entries) do
    names[i] = e.text
  end
  T.eq(names, { "Friz Quadrata", "Arial Narrow", "Morpheus", "Skurri", "Expressway" })
  T.eq(entries[2].font, { "Fonts\\ARIALN.TTF", 13, "" }, "each entry drawn in its own font")
  T.eq(entries[5].font[1], "Fonts\\Expressway.ttf")
  T.ok(entries[2].restored, "a pooled entry gets its own font back")
  T.ok(entries[1].selected() and not entries[2].selected())
  T.eq(c.preview.font, { "Fonts\\FRIZQT__.TTF", 10, "" }, "the sample row in the current font and size")
  entries[2].pick()
  env.runTimers() -- the page refreshes after the menu has handled the pick
  T.eq(HealRanksDB.font, "Arial Narrow")
  T.eq(rowFor(env, 331).avgText.font[1], "Fonts\\ARIALN.TTF")
  T.eq(c.preview.font[1], "Fonts\\ARIALN.TTF")
  T.eq(c.fontMenu.Text.font[1], "Fonts\\ARIALN.TTF", "the dropdown shows the font in itself")
  T.ok(c.preview.text:find("/s", 1, true))
  -- An aura change refreshes the page, but the font list is only rebuilt when the font changed.
  local generated = c.fontMenu.generated
  env.fire("UNIT_AURA", "player")
  env.runTimers()
  T.eq(c.fontMenu.generated, generated, "an open font list isn't rebuilt by aura changes")
  env.fire("PLAYER_REGEN_DISABLED")
  env.combat = true
  T.eq(c.fontMenu.enabled, false, "no font changes in combat")
end

function tests.unusable_font_falls_back_and_text_is_redrawn()
  local env = newEnv({ menu = true, lsm = true, lsmBroken = true })
  env.badFonts = { ["Interface\\AddOns\\Gone\\gone.ttf"] = true }
  env.load(nil)
  SlashCmdList.HEALRANKS("")
  local c = env.ns.Options.controls
  local broken
  for _, e in ipairs(env.openMenu(c.fontMenu)) do
    if e.text == "Broken" then
      broken = e
    end
  end
  T.eq(broken.font[1], "Fonts\\FRIZQT__.TTF", "an entry whose font fails is drawn in the default")
  broken.pick()
  local avg = rowFor(env, 331).avgText
  T.eq(avg.font[1], "Fonts\\FRIZQT__.TTF", "text never left without a usable font")
  T.eq(avg.text, "46")
  local sets = avg.textSets
  env.runTimers() -- a moment later every font string is styled and drawn again, and the page refreshes
  T.ok(avg.textSets > sets, "text drawn again for a font the client was still loading")
  T.eq(avg.text, "46")
  T.ok(c.preview.text:find("can't be loaded", 1, true), "the sample says the font can't be used")
end

-- The standalone options window (no Settings API).
function tests.options_window()
  local env = newEnv()
  env.load(nil)
  local O = env.ns.Options
  local c = O.controls
  SlashCmdList.HEALRANKS("")
  T.ok(HealRanksOptions:IsShown(), "/healranks opens the options")
  T.ok(c.setup.text:find("Make macros", 1, true) and c.setup.text:find("Action bars", 1, true)
    and c.setup.text:find("Click-cast", 1, true), "setting-up help")
  T.eq(c.count.text, "3")
  T.ok(c.modes.group.checked and not c.modes.always.checked)
  T.ok(c.status.text:find("1 = Healing Wave 4, 2 = Healing Wave 5, 3 = Healing Wave 7", 1, true), c.status.text)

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
  c.minus:UserClick()
  T.eq(HealRanksDB.count, 1)
  T.eq(c.minus.enabled, false, "no fewer than one key")
  T.ok(c.macroHint.text:find("HealRanks1,", 1, true), c.macroHint.text)

  c.lock:UserClick()
  T.eq(HealRanksDB.locked, true)
  c.modes.combat:UserClick()
  T.eq(HealRanksDB.show, "combat")
  T.eq(env.drivers["HealRanksFrame:visibility"], "[combat] show; hide")
  T.ok(c.modes.combat.checked and not c.modes.group.checked, "one mode checked")
  c.modes.combat:UserClick() -- clicking the checked mode again keeps it
  T.ok(c.modes.combat.checked)

  c.macros:UserClick()
  T.eq(env.macros.HealRanks1, { body = "/click HealRanks1", perChar = true })
  T.eq(env.macros.HealRanks2, nil, "macros for the keys in use")
  T.ok(env.messages[#env.messages]:find("macros HealRanks1 are ready", 1, true), env.messages[#env.messages])

  -- Changes made elsewhere show in the open window.
  env.combat = true
  env.pick(rowFor(env, 959), "1")
  T.ok(c.status.text:find("1 = Healing Wave 6", 1, true), c.status.text)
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
  for _, k in ipairs({ "plus", "fontNext", "sizePlus", "alphaMinus", "bgMinus", "lock", "listAll" }) do
    T.eq(c[k].enabled, false, k .. " disabled in combat")
  end
  T.eq(c.modes.always.enabled, false)
  T.eq(spellCheck(env, "Chain Heal").enabled, false)
  T.ok(c.combatNote.shown)
  -- Even a click that gets through changes nothing protected.
  c.plus.scripts.OnClick(c.plus)
  T.eq(HealRanksDB.count, 3)
  c.lock.checked = false
  c.lock.scripts.OnClick(c.lock)
  T.eq(HealRanksDB.locked, true)
  T.eq(c.lock.checked, true, "check box put back")
  local chain = spellCheck(env, "Chain Heal")
  chain.checked = true
  chain.scripts.OnClick(chain)
  T.eq(shownNames(env), { "Healing Wave" })
  c.sizePlus.scripts.OnClick(c.sizePlus)
  T.eq(HealRanksDB.fontSize, 10)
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
  T.ok(env.messages[#env.messages]:find("3 = Healing Wave 7", 1, true))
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
  env.pick(rowFor(env, 331), "1")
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
