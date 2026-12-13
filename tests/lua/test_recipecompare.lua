local ns = __ns

local post
TooltipDataProcessor = { AddTooltipPostCall = function(kind, fn) if kind == 0 then post = fn end end }
Enum = Enum or {}
Enum.TooltipDataType = Enum.TooltipDataType or { Item = 0, Unit = 2 }
local shift = false
IsShiftKeyDown = function() return shift end
GetCVarBool = function() return false end
local compared = {}
GameTooltip_ShowCompareItem = function(tt) compared[#compared + 1] = tt end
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
  lines, compared = {}, {}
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
  it("shows the gear beside the recipe and compares it while Shift is held", function()
    setShift(true)
    local tip = RCm.tip
    assertTrue(tip and tip.shown, "the crafted item's tooltip")
    assertEq(RCm.showing, 14002)
    assertEq(compared, { tip })
    -- the game's comparison draws into the tooltip's own pair (tooltip.shoppingTooltips)
    assertEq(#tip.shoppingTooltips, 2)
    assertTrue(tip.shoppingTooltips[1] ~= tip.shoppingTooltips[2])
  end)
  it("puts it away when Shift is let go, and when the tooltip closes", function()
    setShift(false)
    assertFalse(RCm.tip.shown)
    setShift(true)
    assertTrue(RCm.tip.shown)
    GameTooltip:GetScript("OnHide")(GameTooltip)
    assertFalse(RCm.tip.shown)
    setShift(false)
  end)
  it("compares at once when Shift is already down", function()
    shift = true
    hover(14001, UIParent)
    assertEq(lines, {}, "no hint needed")
    assertTrue(RCm.tip.shown)
    shift = false
    GameTooltip:GetScript("OnHide")(GameTooltip)
  end)
  it("compares crafting window gear in place", function()
    local craftButton = CreateFrame("Button", "TradeSkillSkillIcon", UIParent)
    hover(2851, craftButton)
    assertEq(lines, { ns.L.RECIPE_COMPARE_HINT })
    setShift(true)
    assertEq(compared, { GameTooltip })
    assertFalse(RCm.tip.shown, "the tooltip already shows the item")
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
    assertEq(RCm.showing, 14002)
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
    assertTrue(RCm.tip.shown)
    setShift(false)
    GameTooltip:GetScript("OnHide")(GameTooltip)
    ns.Menu.Set("recipeCompare.hint", true)
  end)
end)
