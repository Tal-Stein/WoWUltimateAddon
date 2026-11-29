local ADDON, ns = ...
local L = ns.L
local FM = ns.Farming
local FS = ns.FarmSources

-- Gold Farming: grades zones on the world map for farming, through one of two lenses:
--   Mobs       how many non-elite hostile mobs at your level live in each zone (Questie's Forever
--              spawns), with the gold per kill your own kills have recorded for each
--   Gathering  what your herbalism/mining nodes there are worth at auction (plus farmed mobs)
--   Continent maps  each zone you can gather in is tinted with the game's own zone highlight in
--                   its grade's color; a panel beside the map lists the best zones for you and
--                   details the zone under the cursor.
--   Zone maps       pins on every node you can gather; the panel details the zone.
-- The toggle sits in the world map's own filter menu. Numbers come from Services/FarmSources.lua.
local G = {}
ns.GoldFarming = G

G.COLORS = {
  excellent = { 1, 0.82, 0 },
  good = { 0.25, 0.9, 0.25 },
  fair = { 0.45, 0.7, 1 },
  poor = { 0.6, 0.6, 0.6 },
}
local SHADE_ALPHA = 0.45
local PIN_SIZE = 12
local PANEL_LINES = 9
local BEST_ZONES = 7
local OLD_SCAN_DAYS = 3
local HOVER_EVERY = 0.1
local ICONS = {
  herbalism = "Interface\\Icons\\INV_Misc_Flower_02",   -- Find Herbs
  mining = "Interface\\Icons\\Spell_Nature_Earthquake", -- Find Minerals
}
-- Points inside a zone's bounding box to try, center first, when looking for a spot on the zone.
local PROBES = { { .5, .5 }, { .4, .5 }, { .6, .5 }, { .5, .4 }, { .5, .6 }, { .3, .3 }, { .7, .3 }, { .3, .7 }, { .7, .7 } }

G.highlights, G.labels, G.pins, G.areas = {}, {}, {}, {}
local AREA_CELL = 0.05    -- spawns this close (share of the map) join one area
local AREA_MOBS = 8       -- mobs drawn per zone, most valuable first
local FILL_ALPHA = 0.22   -- the area's soft fill, like the game's quest areas
local RING_ALPHA = 0.65   -- and its outline; full when hovered
local AREA_FILL = "Interface\\AddOns\\Ultimate\\Media\\AreaFill"
local AREA_RING = "Interface\\AddOns\\Ultimate\\Media\\AreaRing"

local function o() return ns.db.farming end
local function active() return ns.Modules:IsActive("farming") and o().showOnMap end
local function mapTypes() return Enum and Enum.UIMapType or { Continent = 2, Zone = 3 } end

local function mapName(id)
  local info = C_Map and ns.Safe.read(C_Map.GetMapInfo, id)
  return info and info.name or tostring(id)
end

local function colorize(text, c)
  return string.format("|cff%02x%02x%02x%s|r", c[1] * 255, c[2] * 255, c[3] * 255, text)
end

local function gradeText(grade)
  return grade and colorize(L["FARM_GRADE_" .. grade], G.COLORS[grade]) or ""
end

local function money(copper)
  if type(GetCoinTextureString) == "function" then return GetCoinTextureString(copper) end
  local g, s, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
  if g > 0 then return string.format("%dg %ds %dc", g, s, c) end
  if s > 0 then return string.format("%ds %dc", s, c) end
  return string.format("%dc", c)
end

local function area(mapID)
  if not (C_Map and C_Map.GetMapWorldSize) then return nil end
  local ok, w, h = pcall(C_Map.GetMapWorldSize, mapID)
  if ok and type(w) == "number" and type(h) == "number" and w > 0 and h > 0 then return w * h end
end

------------------------------------------------------------------------------
-- Scores
------------------------------------------------------------------------------
-- Minutes to a zone's center at your current run speed, straight-line; 0 in the zone you're in.
-- nil when your position isn't known or the zone is on another continent.
function G.TravelMinutes(mapID)
  local here = C_Map and ns.Safe.read(C_Map.GetBestMapForUnit, "player")
  if here == mapID then return 0 end
  if not (UnitPosition and C_Map and C_Map.GetWorldPosFromMapPos and CreateVector2D) then return nil end
  local ok, py, px, _, instance = pcall(UnitPosition, "player")
  if not ok or type(py) ~= "number" or ns.Safe.isSecret(py) then return nil end
  local ok2, continent, pos = pcall(C_Map.GetWorldPosFromMapPos, mapID, CreateVector2D(0.5, 0.5))
  if not ok2 or not pos or (instance and continent ~= instance) then return nil end
  local zy, zx = pos:GetXY()
  local speed = 7
  if GetUnitSpeed then
    local ok3, _, run = pcall(GetUnitSpeed, "player")
    if ok3 and type(run) == "number" and run > 0 then speed = run end
  end
  return math.sqrt((zy - py) ^ 2 + (zx - px) ^ 2) / speed / 60
end

local function viewContext()
  return {
    minutes = G.TravelMinutes,
    levels = function(mapID)
      if not (C_Map and C_Map.GetMapLevels) then return nil end
      local ok, lo, hi = pcall(C_Map.GetMapLevels, mapID)
      if ok and type(lo) == "number" and type(hi) == "number" and lo > 0 then return lo, hi end
    end,
    level = ns.Safe.read(UnitLevel, "player"),
  }
end

local function view() return o().view or "best" end
local function lens() return o().lens or "mobs" end
G.LENSES = { "mobs", "gathering" }

-- Scores are worked out again only after something they depend on changed (G.Invalidate: map
-- opened, skills, prices, kills, settings); browsing the map just redraws.
G.dirty, G.version = true, 0
function G.Invalidate()
  G.dirty, G.version = true, G.version + 1
  if ns.FarmTargeting and ns.FarmTargeting.Reset then ns.FarmTargeting.Reset() end
  if G.ClearAreas then G.ClearAreas() end
end

function G.Score()
  if G.dirty or not G.scores then
    G.dirty = false
    G.skills = FS.Skills()
    G.building = false
    if lens() == "mobs" then
      local index, levels = FS.MobIndex()
      if index then
        -- Values looked up as needed (your kills or ForeverDB), for the mobs around your level.
        local skills = G.skills
        local values = setmetatable({}, { __index = function(t, npcID)
          local v = FS.MobValue(npcID, skills) or false
          rawset(t, npcID, v)
          return v
        end })
        G.scores = FM.MobZones(index, levels, ns.Safe.read(UnitLevel, "player") or 1,
          setmetatable({}, { __index = function(_, id) return values[id] or nil end }), FS.NpcName, area,
          ns.FarmTargeting.Yardstick())
      else
        G.scores, G.building = {}, true
      end
    else
      G.scores = FM.ScoreZones(FS.Zones(), ns.GatherNodes, G.skills, FS.Price, area,
        o().includeMobs ~= false and FS.Mobs(G.skills) or nil)
    end
    G.byMap = {}
    for _, z in ipairs(G.scores) do G.byMap[z.mapID] = z end
  end
  G.viewList = FM.View(G.scores, view(), viewContext())
  G.inView = {}
  for _, z in ipairs(G.viewList) do G.inView[z.mapID] = z end
end

------------------------------------------------------------------------------
-- Panel beside the map
------------------------------------------------------------------------------
local function profLine()
  local parts = {}
  for _, prof in ipairs({ "herbalism", "mining", "skinning" }) do
    if G.skills[prof] then parts[#parts + 1] = L["PROF_" .. prof] .. " " .. G.skills[prof] end
  end
  return table.concat(parts, "  ·  ")
end

-- A mob's value in two parts: what it gives ("50c per kill · 1g/hr") and the fine print
-- ("+20c rare drops · Forever data · yours: 40c over 3 kills"), so tooltips can put them on two
-- lines.
function G.MobValueParts(v)
  local main = string.format(L.FARM_PER_KILL, money(v.perKill))
  local hour = FM.PerHour(v.perKill, ns.KillLog.Pace())
  if hour then main = main .. "  ·  " .. string.format(L.FARM_PER_HOUR, money(hour)) end
  local detail = {}
  if (v.rare or 0) >= 1 then detail[#detail + 1] = string.format(L.FARM_RARE, money(v.rare)) end
  detail[#detail + 1] = v.source == "forever" and L.FARM_FROM_FOREVER or string.format(L.FARM_KILLS, v.kills or 0)
  if v.own then detail[#detail + 1] = string.format(L.FARM_YOURS, money(v.own.perKill), v.own.kills) end
  return main, table.concat(detail, "  ·  ")
end

-- Both on one line, for the panel beside the map.
local function mobValueText(v)
  local main, detail = G.MobValueParts(v)
  return main .. "  |cff808080(" .. detail .. ")|r"
end
G.MobValueText = mobValueText

local function entryLine(e)
  if e.kind == "mob" then
    local text = (e.name or "?")
    if e.minLevel then
      text = text .. string.format(e.minLevel == e.maxLevel and " (%d)" or " (%d-%d)", e.minLevel, e.maxLevel)
      text = text .. "  |cff808080" .. string.format(L.FARM_HERE_COUNT, e.count) .. "|r"
    end
    if e.price then return text .. "  " .. mobValueText(e.value or { perKill = e.price, kills = e.kills }) end
    return text .. "  |cff808080" .. L.FARM_NOT_FARMED .. "|r"
  end
  local text = string.format(L.FARM_NODE_COUNT, e.count, e.name)
  if e.status == "unknown" then
    text = text .. "  |cff808080(" .. L.FARM_SKILL_UNKNOWN .. ")|r"
  end
  if e.price then
    text = text .. "  " .. money(e.price)
    if e.source == "vendor" then
      text = text .. " |cff808080(" .. L.FARM_VENDOR .. ")|r"
    elseif e.age and e.age > OLD_SCAN_DAYS then
      text = text .. " |cff808080(" .. string.format(L.FARM_SCAN_AGE, e.age) .. ")|r"
    end
  else
    text = text .. "  |cff808080" .. L.FARM_NO_PRICE .. "|r"
  end
  return text
end

local function panelLines()
  local lines = {}
  local zoneID = (G.mapType == mapTypes().Zone) and G.mapID or G.hover
  if G.building then
    lines[1] = L.MODULE_FARMING
    lines[2] = L.FARM_BUILDING
  elseif lens() == "gathering" and next(G.skills) == nil and #G.scores == 0 then
    lines[1] = L.MODULE_FARMING
    lines[2] = L.FARM_NO_PROFESSION
  elseif zoneID then
    local z = G.byMap[zoneID]
    lines[1] = mapName(zoneID) .. (z and z.grade and ("  " .. gradeText(z.grade)) or "")
    if not z then
      lines[2] = L.FARM_NOTHING
    else
      for _, e in ipairs(z.entries) do
        if #lines >= PANEL_LINES then break end
        lines[#lines + 1] = entryLine(e)
      end
    end
  else
    lines[1] = L["FARM_LENS_" .. lens()] .. ": " .. L["FARM_VIEW_" .. view()]
    lines[2] = lens() == "mobs" and string.format(L.FARM_MOBS_SUB, ns.Safe.read(UnitLevel, "player") or 1) or profLine()
    local shown = 0
    for _, z in ipairs(G.viewList) do
      if shown >= BEST_ZONES then break end
      shown = shown + 1
      local where = ""
      if z.minutes then
        where = "  |cff808080" .. (z.minutes < 0.5 and L.FARM_HERE or
          string.format(L.FARM_MINUTES, math.max(1, math.floor(z.minutes + 0.5)))) .. "|r"
      elseif z.minLevel then
        where = string.format("  |cff808080(%d-%d)|r", z.minLevel, z.maxLevel)
      end
      lines[#lines + 1] = gradeText(z.grade) .. "  " .. mapName(z.mapID) .. where ..
        "  |cff808080" .. z.entries[1].name .. "|r"
    end
    if shown == 0 then
      local anyGraded = false
      for _, z in ipairs(G.scores) do if z.grade then anyGraded = true end end
      lines[#lines + 1] = anyGraded and L["FARM_EMPTY_" .. view()]
        or (#G.scores > 0 and L.FARM_NO_PRICES or L.FARM_NOTHING)
    end
  end
  return lines
end

------------------------------------------------------------------------------
-- Gold goal (per character, UltimateCharDB.farmGoal in copper)
------------------------------------------------------------------------------
local function goal() return type(UltimateCharDB) == "table" and UltimateCharDB.farmGoal or nil end

-- Your best timed rate among the mobs on show: copper per hour and the mob's name.
local function bestRate(zones)
  local best, name
  for _, z in ipairs(zones) do
    for _, e in ipairs(z.entries or {}) do
      local h = e.kind == "mob" and FM.PerHour(e.price, ns.KillLog.Pace())
      if h and (not best or h > best) then best, name = h, e.name end
    end
  end
  return best, name
end

local function goalLine()
  local target = goal()
  if not target then return nil end
  local zoneID = (G.mapType == mapTypes().Zone) and G.mapID or G.hover
  local zones = zoneID and G.byMap[zoneID] and { G.byMap[zoneID] } or G.viewList or {}
  local rate, mob = bestRate(zones)
  local g = FM.Goal(target, ns.Safe.read(GetMoney), rate)
  local text = string.format(L.FARM_GOAL_LINE, money(target), money(g.left))
  if g.hours then text = text .. "  |cff808080" .. string.format(L.FARM_GOAL_TIME, FM.FormatHours(g.hours), mob) .. "|r" end
  return text
end

function G.CheckGoal()
  local target = goal()
  if not target then return end
  if FM.Goal(target, ns.Safe.read(GetMoney)).reached then
    UltimateCharDB.farmGoal = nil
    ns:Print(L.FARM_GOAL_REACHED)
    if PlaySound and SOUNDKIT and SOUNDKIT.UI_QUEST_ROLLING_FORWARD_01 then pcall(PlaySound, SOUNDKIT.UI_QUEST_ROLLING_FORWARD_01) end
  end
  G.RenderPanel()
end

function G.AcceptGoal(copper)
  if type(UltimateCharDB) ~= "table" or type(copper) ~= "number" or copper <= 0 then return end
  if copper <= (ns.Safe.read(GetMoney) or 0) then
    ns:Print(L.FARM_GOAL_ALREADY)
    return
  end
  UltimateCharDB.farmGoal = copper
  G.RenderPanel()
end

-- Our own small dialog with the game's money box (writing StaticPopupDialogs taints the shared
-- popups). Enter accepts, Escape closes.
local function goalFrame()
  if G.goalFrame then return G.goalFrame end
  local f = CreateFrame("Frame", "UltimateFarmGoalFrame", UIParent, "TooltipBackdropTemplate")
  f:SetSize(280, 108)
  f:SetPoint("CENTER", UIParent, "CENTER", 0, 140)
  f:SetFrameStrata("DIALOG")
  f:EnableMouse(true)
  f.text = f:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
  f.text:SetPoint("TOP", f, "TOP", 0, -16)
  f.text:SetText(L.FARM_GOAL_PROMPT)
  f.money = CreateFrame("Frame", "UltimateFarmGoalMoney", f, "MoneyInputFrameTemplate")
  f.money:SetPoint("TOP", f.text, "BOTTOM", 12, -12)
  local function accept()
    G.AcceptGoal(MoneyInputFrame_GetCopper and ns.Safe.read(MoneyInputFrame_GetCopper, f.money))
    f:Hide()
  end
  f.ok = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
  f.ok:SetSize(110, 22)
  f.ok:SetPoint("BOTTOMRIGHT", f, "BOTTOM", -4, 14)
  f.ok:SetText(ACCEPT or "Accept")
  f.ok:SetScript("OnClick", accept)
  f.cancel = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
  f.cancel:SetSize(110, 22)
  f.cancel:SetPoint("BOTTOMLEFT", f, "BOTTOM", 4, 14)
  f.cancel:SetText(CANCEL or "Cancel")
  f.cancel:SetScript("OnClick", function() f:Hide() end)
  for _, key in ipairs({ "gold", "silver", "copper" }) do
    local box = f.money[key]
    if box and box.HookScript then box:HookScript("OnEnterPressed", accept) end
  end
  if type(UISpecialFrames) == "table" then table.insert(UISpecialFrames, "UltimateFarmGoalFrame") end
  f:Hide()
  G.goalFrame = f
  return f
end

function G.SetGoal()
  local f = goalFrame()
  if MoneyInputFrame_ResetMoney then pcall(MoneyInputFrame_ResetMoney, f.money) end
  f:Show()
end

function G.RenderPanel()
  local panel = G.panel
  if not panel then return end
  if not active() or not G.scores then panel:Hide(); return end
  local lines = panelLines()
  local gl = goalLine()
  if gl then lines[#lines + 1] = gl end
  local width = 0
  for i, fs in ipairs(panel.lines) do
    fs:SetText(lines[i] or "")
    fs:SetShown(lines[i] ~= nil)
    local w = lines[i] and fs.GetStringWidth and fs:GetStringWidth()
    if type(w) == "number" and w > width then width = w end
  end
  panel:SetSize(math.max(width, 160) + 20, 14 + 16 + (#lines - 1) * 14)
  panel:Show()
end

local function buildPanel(parent)
  local f = CreateFrame("Frame", "UltimateFarmPanel", parent, "TooltipBackdropTemplate")
  f:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", 8, 8)
  local level = parent.GetFrameLevel and parent:GetFrameLevel()
  if type(level) == "number" then f:SetFrameLevel(level + 100) end
  f:EnableMouse(true)
  f.lines = {}
  for i = 1, PANEL_LINES + 1 do -- the last for the gold goal
    local fs = f:CreateFontString(nil, "OVERLAY", i == 1 and "GameFontNormal" or "GameFontHighlightSmall")
    fs:SetJustifyH("LEFT")
    fs:SetPoint("TOPLEFT", f, "TOPLEFT", 10, i == 1 and -8 or (-10 - 16 - (i - 2) * 14))
    f.lines[i] = fs
  end
  f:SetScript("OnMouseUp", function(self, button)
    if button == "RightButton" then G.ShowMenu(self) end
  end)
  f:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:SetText(L.FARM_PANEL_HINT, 1, 1, 1)
    GameTooltip:Show()
  end)
  f:SetScript("OnLeave", function() GameTooltip:Hide() end)
  f:Hide()
  return f
end

function G.ShowMenu(owner)
  ns.Menu.Show(owner, {
    title = L.MODULE_FARMING,
    items = function(root)
      root:CreateCheckbox(L.FARM_MAP_TOGGLE, function() return o().showOnMap and true or false end,
        function() ns.Menu.Set("farming.showOnMap", not o().showOnMap) end)
      root:CreateCheckbox(L.FARM_MODE, function() return ns.FarmTargeting.Active() end,
        function() ns.FarmTargeting.SetMode(not ns.FarmTargeting.Active()) end)
      root:CreateDivider()
      for _, l in ipairs(G.LENSES) do
        root:CreateRadio(L["FARM_LENS_" .. l], function() return lens() == l end,
          function() ns.Menu.Set("farming.lens", l) end, l)
      end
      root:CreateDivider()
      for _, v in ipairs(FM.VIEWS) do
        root:CreateRadio(L["FARM_VIEW_" .. v], function() return view() == v end,
          function() ns.Menu.Set("farming.view", v) end, v)
      end
      root:CreateDivider()
      root:CreateButton(L.FARM_GOAL_SET, G.SetGoal)
      if goal() then
        root:CreateButton(L.FARM_GOAL_CLEAR, function()
          UltimateCharDB.farmGoal = nil
          G.RenderPanel()
        end)
      end
    end,
    hide = { label = L.FARM_MENU_HIDE, fn = function()
      ns.Menu.Set("farming.showOnMap", false)
      ns:Print(L.FARM_HIDDEN)
    end },
  })
end

------------------------------------------------------------------------------
-- Zone shading (continent maps)
------------------------------------------------------------------------------
local function canvasSize()
  local c = G.canvas
  local w, h = c.GetWidth and c:GetWidth(), c.GetHeight and c:GetHeight()
  return type(w) == "number" and w or 0, type(h) == "number" and h or 0
end

-- A point inside the zone, on the continent map (0-1), or nil.
local function spotOn(mapID, childID)
  local l, r, t, b = C_Map.GetMapRectOnMap(childID, mapID)
  if not (l and r and t and b) then return nil end
  for _, p in ipairs(PROBES) do
    local x, y = l + (r - l) * p[1], t + (b - t) * p[2]
    local info = ns.Safe.read(C_Map.GetMapInfoAtPosition, mapID, x, y)
    if info and info.mapID == childID then return x, y end
  end
end

-- The game's own zone highlight (what it shows under the mouse), placed like
-- MapHighlightPinMixin:Refresh does, tinted.
local function shade(i, mapID, x, y, color)
  local ok, fileDataID, atlasID, tpx, tpy, tx, ty, sx, sy = pcall(C_Map.GetMapHighlightInfoAtPosition, mapID, x, y)
  if not ok then return false end
  local tex = G.highlights[i]
  if not tex then
    tex = G.overlay:CreateTexture(nil, "ARTWORK")
    tex:SetBlendMode("ADD")
    G.highlights[i] = tex
  end
  local w, h = canvasSize()
  tex:ClearAllPoints()
  tex:SetTexCoord(0, tpx or 1, 0, tpy or 1)
  if atlasID then
    tex:SetAtlas(atlasID, true, "TRILINEAR")
    tex:SetPoint("CENTER", G.overlay, "CENTER", ((sx + 0.5 * tx) - 0.5) * w, -((sy + 0.5 * ty) - 0.5) * h)
  elseif fileDataID and fileDataID > 0 and tx and tx > 0 and ty and ty > 0 then
    tex:SetTexture(fileDataID, nil, nil, "TRILINEAR")
    tex:SetSize(tx * w, ty * h)
    tex:SetPoint("TOPLEFT", G.overlay, "TOPLEFT", sx * w, -sy * h)
  else
    tex:Hide()
    return false
  end
  tex:SetVertexColor(color[1], color[2], color[3])
  tex:SetAlpha(SHADE_ALPHA)
  tex:Show()
  return true
end

local function label(i, x, y, grade)
  local fs = G.labels[i]
  if not fs then
    fs = G.overlay:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmallOutline")
    G.labels[i] = fs
  end
  local w, h = canvasSize()
  fs:ClearAllPoints()
  fs:SetPoint("CENTER", G.overlay, "TOPLEFT", x * w, -y * h)
  fs:SetText(gradeText(grade))
  fs:Show()
end

local function shadeContinent(mapID)
  local n = 0
  for _, child in ipairs(ns.Safe.read(C_Map.GetMapChildrenInfo, mapID, mapTypes().Zone) or {}) do
    local z = G.inView[child.mapID]
    if z and z.grade then
      local x, y = spotOn(mapID, child.mapID)
      if x then
        n = n + 1
        if shade(n, mapID, x, y, G.COLORS[z.grade]) then label(n, x, y, z.grade) else n = n - 1 end
      end
    end
  end
end

------------------------------------------------------------------------------
-- Node pins (zone maps)
------------------------------------------------------------------------------
local function pinEnter(self)
  local e = self.entry
  GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
  GameTooltip:SetText(self.node, 1, 1, 1)
  local node = ns.GatherNodes[self.node]
  if node.skill then
    GameTooltip:AddLine(string.format(L.FARM_SKILL, L["PROF_" .. node.prof], node.skill), 1, 0.82, 0)
  else
    GameTooltip:AddLine(L.FARM_SKILL_UNKNOWN, 0.5, 0.5, 0.5)
  end
  if e and e.price then
    GameTooltip:AddLine(money(e.price) .. (e.source == "vendor" and (" (" .. L.FARM_VENDOR .. ")") or ""), 1, 1, 1)
  end
  GameTooltip:Show()
end

local function pinLeave() GameTooltip:Hide() end

local function pin(i)
  local p = G.pins[i]
  if not p then
    p = CreateFrame("Button", nil, G.pinLayer)
    p:SetSize(PIN_SIZE, PIN_SIZE)
    p.icon = p:CreateTexture(nil, "ARTWORK")
    p.icon:SetAllPoints(p)
    if p.SetMouseClickEnabled then p:SetMouseClickEnabled(false) end -- clicks reach the map
    p:SetScript("OnEnter", pinEnter)
    p:SetScript("OnLeave", pinLeave)
    G.pins[i] = p
  end
  return p
end

local function pinZone(mapID)
  if not o().showPins or lens() ~= "gathering" then return end
  local z = G.byMap[mapID]
  local entries = {}
  for _, e in ipairs(z and z.entries or {}) do entries[e.name] = e end
  local w, h = canvasSize()
  local n = 0
  for _, s in ipairs(FS.Spawns(mapID)) do
    local e = entries[s.name]
    if e then
      n = n + 1
      local p = pin(n)
      p.node, p.entry = s.name, e
      p.icon:SetTexture(ICONS[e.prof])
      p:ClearAllPoints()
      p:SetPoint("CENTER", G.overlay, "TOPLEFT", s.x * w, -s.y * h)
      p:Show()
    end
  end
end

------------------------------------------------------------------------------
-- Mob areas (zone maps, Mobs lens): each mob's spawn points grouped into areas (FM.Clusters), each
-- drawn once as a soft fill with an outline, the way the game marks quest areas, in the color of
-- the mob's rating (G.MobGrade), the same one the zone's own rating comes from.
-- The areas take no mouse at all, so the map pans and clicks through them as if they weren't
-- there: the one under the cursor is found from where the cursor is (G.UpdateHover) and named in
-- a tooltip. Hovering an area names the mob; the map still
-- takes clicks through it.
------------------------------------------------------------------------------
local function areaEnter(self)
  local e = self.entry
  self.ring:SetAlpha(1)
  GameTooltip:SetOwner(G.pinLayer, "ANCHOR_CURSOR_RIGHT")
  local c = ns.UI.DifficultyColor and ns.UI.DifficultyColor(e.maxLevel) or { r = 1, g = 1, b = 1 }
  local levels = e.minLevel == e.maxLevel and tostring(e.minLevel) or (e.minLevel .. "-" .. e.maxLevel)
  GameTooltip:SetText(string.format("%s (%s)", e.name or "?", levels), c.r, c.g, c.b)
  GameTooltip:AddLine(string.format(L.FARM_LIVE_HERE, e.count), 1, 1, 1)
  ns.FarmTargeting.AddTo(GameTooltip, e.npcID)
  GameTooltip:Show()
end

local function areaLeave(self)
  self.ring:SetAlpha(RING_ALPHA)
  local owner = GameTooltip.GetOwner and GameTooltip:GetOwner()
  if owner == nil or owner == G.pinLayer then GameTooltip:Hide() end
end

local function areaFrame(i)
  local a = G.areas[i]
  if not a then
    a = CreateFrame("Frame", nil, G.pinLayer)
    a:EnableMouse(false)
    a.fill = a:CreateTexture(nil, "BORDER")
    a.fill:SetAllPoints(a)
    a.fill:SetTexture(AREA_FILL)
    a.ring = a:CreateTexture(nil, "ARTWORK")
    a.ring:SetAllPoints(a)
    a.ring:SetTexture(AREA_RING)
    G.areas[i] = a
  end
  return a
end

-- A mob's rating: by its gold per kill among the mobs around your level, or (no value known) by
-- how many live here among the zone's mobs, at most fair (as zones are rated, FM.MobZones).
function G.MobGrade(e, yard, counts)
  if e.price then return FM.RankGrade(e.price, yard) or "fair" end
  local g = FM.RankGrade(e.count, counts) or "fair"
  if g == "excellent" or g == "good" then g = "fair" end
  return g
end

-- Areas per mob on a map, worked out once (until the scores change).
local areaCache = {}
local function areasOf(mapID, npcID)
  local key = mapID * 1000000 + npcID
  if not areaCache[key] then areaCache[key] = FM.Clusters(FS.MobPoints(mapID, npcID), AREA_CELL) end
  return areaCache[key]
end
G.ClearAreas = function() areaCache = {} end

local function mobAreas(mapID)
  local z = G.byMap[mapID]
  if not z then return end
  local counts = {}
  for _, e in ipairs(z.entries) do counts[#counts + 1] = e.count end
  table.sort(counts)
  local yard = ns.FarmTargeting.Yardstick()
  local w, h = canvasSize()
  local n = 0
  -- Least valuable first, so the best mob's areas are drawn on top.
  local last = math.min(#z.entries, AREA_MOBS)
  for i = last, 1, -1 do
    local e = z.entries[i]
    local grade = G.MobGrade(e, yard, counts)
    local c = G.COLORS[grade]
    for _, area in ipairs(areasOf(mapID, e.npcID)) do
      n = n + 1
      local a = areaFrame(n)
      a.entry, a.grade = e, grade
      a.cx, a.cy = area.x, area.y
      a.rx, a.ry = math.max(5 / math.max(w, 1), area.rx), math.max(5 / math.max(h, 1), area.ry)
      a:SetSize(math.max(10, area.rx * 2 * w), math.max(10, area.ry * 2 * h))
      a.fill:SetVertexColor(c[1], c[2], c[3])
      a.fill:SetAlpha(FILL_ALPHA)
      a.ring:SetVertexColor(c[1], c[2], c[3])
      a.ring:SetAlpha(RING_ALPHA)
      a:ClearAllPoints()
      a:SetPoint("CENTER", G.overlay, "TOPLEFT", area.x * w, -area.y * h)
      a:Show()
    end
  end
end

------------------------------------------------------------------------------
-- The map button (top right of the map, styled like the minimap's tracking button):
-- left-click turns gold farming on or off, right-click opens its menu (with Settings).
------------------------------------------------------------------------------
function G.BuildButton(parent)
  local b = CreateFrame("Button", "UltimateFarmMapButton", parent)
  b:SetSize(32, 32)
  b:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -6, -6)
  local level = parent.GetFrameLevel and parent:GetFrameLevel()
  if type(level) == "number" then b:SetFrameLevel(level + 110) end
  b.bg = b:CreateTexture(nil, "BACKGROUND")
  b.bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
  b.bg:SetSize(25, 25)
  b.bg:SetPoint("CENTER", b, "CENTER", 0, 0)
  b.icon = b:CreateTexture(nil, "ARTWORK")
  b.icon:SetTexture("Interface\\Icons\\INV_Misc_Coin_02")
  b.icon:SetSize(20, 20)
  b.icon:SetPoint("CENTER", b, "CENTER", 0, 0)
  b.border = b:CreateTexture(nil, "OVERLAY")
  b.border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
  b.border:SetSize(54, 54)
  b.border:SetPoint("TOPLEFT", b, "TOPLEFT", 0, 0)
  b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
  b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  b:SetScript("OnClick", function(self, button)
    if button == "RightButton" then
      G.ShowMenu(self)
    else
      ns.Menu.Set("farming.showOnMap", not o().showOnMap)
    end
  end)
  b:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:SetText(L.MODULE_FARMING, 1, 1, 1)
    GameTooltip:AddLine(o().showOnMap and L.FARM_BUTTON_ON or L.FARM_BUTTON_OFF, 1, 0.82, 0)
    GameTooltip:AddLine(L.FARM_BUTTON_HINT, 0.5, 0.5, 0.5)
    GameTooltip:Show()
  end)
  b:SetScript("OnLeave", function() GameTooltip:Hide() end)
  return b
end

function G.UpdateButton()
  local b = G.button
  if not b then return end
  b:SetShown(ns.Modules:IsActive("farming"))
  b.icon:SetDesaturated(not o().showOnMap)
end

------------------------------------------------------------------------------
-- Refresh
------------------------------------------------------------------------------
-- The topmost area shown under the map point x, y (0-1); areas drawn later are on top. The soft
-- fill fades toward its edge, so only the inner HIT share of it counts.
local HIT = 0.85
local function areaAt(x, y)
  for i = #G.areas, 1, -1 do
    local a = G.areas[i]
    if a:IsShown() and a.cx then
      local dx, dy = (x - a.cx) / (a.rx * HIT), (y - a.cy) / (a.ry * HIT)
      if dx * dx + dy * dy <= 1 then return a end
    end
  end
end

local function setHoverArea(a)
  if a == G.hoverArea then return end
  if G.hoverArea then areaLeave(G.hoverArea) end
  G.hoverArea = a
  if a then areaEnter(a) end
end

local function clear()
  for _, t in ipairs(G.highlights) do t:Hide() end
  for _, t in ipairs(G.labels) do t:Hide() end
  for _, p in ipairs(G.pins) do p:Hide() end
  for _, a in ipairs(G.areas) do a:Hide() end
  setHoverArea(nil)
end

-- OpenMap draws its stitched world over the map canvas, up to OpenMapAPI.ArtTopLevel(); frames
-- under that level don't show. Keep our two layers above it (a frame level on the map can't change
-- in combat: done on the next refresh then).
function G.LiftOverOpenMap()
  local api = _G.OpenMapAPI
  local top = type(api) == "table" and type(api.ArtTopLevel) == "function" and ns.Safe.read(api.ArtTopLevel)
  if type(top) ~= "number" or ns.Safe.read(InCombatLockdown) then return end
  if (G.overlay:GetFrameLevel() or 0) <= top then G.overlay:SetFrameLevel(top + 1) end
  if (G.pinLayer:GetFrameLevel() or 0) <= top + 1 then G.pinLayer:SetFrameLevel(top + 2) end
end

-- Redraws only when what's drawn would change: another map, a new score (G.Invalidate), another
-- size, lens or view. Panning OpenMap's stitched map, for one, calls this many times a second.
function G.Refresh()
  if not G.attached then return end
  G.LiftOverOpenMap()
  G.UpdateButton()
  if not active() or not WorldMapFrame:IsShown() then
    clear()
    G.drawn = nil
    if G.panel then G.panel:Hide() end
    return
  end
  local mapID = WorldMapFrame:GetMapID()
  local w, h = canvasSize()
  local sig = table.concat({ tostring(mapID), G.version, w, h, lens(), view() }, "|")
  if sig == G.drawn and not G.dirty then return end
  G.drawn = sig
  clear()
  G.hover = nil
  G.Score()
  local info = mapID and ns.Safe.read(C_Map.GetMapInfo, mapID)
  G.mapID, G.mapType = mapID, info and info.mapType
  if G.mapType == mapTypes().Continent then
    shadeContinent(mapID)
  elseif G.mapType == mapTypes().Zone then
    if lens() == "mobs" then mobAreas(mapID) else pinZone(mapID) end
  end
  G.RenderPanel()
end

-- The zone under the cursor on a continent map, detailed in the panel; on a zone map, the mob
-- area under it, named in a tooltip.
function G.UpdateHover()
  if not G.attached or not active() or not G.scores then return end
  local focus = WorldMapFrame.IsCanvasMouseFocus and WorldMapFrame:IsCanvasMouseFocus()
  if G.mapType == mapTypes().Zone then
    local a
    if focus ~= false then
      local x, y = WorldMapFrame:GetNormalizedCursorPosition()
      if x and y then a = areaAt(x, y) end
    end
    setHoverArea(a)
    return
  end
  if G.mapType ~= mapTypes().Continent then return end
  local hover
  if focus ~= false then
    local x, y = WorldMapFrame:GetNormalizedCursorPosition()
    local info = x and y and ns.Safe.read(C_Map.GetMapInfoAtPosition, G.mapID, x, y)
    if info and G.byMap[info.mapID] then hover = info.mapID end
  end
  if hover ~= G.hover then
    G.hover = hover
    G.RenderPanel()
  end
end

function G.Attach()
  if G.attached or type(WorldMapFrame) ~= "table" or not WorldMapFrame.GetCanvas then return end
  local canvas = WorldMapFrame:GetCanvas()
  if not canvas then return end
  G.attached, G.canvas = true, canvas
  -- Two layers on the map canvas, at the map's own pin levels: the zone tint where the game draws
  -- its hover highlight (above the map art, under the pins), and our spots and pins with the
  -- map's area pins. Plain child frames otherwise sit under the map's detail layers.
  local base = canvas.GetFrameLevel and canvas:GetFrameLevel() or 0
  local function levelFor(kind, fallback)
    local mgr = WorldMapFrame.GetPinFrameLevelsManager and WorldMapFrame:GetPinFrameLevelsManager()
    if mgr and mgr.GetValidFrameLevel then
      local ok, level = pcall(mgr.GetValidFrameLevel, mgr, kind)
      if ok and type(level) == "number" then return level end
    end
    return fallback
  end
  local overlay = CreateFrame("Frame", nil, canvas)
  overlay:SetAllPoints(canvas)
  overlay:SetFrameLevel(levelFor("PIN_FRAME_LEVEL_MAP_HIGHLIGHT", base + 20))
  G.overlay = overlay
  local pinLayer = CreateFrame("Frame", nil, canvas)
  pinLayer:SetAllPoints(canvas)
  pinLayer:SetFrameLevel(levelFor("PIN_FRAME_LEVEL_AREA_POI", base + 500))
  G.pinLayer = pinLayer
  local elapsed = 0
  overlay:SetScript("OnUpdate", function(_, dt)
    elapsed = elapsed + (dt or 0)
    if elapsed >= HOVER_EVERY then elapsed = 0; G.UpdateHover() end
  end)
  overlay:SetScript("OnSizeChanged", function() G.Refresh() end)
  G.panel = buildPanel(WorldMapFrame.ScrollContainer or WorldMapFrame)
  G.button = G.BuildButton(WorldMapFrame.ScrollContainer or WorldMapFrame)
  hooksecurefunc(WorldMapFrame, "OnMapChanged", function() G.Refresh() end)
  local api = _G.OpenMapAPI
  if type(api) == "table" and type(api.RegisterCallback) == "function" then
    pcall(api.RegisterCallback, G, "OpenMap_StitchedChanged", function() G.Refresh() end)
    pcall(api.RegisterCallback, G, "OpenMap_ViewChanged", function() if G.overlay then G.LiftOverOpenMap() end end)
  end
  -- Opening the map takes in item prices that arrived while it was open before; nothing else.
  WorldMapFrame:HookScript("OnShow", function()
    if FS.itemsWaiting then FS.Bump(true) else G.Refresh() end
  end)
  FS.IsMapOpen = function() return WorldMapFrame:IsShown() and true or false end
  -- Closing the map stops the hover checks, so the area tooltip goes with it (else it stays on
  -- the cursor).
  WorldMapFrame:HookScript("OnHide", function()
    if G.panel then G.panel:Hide() end
    setHoverArea(nil)
  end)
  G.Refresh()
end

------------------------------------------------------------------------------
-- Diagnostics: time spent in the map work, and how the shown zone's mobs rate. In /ult farm and
-- saved (UltimateDB.farmDiag) for a look after a /reload.
------------------------------------------------------------------------------
G.perf = { since = GetTime() }
local clock = debugprofilestop or function() return 0 end
local function timed(name, fn)
  return function(...)
    local t = clock()
    local a, b, c = fn(...)
    local p = G.perf[name] or { n = 0, ms = 0, max = 0 }
    local d = clock() - t
    p.n, p.ms = p.n + 1, p.ms + d
    if d > p.max then p.max = d end
    G.perf[name] = p
    return a, b, c
  end
end
G.Refresh = timed("refresh", G.Refresh)
G.Score = timed("score", G.Score)
G.UpdateHover = timed("hover", G.UpdateHover)
G.Timed = timed

function G.Diagnose()
  local d = { at = time(), level = ns.Safe.read(UnitLevel, "player"), mapID = G.mapID, generation = FS.generation,
    pendingItems = FS.PendingItems(), sellPrices = 0, perf = {}, grades = {} }
  for _ in pairs(ns.global and ns.global.farmSellPrices or {}) do d.sellPrices = d.sellPrices + 1 end
  local yard = ns.FarmTargeting.Yardstick() or {}
  d.yardstick = { n = #yard, q1 = yard[math.ceil(#yard * 0.25)], median = yard[math.ceil(#yard * 0.5)],
    q3 = yard[math.ceil(#yard * 0.75)], max = yard[#yard] }
  local z = G.mapID and G.byMap and G.byMap[G.mapID]
  if z then
    local counts = {}
    for _, e in ipairs(z.entries) do counts[#counts + 1] = e.count end
    table.sort(counts)
    for i, e in ipairs(z.entries) do
      if i > 12 then break end
      d.grades[#d.grades + 1] = { name = e.name, perKill = e.price, count = e.count,
        grade = G.MobGrade(e, yard, counts) }
    end
  end
  local secs = GetTime() - G.perf.since
  for name, p in pairs(G.perf) do
    if type(p) == "table" then
      d.perf[name] = { n = p.n, ms = math.floor(p.ms + 0.5), max = math.floor(p.max * 10 + 0.5) / 10,
        perSec = math.floor(p.n / math.max(1, secs) * 10 + 0.5) / 10 }
    end
  end
  d.seconds = math.floor(secs)
  if ns.global then ns.global.farmDiag = d end
  return d
end

-- /ult farm: what Gold Farming reads, to check it in game.
function G.Report()
  local yn = function(v) return v and L.FARM_YES or L.FARM_NO end
  local st = FS.Status()
  ns:Print(L.FARM_REPORT_TITLE)
  ns:Print(string.format(L.FARM_REPORT_SOURCES, st.questie or L.FARM_NONE, st.questieDB or L.FARM_NONE,
    yn(st.gathermate), yn(st.auctionator)))
  local fd = FS.Forever()
  local nGold, nDrops = 0, 0
  for _ in pairs(fd and fd.gold or {}) do nGold = nGold + 1 end
  for _ in pairs(fd and fd.drops or {}) do nDrops = nDrops + 1 end
  ns:Print(string.format(L.FARM_REPORT_FOREVER, st.foreverDB or L.FARM_NONE, nGold, nDrops))
  local done, total = FS.PrefetchProgress()
  if done then ns:Print(string.format(L.FARM_REPORT_FETCHING, done, total)) end
  local skills = FS.Skills()
  local parts = {}
  for _, prof in ipairs({ "herbalism", "mining", "skinning", "fishing" }) do
    if skills[prof] then parts[#parts + 1] = L["PROF_" .. prof] .. " " .. skills[prof] end
  end
  ns:Print(string.format(L.FARM_REPORT_SKILLS, #parts > 0 and table.concat(parts, ", ") or L.FARM_NONE))
  local zones, source = FS.Zones()
  local nodes, nzones, copper, peace = 0, 0, 0, 0
  for _, counts in pairs(zones) do
    nzones = nzones + 1
    for name, n in pairs(counts) do
      nodes = nodes + n
      if name == "Copper Vein" then copper = copper + n end
      if name == "Peacebloom" then peace = peace + n end
    end
  end
  ns:Print(string.format(L.FARM_REPORT_NODES, nodes, nzones, source or L.FARM_NONE, copper, peace))
  local function price(id)
    local p, src = FS.Price(id)
    return p and (money(p) .. " (" .. src .. ")") or L.FARM_NONE
  end
  ns:Print(string.format(L.FARM_REPORT_PRICES, price(2770), price(2447)))
  local mobs, kills, coin, drops, skins = 0, 0, 0, 0, 0
  for _, s in pairs(ns.KillLog.Stats()) do
    mobs, kills, coin = mobs + 1, kills + (s.kills or 0), coin + (s.copper or 0)
    for _, q in pairs(s.items or {}) do drops = drops + q end
    skins = skins + (s.skinned or 0)
  end
  ns:Print(string.format(L.FARM_REPORT_KILLS, mobs, kills, money(coin), drops, skins, ns.KillLog.Pace().n or 0))
  local restricted = C_CombatLog and C_CombatLog.IsCombatLogRestricted and ns.Safe.read(C_CombatLog.IsCombatLogRestricted)
  ns:Print(string.format(L.FARM_REPORT_LOG, restricted and L.FARM_CLOSED or L.FARM_OPEN))
  G.Invalidate()
  G.Score()
  local graded, best = 0, {}
  for _, z in ipairs(G.scores) do
    if z.grade then
      graded = graded + 1
      if #best < 3 then best[#best + 1] = mapName(z.mapID) .. " (" .. L["FARM_GRADE_" .. z.grade] .. ")" end
    end
  end
  ns:Print(string.format(L.FARM_REPORT_GRADED, graded, #best > 0 and table.concat(best, ", ") or L.FARM_NONE))
  local d = G.Diagnose()
  local y = d.yardstick
  ns:Print(string.format("  Rating yardstick: %d mobs, quartiles %s / %s / %s, max %s; items waiting %d, vendor prices kept %d",
    y.n, tostring(y.q1 and math.floor(y.q1)), tostring(y.median and math.floor(y.median)),
    tostring(y.q3 and math.floor(y.q3)), tostring(y.max and math.floor(y.max)), d.pendingItems, d.sellPrices))
  local tally = {}
  for _, g in ipairs(d.grades) do tally[g.grade] = (tally[g.grade] or 0) + 1 end
  ns:Print(string.format("  This map's mobs: %d excellent, %d good, %d fair, %d poor", tally.excellent or 0,
    tally.good or 0, tally.fair or 0, tally.poor or 0))
  for name, p in pairs(d.perf) do
    ns:Print(string.format("  %s: %d calls (%.1f/s), %d ms total, %.1f ms max", name, p.n, p.perSec, p.ms, p.max))
  end
end

-- The world map's own filter menu (the magnifying glass at its top).
local function installMapMenu()
  local menu = _G.Menu
  if G.menuInstalled or type(menu) ~= "table" or type(menu.ModifyMenu) ~= "function" then return end
  G.menuInstalled = true
  menu.ModifyMenu("MENU_WORLD_MAP_TRACKING", function(_, root)
    if not ns.Modules:IsActive("farming") then return end
    root:CreateDivider()
    root:CreateTitle(ADDON)
    root:CreateCheckbox(L.FARM_MAP_TOGGLE, function() return o().showOnMap and true or false end,
      function() ns.Menu.Set("farming.showOnMap", not o().showOnMap) end)
  end)
end

-- A mob's tooltip: what killing it has been worth to you.
local function onUnitTooltip(tooltip, data)
  if not ns.Modules:IsActive("farming") or o().unitTooltip == false then return end
  if type(tooltip) ~= "table" or type(tooltip.AddLine) ~= "function" then return end
  local guid = data and data.guid
  if ns.Safe.isSecret(guid) then return end
  local npcID = ns.Units.npcIdFromGuid(guid)
  if not npcID then return end
  if not ns.FarmTargeting.Value(npcID) then
    -- Not rated yet: say so only for mobs worth farming (hostile, non-elite, around your level).
    if type(tooltip.GetUnit) ~= "function" then return end
    local ok, _, unit = pcall(tooltip.GetUnit, tooltip)
    if not ok or type(unit) ~= "string" or ns.Safe.isSecret(unit) then return end
    local m = ns.Nameplates:Snapshot(unit)
    if not m or not ns.FarmTargeting.Farmable(m, ns.Safe.read(UnitLevel, "player") or 1) then return end
  end
  ns.FarmTargeting.AddTo(tooltip, npcID)
end

local tooltipHooked = false
local function installTooltip()
  if tooltipHooked then return end
  local tdp = TooltipDataProcessor
  local kind = Enum and Enum.TooltipDataType and Enum.TooltipDataType.Unit
  if type(tdp) ~= "table" or type(tdp.AddTooltipPostCall) ~= "function" or not kind then return end
  tooltipHooked = true
  tdp.AddTooltipPostCall(kind, onUnitTooltip)
end

local pricesHooked = false
G.def = ns.Modules:Register({
  key = "farming",
  name = L.MODULE_FARMING,
  description = L.MODULE_FARMING_DESC,
  defaults = { showOnMap = true, showPins = true, recordKills = true, unitTooltip = true, includeMobs = true, view = "best", lens = "mobs", targetMode = false },
  OnEnable = function()
    ns.KillLog.Start()
    ns.FarmTargeting.Apply()
    FS.Prepare()
    installMapMenu()
    installTooltip()
    if not pricesHooked then
      pricesHooked = true
      FS.Watch()
    end
    ns:On("SKILL_LINES_CHANGED", G, function() FS.Bump() end)
    ns:On("ULT_FARM_DATA", G, function()
      G.Invalidate()
      if G.attached and WorldMapFrame:IsShown() then G.Refresh() end
    end)
    ns:On("PLAYER_MONEY", G, function() G.CheckGoal() end)
    ns:On("ULT_SETTING_CHANGED", G, function(_, path)
      if path == "farming.targetMode" then ns.FarmTargeting.Apply() end
      if path and path:find("^farming") then G.Invalidate(); G.Refresh() end
    end)
    ns:On("ADDON_LOADED", G, function(_, name) if name == "Blizzard_WorldMap" then G.Attach() end end)
    G.Attach()
    G.Refresh()
  end,
  OnDisable = function()
    ns.KillLog.Stop()
    ns.Targeting:UnregisterProvider("farm")
    ns:OffAll(G)
    G.Refresh()
    G.UpdateButton()
  end,
})

function G.def.BuildSettings(ctx)
  local s = FS.Status()
  local parts = {}
  if s.questie then parts[#parts + 1] = string.format(L.FARM_SRC_QUESTIE, s.questie) end
  if s.gathermate then parts[#parts + 1] = L.FARM_SRC_GATHERMATE end
  if s.foreverDB then parts[#parts + 1] = string.format(L.FARM_SRC_FOREVERDB, s.foreverDB) end
  parts[#parts + 1] = s.auctionator and L.FARM_SRC_AUCTIONATOR or L.FARM_SRC_VENDOR
  ctx:Header(string.format(L.FARM_SOURCES, table.concat(parts, ", ")))
  ctx:Checkbox("farming.showOnMap", L.FARM_SHOW_MAP, L.FARM_SHOW_MAP_TIP)
  ctx:Checkbox("farming.showPins", L.FARM_SHOW_PINS, L.FARM_SHOW_PINS_TIP)
  local views = {}
  for _, v in ipairs(FM.VIEWS) do views[#views + 1] = { value = v, label = L["FARM_VIEW_" .. v] } end
  ctx:Dropdown("farming.view", L.FARM_VIEW, views, L.FARM_VIEW_TIP)
  local lenses = {}
  for _, l in ipairs(G.LENSES) do lenses[#lenses + 1] = { value = l, label = L["FARM_LENS_" .. l] } end
  ctx:Dropdown("farming.lens", L.FARM_LENS, lenses, L.FARM_LENS_TIP)
  ctx:Checkbox("farming.targetMode", L.FARM_MODE, L.FARM_MODE_TIP)
  ctx:Checkbox("farming.recordKills", L.FARM_RECORD, L.FARM_RECORD_TIP)
  ctx:Checkbox("farming.includeMobs", L.FARM_INCLUDE_MOBS, L.FARM_INCLUDE_MOBS_TIP)
  ctx:Checkbox("farming.unitTooltip", L.FARM_UNIT_TOOLTIP, L.FARM_UNIT_TOOLTIP_TIP)
end
