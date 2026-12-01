-- HealRanks options: number of keys, when the stack shows, position, macros. A page under
-- Options > AddOns when the client has the Settings canvas API, else a window of its own; /healranks
-- opens either. Every change goes through ns.core, which refuses in combat (protected frames), so
-- the controls are disabled while in combat.

local _, ns = ...
local R = ns.Ranks
local O = {}
ns.Options = O

local core, panel, category, standalone
local controls = {} -- built widgets, for Refresh
O.controls = controls -- for the tests

local WIDTH = 420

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

local function build(f)
  local y = -16
  label(f, "HealRanks", "GameFontNormalLarge", 16, y)
  y = y - 28
  label(f, "A stack of your Healing Wave ranks. Hover a rank and press a number key to put that rank on "
    .. "the hover key with that number. Works in combat; these settings change out of combat only.",
    "GameFontHighlightSmall", 16, y, WIDTH - 32)
  y = y - 44

  label(f, "Hover keys", "GameFontNormal", 16, y)
  y = y - 24
  controls.minus = button(f, "-", 16, y, 26, function()
    core.SetCount(core.Settings().count - 1)
    O.Refresh()
  end)
  controls.count = label(f, "", "GameFontHighlightLarge", 50, y - 2)
  controls.count:SetWidth(24)
  controls.count:SetJustifyH("CENTER")
  controls.plus = button(f, "+", 78, y, 26, function()
    core.SetCount(core.Settings().count + 1)
    O.Refresh()
  end)
  controls.keysHint = label(f, "", "GameFontHighlightSmall", 114, y - 4, WIDTH - 130)
  y = y - 30
  controls.macros = button(f, "Make macros", 16, y, 120, function()
    core.MakeMacros()
  end)
  controls.macroHint = label(f, "", "GameFontHighlightSmall", 146, y - 2, WIDTH - 162)
  y = y - 34
  controls.status = label(f, "", "GameFontHighlightSmall", 16, y, WIDTH - 32)
  y = y - 26

  label(f, "Show the stack", "GameFontNormal", 16, y)
  y = y - 22
  controls.modes = {}
  for _, m in ipairs(R.SHOW_MODES) do
    local key = m.key
    controls.modes[key] = check(f, m.label, 16, y, function()
      core.SetShow(key)
      O.Refresh()
    end)
    y = y - 24
  end
  label(f, "While unlocked it always shows, so you can place it.", "GameFontDisableSmall", 20, y - 2)
  y = y - 26

  label(f, "Position", "GameFontNormal", 16, y)
  y = y - 22
  controls.lock = check(f, "Lock (unlock to drag the stack by its bar)", 16, y, function(self)
    core.SetLocked(self:GetChecked() and true or false)
    O.Refresh()
  end)
  y = y - 28
  controls.reset = button(f, "Reset position", 16, y, 120, function()
    core.ResetPosition()
  end)
  y = y - 34
  controls.combatNote = label(f, "Leave combat to change these.", "GameFontRedSmall", 16, y)
  return -y + 16
end

local function enable(widget, on)
  if widget.SetEnabled then
    widget:SetEnabled(on)
  end
  if widget.label then
    widget.label:SetAlpha(on and 1 or 0.5)
  end
end

-- Show the current settings. `combat` overrides InCombatLockdown (still false while
-- PLAYER_REGEN_DISABLED runs).
function O.Refresh(combat)
  if not (panel and core) then
    return
  end
  if combat == nil then
    combat = core.inCombat()
  end
  local s = core.Settings()
  controls.count:SetText(tostring(s.count))
  controls.keysHint:SetText("Keys " .. R.KeyRange(s.count) .. " pick ranks while you hover the stack.")
  controls.macroHint:SetText("Character macros HealRanks" .. R.KeyRange(s.count) .. " (/click HealRanksN). Bind "
    .. "each in EllesmereUI's click-cast as the Macro on hover key N.")
  controls.status:SetText("Now: " .. core.Status())
  enable(controls.minus, not combat and s.count > 1)
  enable(controls.plus, not combat and s.count < R.MAX_SLOTS)
  enable(controls.macros, not combat)
  enable(controls.reset, not combat)
  for key, c in pairs(controls.modes) do
    c:SetChecked(key == s.show)
    enable(c, not combat)
  end
  controls.lock:SetChecked(s.locked)
  enable(controls.lock, not combat)
  if combat then
    controls.combatNote:Show()
  else
    controls.combatNote:Hide()
  end
end

function O.Init(c)
  core = c
  local settings = Settings
  if settings and settings.RegisterCanvasLayoutCategory and settings.RegisterAddOnCategory then
    panel = CreateFrame("Frame", "HealRanksOptions", UIParent)
    panel.name = "HealRanks"
    panel:Hide()
    build(panel)
    category = settings.RegisterCanvasLayoutCategory(panel, "HealRanks")
    settings.RegisterAddOnCategory(category)
  else
    panel = CreateFrame("Frame", "HealRanksOptions", UIParent)
    standalone = true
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
    panel:SetSize(WIDTH, build(panel))
    panel:Hide()
    if UISpecialFrames then
      table.insert(UISpecialFrames, "HealRanksOptions") -- Escape closes it
    end
  end
  panel:SetScript("OnShow", function()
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
