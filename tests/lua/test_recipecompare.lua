local ns = __ns

local post
TooltipDataProcessor = { AddTooltipPostCall = function(kind, fn) if kind == 0 then post = fn end end }
Enum = Enum or {}
Enum.TooltipDataType = Enum.TooltipDataType or { Item = 0, Unit = 2 }
local shift = false
IsShiftKeyDown = function() return shift end
GetCVarBool = function() return false end
local compared, requests = {}, {}
GameTooltip_ShowCompareItem = function(tt) compared[#compared + 1] = tt end
-- The game's comparison: item, the tooltip whose pair it draws into, what to place them beside.
C_TooltipComparison = { CompareItem = function(item, tooltip, anchor)
  requests[#requests + 1] = { item = item, tooltip = tooltip, anchor = anchor }
  for _, t in ipairs(tooltip.shoppingTooltips) do t:Show() end
end }
local equippable = { [14002] = true, [2851] = true }
C_Item = C_Item or {}
C_Item.IsEquippableItem = function(id) return equippable[id] == true end

GameTooltip = CreateFrame("GameTooltip", "GameTooltip", UIParent)
local lines = {}
function GameTooltip:AddLine(t) lines[#lines + 1] = t end
function GameTooltip:GetOwner() return self.owner end
__boot(nil, {})
local RCm = ns.RecipeCompare
ns.FarmSources.CraftedItem = function(id) return ({ [14001] = 14002 })[id] end

local function hover(itemID, owner)
  lines, compared, requests = {}, {}, {}
  GameTooltip.owner = owner
  GameTooltip.shown = true
  post(GameTooltip, { id = itemID })
end
local function setShift(on)
  shift = on
  __fire("MODIFIER_STATE_CHANGED", on and "LSHIFT" or "LSHIFT", on and 1 or 0)
end

describe("Comparing what a recipe makes", function()
  it("hints at Shift on a recipe for gear", function()
    hover(14001, UIParent)
    assertEq(lines, { ns.L.RECIPE_COMPARE_HINT })
    assertEq(#compared, 0)
  end)
  it("compares the gear it makes with yours beside the recipe while Shift is held", function()
    setShift(true)
    assertEq(#requests, 1)
    local r = requests[1]
    assertTrue(r.item.hyperlink:find("item:14002", 1, true) ~= nil, r.item.hyperlink)
    assertEq(r.anchor, GameTooltip, "beside the recipe's tooltip")
    -- its own pair, so the game comparing the recipe itself (bags do, every moment) can't clear it
    assertEq(#r.tooltip.shoppingTooltips, 2)
    assertTrue(r.tooltip.shoppingTooltips[1] ~= ShoppingTooltip1)
    assertEq(#compared, 0, "the game's own comparison isn't used")
  end)
  it("compares by the gear's full link once the game knows the item", function()
    local link = "|cff1eff00|Hitem:14002::::::::40:::::|h[Brightcloth Gloves]|h|r"
    C_Item.GetItemInfo = function(id) if id == 14002 then return "Brightcloth Gloves", link end end
    requests = {}
    setShift(false); setShift(true)
    assertEq(requests[1].item.hyperlink, link)
    C_Item.GetItemInfo = nil
  end)
  it("doesn't show the gear a second time: the recipe's tooltip already does", function()
    assertNil(RCm.tip)
  end)
  it("puts it away when Shift is let go, and when the tooltip closes", function()
    local pair = requests[1].tooltip.shoppingTooltips
    setShift(false)
    assertFalse(pair[1].shown)
    setShift(true)
    assertTrue(pair[1].shown)
    GameTooltip:GetScript("OnHide")(GameTooltip)
    assertFalse(pair[1].shown)
    setShift(false)
  end)
  it("compares at once when Shift is already down", function()
    shift = true
    hover(14001, UIParent)
    assertEq(lines, {}, "no hint needed")
    assertEq(#requests, 1)
    shift = false
    GameTooltip:GetScript("OnHide")(GameTooltip)
  end)
  it("compares crafting window gear in place", function()
    local craftButton = CreateFrame("Button", "TradeSkillSkillIcon", UIParent)
    hover(2851, craftButton)
    assertEq(lines, { ns.L.RECIPE_COMPARE_HINT })
    setShift(true)
    assertEq(compared, { GameTooltip }, "the game's own comparison of the item shown")
    assertEq(#requests, 0)
    setShift(false)
    GameTooltip:GetScript("OnHide")(GameTooltip)
  end)
  it("leaves other items alone", function()
    hover(2851, UIParent)    -- gear in your bags: the game compares it itself
    assertEq(lines, {})
    hover(2699, UIParent)    -- a recipe for food
    assertEq(lines, {})
  end)
  it("hints only once though the tooltip is filled twice", function()
    hover(14001, UIParent)
    post(GameTooltip, { id = 14001 })
    assertEq(#lines, 1)
    GameTooltip:GetScript("OnHide")(GameTooltip)
  end)
  it("keeps the recipe when the tooltip goes on to show the gear it makes inside it", function()
    hover(14001, UIParent)
    post(GameTooltip, { id = 14002 })
    setShift(true)
    assertTrue(requests[1].item.hyperlink:find("item:14002", 1, true) ~= nil)
    setShift(false)
    GameTooltip:GetScript("OnHide")(GameTooltip)
  end)
  it("can be turned off", function()
    ns.Modules:SetEnabled("recipeCompare", false)
    hover(14001, UIParent)
    assertEq(lines, {})
    ns.Modules:SetEnabled("recipeCompare", true)
    hover(14001, UIParent)
    assertEq(lines, { ns.L.RECIPE_COMPARE_HINT })
    GameTooltip:GetScript("OnHide")(GameTooltip)
  end)
  it("leaves out the hint when asked, still comparing on Shift", function()
    ns.Menu.Set("recipeCompare.hint", false)
    hover(14001, UIParent)
    assertEq(lines, {})
    setShift(true)
    assertEq(#requests, 1)
    setShift(false)
    GameTooltip:GetScript("OnHide")(GameTooltip)
    ns.Menu.Set("recipeCompare.hint", true)
  end)
end)
