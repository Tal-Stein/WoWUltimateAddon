local ns = __ns
__boot(nil, {})
local RC = ns.Recipes

describe("What a recipe makes", function()
  it("is the recipe's name without its kind", function()
    assertEq(RC.CraftedName("Pattern: Brightcloth Gloves"), "Brightcloth Gloves")
    assertEq(RC.CraftedName("Plans: Copper Chain Belt"), "Copper Chain Belt")
    assertEq(RC.CraftedName("Schematic: Goblin Mining Helmet"), "Goblin Mining Helmet")
    assertEq(RC.CraftedName("Recipe: Redridge Goulash"), "Redridge Goulash")
    assertNil(RC.CraftedName("Linen Cloth"), "not a recipe")
  end)

  -- ForeverDB items: [id] = { name, quality, ilvl, reqLevel, class, subclass, ... }
  local items = {
    [14001] = { "Pattern: Brightcloth Gloves", 2, 0, nil, 9, 2 },
    [14002] = { "Brightcloth Gloves", 2, 40, 35, 4, 1 },
    [2699] = { "Recipe: Redridge Goulash", 1, 0, nil, 9, 5 },
    [1082] = { "Redridge Goulash", 1, 0, nil, 0, 0 },          -- food: nothing to wear
    [11150] = { "Formula: Enchant Gloves - Mining", 1, 0, nil, 9, 8 }, -- makes no item
    [7000] = { "Plans: Copper Chain Belt", 1, 0, nil, 9, 4 },
    [2851] = { "Copper Chain Belt", 1, 7, 2, 4, 3 },
    [90000] = { "Copper Chain Belt", 1, 7, 2, 4, 3 },          -- a later copy of the same name
    [7001] = { "Schematic: Iron Strut", 1, 0, nil, 9, 3 },
    [4387] = { "Iron Strut", 1, 0, nil, 7, 1 },                -- a trade good
  }
  local map = RC.Map(items)

  it("maps recipes to the gear they make", function()
    assertEq(map[14001], 14002)
    assertEq(map[7000], 2851, "the first of two items with the name")
  end)
  it("leaves out recipes that make nothing you can wear", function()
    assertNil(map[2699]); assertNil(map[11150]); assertNil(map[7001])
  end)
end)
