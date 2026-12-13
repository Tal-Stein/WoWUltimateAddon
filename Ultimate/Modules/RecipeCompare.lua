local ADDON, ns = ...
local L = ns.L

-- Recipe Compare: hovering a recipe for gear (at a vendor, in your bags, in the crafting window)
-- says "Hold Shift to compare"; holding Shift shows the game's own comparison of the gear it makes
-- against what you wear in that slot, beside the recipe's tooltip (which already shows the gear
-- itself). Gear in the crafting window is compared in place, since its tooltip is the item's.
-- What a recipe item makes comes from ForeverDB (ns.Recipes, via FarmSources' kept copy).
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

-- A tooltip from the game's shopping template (the one its comparisons use).
local function newTooltip(name)
  local ok, tip = pcall(CreateFrame, "GameTooltip", name, UIParent, "ShoppingTooltipTemplate")
  if not ok or not tip then tip = CreateFrame("GameTooltip", name, UIParent, "GameTooltipTemplate") end
  if tip.SetFrameStrata then tip:SetFrameStrata("TOOLTIP") end
  return tip
end

-- The game's comparison draws into a tooltip's own pair of comparison tooltips
-- (tooltip.shoppingTooltips) and places them beside an anchor. The recipe's comparison gets its
-- own pair, on a small frame riding on the recipe's tooltip: while you hover, bags refresh the
-- tooltip and run the game's comparison of the recipe itself, which would clear the main pair.
local function holder()
  if RCm.holder then return RCm.holder end
  local h = CreateFrame("Frame", "UltimateRecipeCompareHolder", GameTooltip)
  h:SetSize(1, 1)
  h:SetPoint("TOPLEFT", GameTooltip, "TOPLEFT")
  h.shoppingTooltips = { newTooltip("UltimateRecipeShoppingTooltip1"), newTooltip("UltimateRecipeShoppingTooltip2") }
  RCm.holder = h
  return h
end

local function hideShopping(owner)
  for _, t in ipairs(owner and owner.shoppingTooltips or {}) do
    if t.GetOwner and t:GetOwner() == owner and t.Hide then t:Hide() end
  end
end

function RCm.Hide()
  if RCm.holder then
    for _, t in ipairs(RCm.holder.shoppingTooltips) do t:Hide() end
  end
  if RCm.state and RCm.state.inPlace then hideShopping(RCm.state.tooltip) end
end

local function hyperlink(itemID)
  local link
  if C_Item and C_Item.GetItemInfo then
    local ok, _, l = pcall(C_Item.GetItemInfo, itemID)
    if ok then link = l end
  end
  if type(link) == "string" and not ns.Safe.isSecret(link) and link ~= "" then return link end
  -- Not known to the game yet: ask for it (the tooltip refreshes), comparing by its ID meanwhile.
  if C_Item and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, itemID) end
  return "item:" .. itemID
end

-- Show (Shift held) or put away the comparison for what the shown tooltip is about.
function RCm.Update()
  local s = RCm.state
  if not s or not s.tooltip:IsShown() or not wanted() then RCm.Hide(); return end
  if s.inPlace then
    if type(GameTooltip_ShowCompareItem) == "function" then pcall(GameTooltip_ShowCompareItem, s.tooltip) end
    return
  end
  local item = { hyperlink = hyperlink(s.crafted) }
  local api = C_TooltipComparison
  if type(api) == "table" and type(api.CompareItem) == "function" then
    pcall(api.CompareItem, item, holder(), s.tooltip)
  elseif type(TooltipComparisonManager) == "table" then
    pcall(TooltipComparisonManager.CompareItem, TooltipComparisonManager, item, holder(), s.tooltip)
  end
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
