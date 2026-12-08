-- HealRanks options: how to set it up, which spells, number of keys, when the stack shows, font
-- and opacity, position, macros. A page under Options > AddOns when the client has the Settings
-- canvas API, else a window of its own; /healranks opens either. The page scrolls; its sections
-- are frames anchored one below the other, so the spell list can grow. Every change goes through
-- ns.core, which refuses in combat (protected frames), so the controls are disabled in combat.

local _, ns = ...
local R = ns.Ranks
local O = {}
ns.Options = O

local core, panel, content, category, standalone
local controls = {} -- built widgets, for Refresh
O.controls = controls -- for the tests

local WIDTH = 440
local HEIGHT = 560 -- the window (the Settings page has its own size)

local SETUP_TEXT = table.concat({
  "1. Click |cffffd100Make macros|r (under Keys). It makes character macros HealRanks1, HealRanks2 and so on, one "
    .. "per key. Each casts the rank you put on that key at the unit under your mouse.",
  "2. Put the macros where you press them:",
  "   |cffffd100Action bars:|r drag each macro onto an action button and bind that button to the key you want. "
    .. "Hover a party or raid frame (or a player) and press it.",
  "   |cffffd100Click-cast addons|r (EllesmereUI, Clique, Cell, ...): make each macro the hover-cast for a key, "
    .. "for example EllesmereUI's click-cast: a Macro binding, HealRanks1, on hover key 1.",
  "3. Hover a rank in the stack and press a number key (1, 2, ...) to put that rank on that key. "
    .. "This works in combat; nothing else here does.",
  "If a key casts on you rather than the frame you hover, check Options > Combat > Self Cast key "
    .. "(a held Self Cast key overrides the mouseover).",
}, "\n")

local DUNGEON_TEXT = "Inside dungeons and raids, WoW Forever's spell text overstates low ranks: it leaves out the "
  .. "penalty for ranks learned far below your level, but the heals themselves don't change. So in an instance "
  .. "HealRanks shows the amounts it last read outside at the same level and bonus healing, which covers "
  .. "gear sets and buffs. Put on gear inside that it hasn't seen, and it works the amounts out from readings "
  .. "with two or more other bonus healing values (|cffb3e6fflight blue|r). |cffffd100Yellow|r numbers were read "
  .. "outside with other gear, buffs or level; "
  .. "|cffff8033orange|r ones come from inside and may be too high. Step outside once in each set of gear you "
  .. "heal in to record it."

-- --------------------------------------------------------------------------- widgets

local function label(parent, text, font, x, y, width)
  local fs = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlight")
  fs:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
  if width then
    fs:SetWidth(width)
    fs:SetJustifyH("LEFT")
  end
  fs:SetText(text)
  return fs
end

local function button(parent, text, x, y, w, onClick)
  local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  b:SetSize(w, 22)
  b:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
  b:SetText(text)
  b:SetScript("OnClick", onClick)
  return b
end

local function check(parent, text, x, y, onClick)
  local c = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
  c:SetSize(24, 24)
  c:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
  c:SetScript("OnClick", onClick)
  c.label = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  c.label:SetPoint("LEFT", c, "RIGHT", 4, 0)
  c.label:SetText(text)
  return c
end

-- "-  value  +" with a label in front: returns the minus button, value text and plus button.
local function stepper(parent, text, y, onMinus, onPlus)
  label(parent, text, "GameFontHighlight", 16, y - 4)
  local minus = button(parent, "-", 150, y, 26, onMinus)
  local value = label(parent, "", "GameFontHighlight", 180, y - 4)
  value:SetWidth(120)
  value:SetJustifyH("CENTER")
  local plus = button(parent, "+", 304, y, 26, onPlus)
  return minus, value, plus
end

-- A section: a frame under the previous one (or the top), `height` tall, with a title.
local SECTION_GAP = 8
local lastSection
local sections = {}
local function section(title, height)
  local s = CreateFrame("Frame", nil, content)
  sections[#sections + 1] = s
  s:SetSize(WIDTH, height)
  if lastSection then
    s:SetPoint("TOPLEFT", lastSection, "BOTTOMLEFT", 0, -SECTION_GAP)
  else
    s:SetPoint("TOPLEFT", content, "TOPLEFT", 0, 0)
  end
  lastSection = s
  if title then
    label(s, title, "GameFontNormal", 16, 0)
  end
  return s
end

local function percent(a)
  return string.format("%d%%", math.floor(a * 100 + 0.5))
end

-- --------------------------------------------------------------------------- page

local function build()
  lastSection, sections = nil, {}
  local top = section(nil, 46)
  label(top, "HealRanks", "GameFontNormalLarge", 16, -12)
  label(top, "Put any rank of your spells on your keys, in combat too.", "GameFontHighlightSmall", 120, -16)

  local setup = section("Setting up", 200)
  controls.setup = label(setup, SETUP_TEXT, "GameFontHighlightSmall", 16, -20, WIDTH - 32)
  local textHeight = controls.setup.GetStringHeight and controls.setup:GetStringHeight()
  if type(textHeight) == "number" and textHeight > 0 then
    setup:SetHeight(textHeight + 26)
  end

  -- Spells: rows made in Refresh, as many as the spellbook has.
  controls.spellSection = section("Spells", 60)
  controls.listAll = check(controls.spellSection, "Also list spells that don't heal", 16, -20, function(self)
    core.SetListAll(self:GetChecked() and true or false)
    O.Refresh()
  end)
  controls.spellChecks = {}
  controls.noSpells = label(controls.spellSection, "", "GameFontDisableSmall", 20, -48, WIDTH - 40)

  local keys = section("Keys", 120)
  controls.minus, controls.count, controls.plus = stepper(keys, "Number of keys", -22, function()
    core.SetCount(core.Settings().count - 1)
    O.Refresh()
  end, function()
    core.SetCount(core.Settings().count + 1)
    O.Refresh()
  end)
  controls.macros = button(keys, "Make macros", 16, -52, 120, function()
    core.MakeMacros()
  end)
  controls.macroHint = label(keys, "", "GameFontHighlightSmall", 146, -54, WIDTH - 162)
  controls.status = label(keys, "", "GameFontHighlightSmall", 16, -84, WIDTH - 32)

  local show = section("Show the stack", 22 + 24 * #R.SHOW_MODES + 20)
  controls.modes = {}
  for i, m in ipairs(R.SHOW_MODES) do
    local key = m.key
    controls.modes[key] = check(show, m.label, 16, -20 - (i - 1) * 24, function()
      core.SetShow(key)
      O.Refresh()
    end)
  end
  label(show, "While unlocked it always shows, so you can place it.", "GameFontDisableSmall", 20,
    -24 - 24 * #R.SHOW_MODES)

  local look = section("Look", 172)
  if MenuUtil then
    -- A dropdown of every font, each entry drawn in its own font (Blizzard's menu, as BugSack's).
    label(look, "Font", "GameFontHighlight", 16, -26)
    local menu = CreateFrame("DropdownButton", nil, look, "WowStyle1DropdownTemplate")
    menu:SetPoint("TOPLEFT", look, "TOPLEFT", 150, -20)
    menu:SetWidth(180)
    menu:SetupMenu(function(_, root)
      if root.SetScrollMode then
        root:SetScrollMode(20 * 20)
      end
      for _, name in ipairs(core.Fonts()) do
        local entry = root:CreateRadio(name, function()
          return core.Settings().font == name
        end, function()
          core.SetFont(name)
          C_Timer.After(0, O.Refresh) -- after the menu has finished handling the pick
        end)
        -- Entry buttons are pooled with every other menu (the game's and other addons'), and the
        -- menu refuses SetFont on their text: set a font object, and put the entry's own back when
        -- the button returns to the pool.
        entry:AddInitializer(function(button)
          local fs = button.fontString
          if fs and fs.SetFontObject then
            if fs.healRanksOwn == nil then
              fs.healRanksOwn = fs.GetFontObject and fs:GetFontObject() or false
            end
            fs:SetFontObject(core.FontObject(name, 13))
          end
        end)
        if entry.AddResetter then
          entry:AddResetter(function(button)
            local fs = button.fontString
            if fs and fs.healRanksOwn then
              fs:SetFontObject(fs.healRanksOwn)
            end
          end)
        end
      end
    end)
    controls.fontMenu = menu
  else
    controls.fontPrev, controls.font, controls.fontNext = stepper(look, "Font", -22, function()
      O.CycleFont(-1)
    end, function()
      O.CycleFont(1)
    end)
    controls.fontPrev:SetText("<")
    controls.fontNext:SetText(">")
  end
  -- A sample row in the chosen font and size.
  controls.preview = label(look, "", "GameFontHighlight", 150, -52)
  controls.sizeMinus, controls.size, controls.sizePlus = stepper(look, "Font size", -82, function()
    core.SetFontSize(core.Settings().fontSize - 1)
    O.Refresh()
  end, function()
    core.SetFontSize(core.Settings().fontSize + 1)
    O.Refresh()
  end)
  controls.alphaMinus, controls.alpha, controls.alphaPlus = stepper(look, "Opacity", -110, function()
    core.SetAlpha(core.Settings().alpha - 0.1)
    O.Refresh()
  end, function()
    core.SetAlpha(core.Settings().alpha + 0.1)
    O.Refresh()
  end)
  controls.bgMinus, controls.bg, controls.bgPlus = stepper(look, "Background", -138, function()
    core.SetBgAlpha(core.Settings().bgAlpha - 0.1)
    O.Refresh()
  end, function()
    core.SetBgAlpha(core.Settings().bgAlpha + 0.1)
    O.Refresh()
  end)

  local dungeons = section("In dungeons", 80)
  controls.dungeonNote = label(dungeons, DUNGEON_TEXT, "GameFontHighlightSmall", 16, -20, WIDTH - 32)
  local noteHeight = controls.dungeonNote.GetStringHeight and controls.dungeonNote:GetStringHeight()
  if type(noteHeight) == "number" and noteHeight > 0 then
    dungeons:SetHeight(noteHeight + 26)
  end

  local pos = section("Position", 84)
  controls.lock = check(pos, "Lock (unlock to drag the stack by its bar)", 16, -20, function(self)
    core.SetLocked(self:GetChecked() and true or false)
    O.Refresh()
  end)
  controls.reset = button(pos, "Reset position", 16, -50, 120, function()
    core.ResetPosition()
  end)

  local foot = section(nil, 30)
  controls.combatNote = label(foot, "Leave combat to change these.", "GameFontRedSmall", 16, -4)
end

function O.CycleFont(step)
  local fonts = core.Fonts()
  local current = core.Settings().font
  local at = 1
  for i, name in ipairs(fonts) do
    if name == current then
      at = i
    end
  end
  core.SetFont(fonts[(at - 1 + step) % #fonts + 1])
  O.Refresh()
end

local function enable(widget, on)
  if widget.SetEnabled then
    widget:SetEnabled(on)
  end
  if widget.label then
    widget.label:SetAlpha(on and 1 or 0.5)
  end
end

-- The spell list: healing spells (and the shown ones) or every ranked spell, two columns.
local function refreshSpells(combat, listAll)
  local list = {}
  local spells = core.Spells()
  for _, s in ipairs(spells) do
    if listAll or s.heal or s.shown then
      list[#list + 1] = s
    end
  end
  local checks, sec = controls.spellChecks, controls.spellSection
  for i, s in ipairs(list) do
    local c = checks[i]
    if not c then
      local col, row = (i - 1) % 2, math.floor((i - 1) / 2)
      c = check(sec, "", 16 + col * 210, -46 - row * 24, function(self)
        core.SetSpellShown(self.spell, self:GetChecked() and true or false)
        O.Refresh()
      end)
      checks[i] = c
    end
    c.spell = s.name
    c.label:SetText(s.name .. " |cff888888(" .. s.ranks .. ")|r")
    c:SetChecked(s.shown)
    enable(c, not combat)
    c:Show()
    c.label:Show()
  end
  for i = #list + 1, #checks do
    checks[i]:Hide()
    checks[i].label:Hide()
  end
  if #list == 0 then
    controls.noSpells:SetText(#spells == 0 and "No ranked spells found in your spellbook."
      or "None of your ranked spells heal: tick \"Also list spells that don't heal\" to see them.")
    controls.noSpells:Show()
  else
    controls.noSpells:Hide()
  end
  sec:SetHeight(46 + math.max(1, math.ceil(#list / 2)) * 24 + 4)
  -- The scroll child is as tall as the sections, so the last one can be scrolled to.
  local height = 0
  for i, s in ipairs(sections) do
    height = height + (s:GetHeight() or 0) + (i > 1 and SECTION_GAP or 0)
  end
  content:SetHeight(height + 16)
end

-- Show the current settings. `combat` overrides InCombatLockdown (still false while
-- PLAYER_REGEN_DISABLED runs).
function O.Refresh(combat)
  -- Only while the page is on screen (OnShow refreshes it): this runs on aura changes too.
  if not (panel and core) or not (panel.IsVisible or panel.IsShown)(panel) then
    return
  end
  if combat == nil then
    combat = core.inCombat()
  end
  local s = core.Settings()
  controls.listAll:SetChecked(s.listAll)
  refreshSpells(combat, s.listAll)
  controls.count:SetText(tostring(s.count))
  controls.macroHint:SetText("Character macros HealRanks" .. R.KeyRange(s.count)
    .. ", one per key (see Setting up).")
  controls.status:SetText("Now: " .. core.Status())
  enable(controls.minus, not combat and s.count > 1)
  enable(controls.plus, not combat and s.count < R.MAX_SLOTS)
  enable(controls.macros, not combat)
  enable(controls.reset, not combat)
  for key, c in pairs(controls.modes) do
    c:SetChecked(key == s.show)
    enable(c, not combat)
  end
  if controls.fontMenu then
    local menu = controls.fontMenu
    -- Rebuilt only when the font changed, and never while open (that would close or scroll it).
    if menu.GenerateMenu and controls.menuFont ~= s.font and not (menu.IsMenuOpen and menu:IsMenuOpen()) then
      menu:GenerateMenu() -- shows the current font as its text
      controls.menuFont = s.font
    end
    if menu.Text and menu.Text.SetFontObject then
      menu.Text:SetFontObject(core.FontObject(s.font, 13))
    end
    enable(menu, not combat)
  else
    controls.font:SetText(s.font)
    enable(controls.fontPrev, not combat)
    enable(controls.fontNext, not combat)
  end
  controls.preview:SetText("R5   804   322/s   4.23/m")
  if not core.StyleFont(controls.preview, s.font, s.fontSize) then
    controls.preview:SetText("R5   804   322/s   4.23/m   (font can't be loaded: drawn in the default)")
  end
  controls.size:SetText(tostring(s.fontSize))
  controls.alpha:SetText(percent(s.alpha))
  controls.bg:SetText(percent(s.bgAlpha))
  enable(controls.sizeMinus, not combat and s.fontSize > R.FONT_SIZES.min)
  enable(controls.sizePlus, not combat and s.fontSize < R.FONT_SIZES.max)
  enable(controls.alphaMinus, not combat and s.alpha > 0.1)
  enable(controls.alphaPlus, not combat and s.alpha < 1)
  enable(controls.bgMinus, not combat and s.bgAlpha > 0)
  enable(controls.bgPlus, not combat and s.bgAlpha < 1)
  controls.lock:SetChecked(s.locked)
  enable(controls.lock, not combat)
  enable(controls.listAll, not combat)
  if combat then
    controls.combatNote:Show()
  else
    controls.combatNote:Hide()
  end
end

-- A scrolling area filling `parent` (inset), with the page as its scroll child.
local function scrollArea(parent, top)
  local scroll = CreateFrame("ScrollFrame", nil, parent, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, top or 0)
  scroll:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", -28, 8)
  content = CreateFrame("Frame", nil, scroll)
  content:SetSize(WIDTH, 1200)
  scroll:SetScrollChild(content)
  O.content = content -- for the tests
end

function O.Init(c)
  core = c
  local settings = Settings
  panel = CreateFrame("Frame", "HealRanksOptions", UIParent)
  panel.name = "HealRanks"
  panel:Hide()
  if settings and settings.RegisterCanvasLayoutCategory and settings.RegisterAddOnCategory then
    scrollArea(panel, 0)
    build()
    category = settings.RegisterCanvasLayoutCategory(panel, "HealRanks")
    settings.RegisterAddOnCategory(category)
  else
    standalone = true
    panel:SetSize(WIDTH + 36, HEIGHT)
    panel:SetFrameStrata("DIALOG")
    panel:SetPoint("CENTER")
    panel:EnableMouse(true)
    panel:SetMovable(true)
    panel:RegisterForDrag("LeftButton")
    panel:SetScript("OnDragStart", panel.StartMoving)
    panel:SetScript("OnDragStop", panel.StopMovingOrSizing)
    local bg = panel:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(0.05, 0.05, 0.08, 0.95)
    local close = CreateFrame("Button", nil, panel, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -2, -2)
    scrollArea(panel, -24)
    build()
    if UISpecialFrames then
      table.insert(UISpecialFrames, "HealRanksOptions") -- Escape closes it
    end
  end
  panel:SetScript("OnShow", function()
    core.PreloadFonts() -- fonts other addons registered since login
    O.Refresh()
  end)
end

function O.Open()
  if not panel then
    return
  end
  if standalone then
    if panel:IsShown() then
      panel:Hide()
    else
      panel:Show()
    end
    return
  end
  if core.inCombat() then
    core.say("options open out of combat.") -- the Settings window can't open in combat
    return
  end
  Settings.OpenToCategory(category:GetID())
end
