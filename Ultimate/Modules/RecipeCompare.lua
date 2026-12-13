local ADDON, ns = ...
local L = ns.L

-- Recipe Compare: hovering a recipe for gear (at a vendor, in your bags, in the crafting window)
-- says "Hold Shift to compare"; holding Shift shows the gear it makes beside the tooltip, with the
-- game's own comparison against what you wear in that slot. Gear in the crafting window is
-- compared in place, since its tooltip already shows the item. What a recipe item makes comes from
-- ForeverDB (ns.Recipes, via FarmSources' kept copy).
local RCm = {}
ns.RecipeCompare = RCm

local function o() return ns.db.recipeCompare end
local read = ns.Safe.read

-- Frames whose names start so are the crafting windows (classic and newer).
local CRAFTING = { "^TradeSkill", "^Professions", "^Craft" }

local function inCraftingWindow(frame)
  local depth = 0
  while frame and depth < 8 do
    local name = frame.GetName and frame:GetName()
    if type(name) == "string" then
      for _, pattern in ipairs(CRAFTING) do
        if name:find(pattern) then return true end
      end
    end
    frame = frame.GetParent and frame:GetParent()
    depth = depth + 1
  end
  return false
end

local function wanted()
  if IsModifiedClick and read(IsModifiedClick, "COMPAREITEMS") then return true end
  if IsShiftKeyDown and read(IsShiftKeyDown) then return true end
  return GetCVarBool and read(GetCVarBool, "alwaysCompareItems") and true or false
end

local function equippable(itemID)
  return C_Item and C_Item.IsEquippableItem and read(C_Item.IsEquippableItem, itemID) and true or false
end

-- A tooltip from the game's own template (the shopping one where there is one).
local function newTooltip(name, template)
  local ok, tip = pcall(CreateFrame, "GameTooltip", name, UIParent, template)
  if not ok or not tip then tip = CreateFrame("GameTooltip", name, UIParent, "GameTooltipTemplate") end
  if tip.SetFrameStrata then tip:SetFrameStrata("TOOLTIP") end
  return tip
end

-- The tooltip showing what a recipe makes, beside the recipe's. The game's comparison draws into
-- a tooltip's own pair of comparison tooltips (tooltip.shoppingTooltips, as GameTooltip and
-- ItemRefTooltip have): this one gets its own, so it never takes the game's.
local function craftedTip()
  if RCm.tip then return RCm.tip end
  local tip = newTooltip("UltimateCraftedTooltip", "GameTooltipTemplate")
  tip.shoppingTooltips = {
    newTooltip("UltimateCraftedShoppingTooltip1", "ShoppingTooltipTemplate"),
    newTooltip("UltimateCraftedShoppingTooltip2", "ShoppingTooltipTemplate"),
  }
  RCm.tip = tip
  return tip
end

-- Hides the comparison drawn for owner (the game sets its comparison up afresh each time, so
-- nothing of its own needs resetting).
local function hideShopping(owner)
  for _, t in ipairs(owner and owner.shoppingTooltips or {}) do
    if t.GetOwner and t:GetOwner() == owner and t.Hide then t:Hide() end
  end
end

function RCm.Hide()
  RCm.showing = nil
  if RCm.tip and RCm.tip:IsShown() then
    hideShopping(RCm.tip)
    RCm.tip:Hide()
  end
  if RCm.state and RCm.state.inPlace then hideShopping(RCm.state.tooltip) end
end

-- Show (Shift held) or put away the comparison for what the shown tooltip is about.
function RCm.Update()
  local s = RCm.state
  if not s or not s.tooltip:IsShown() or not wanted() then RCm.Hide(); return end
  if s.inPlace then
    if type(GameTooltip_ShowCompareItem) == "function" then pcall(GameTooltip_ShowCompareItem, s.tooltip) end
    return
  end
  if RCm.showing == s.crafted and RCm.tip and RCm.tip:IsShown() then return end
  local tip = craftedTip()
  tip:SetOwner(s.tooltip, "ANCHOR_NONE")
  tip:ClearAllPoints()
  -- Beside the recipe's tooltip, on the side with room; the game puts its comparison beyond.
  local right = s.tooltip.GetRight and s.tooltip:GetRight()
  local screen = UIParent.GetWidth and UIParent:GetWidth()
  if type(right) == "number" and type(screen) == "number" and right > screen * 0.6 then
    tip:SetPoint("TOPRIGHT", s.tooltip, "TOPLEFT", -2, 0)
  else
    tip:SetPoint("TOPLEFT", s.tooltip, "TOPRIGHT", 2, 0)
  end
  tip:SetItemByID(s.crafted)
  tip:Show()
  RCm.showing = s.crafted
  if type(GameTooltip_ShowCompareItem) == "function" then pcall(GameTooltip_ShowCompareItem, tip) end
end

-- An item tooltip being filled: is it a recipe for gear, or gear in the crafting window?
function RCm.OnItemTooltip(tooltip, data)
  if tooltip ~= GameTooltip or not ns.Modules:IsActive("recipeCompare") then return end
  local id = type(data) == "table" and data.id
  if type(id) ~= "number" or ns.Safe.isSecret(id) then return end
  if RCm.state and RCm.state.tooltip == tooltip and RCm.state.itemID == id and RCm.state.hinted then return end
  local crafted, inPlace = ns.FarmSources.CraftedItem(id), false
  if not crafted and equippable(id) and inCraftingWindow(tooltip.GetOwner and tooltip:GetOwner()) then
    crafted, inPlace = id, true
  end
  if not crafted then
    -- A recipe's tooltip may go on to show the item it makes inside it: still the recipe's.
    if RCm.state and RCm.state.tooltip == tooltip and RCm.state.hinted then return end
    if RCm.state then RCm.Hide(); RCm.state = nil end
    return
  end
  RCm.state = { tooltip = tooltip, itemID = id, crafted = crafted, inPlace = inPlace }
  if wanted() then
    RCm.state.hinted = true
    RCm.Update()
  else
    if o().hint ~= false then tooltip:AddLine(L.RECIPE_COMPARE_HINT, 0.5, 0.5, 0.5) end
    RCm.state.hinted = true
  end
end

local installed = false
local function install()
  if installed then return end
  local tdp = TooltipDataProcessor
  local kind = Enum and Enum.TooltipDataType and Enum.TooltipDataType.Item
  if type(tdp) ~= "table" or type(tdp.AddTooltipPostCall) ~= "function" or not kind or not GameTooltip then return end
  installed = true
  tdp.AddTooltipPostCall(kind, function(tooltip, data) ns.SafeCall(RCm.OnItemTooltip, tooltip, data) end)
  local function done()
    RCm.Hide()
    RCm.state = nil
  end
  GameTooltip:HookScript("OnHide", done)
  if GameTooltip.HasScript and GameTooltip:HasScript("OnTooltipCleared") then
    GameTooltip:HookScript("OnTooltipCleared", function() if RCm.state then RCm.state.hinted = false end end)
  end
end

RCm.def = ns.Modules:Register({
  key = "recipeCompare",
  name = L.MODULE_RECIPES,
  description = L.MODULE_RECIPES_DESC,
  defaults = { hint = true },
  OnEnable = function()
    install()
    ns:On("MODIFIER_STATE_CHANGED", RCm, function() RCm.Update() end)
    ns.FarmSources.Forever() -- what recipes make, read in the background when not kept yet
  end,
  OnDisable = function()
    ns:OffAll(RCm)
    RCm.Hide()
    RCm.state = nil
  end,
})

function RCm.def.BuildSettings(ctx)
  ctx:Checkbox("recipeCompare.hint", L.RECIPE_HINT, L.RECIPE_HINT_TIP)
end
