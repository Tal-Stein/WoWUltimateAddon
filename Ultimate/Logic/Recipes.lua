local ADDON, ns = ...

-- Recipes: which piece of gear a recipe item makes. A recipe's item doesn't say what it makes,
-- but its name does ("Pattern: Brightcloth Gloves" makes Brightcloth Gloves), so recipes are
-- matched by name against the gear in ForeverDB's item list. No game calls here.
local RC = {}
ns.Recipes = RC

RC.RECIPE_CLASS = 9                       -- item class of recipes
RC.GEAR_CLASSES = { [2] = true, [4] = true } -- weapons and armor

-- "Pattern: Brightcloth Gloves" -> "Brightcloth Gloves"; nil when the name has no "Kind: " part.
function RC.CraftedName(name)
  if type(name) ~= "string" then return nil end
  local made = string.match(name, "^[^:]+:%s+(.+)$")
  return made
end

-- items: ForeverDB's { [itemID] = { name, quality, ilvl, reqLevel, class, subclass, ... } }.
-- Returns { [recipeID] = gearItemID } for the recipes that make gear; of several items with the
-- name, the lowest ID (the original; later IDs are copies).
function RC.Map(items)
  local gear = {}
  for id, it in pairs(items or {}) do
    if type(it) == "table" and RC.GEAR_CLASSES[it[5]] and type(it[1]) == "string" then
      local known = gear[it[1]]
      if not known or id < known then gear[it[1]] = id end
    end
  end
  local map = {}
  for id, it in pairs(items or {}) do
    if type(it) == "table" and it[5] == RC.RECIPE_CLASS then
      local made = RC.CraftedName(it[1])
      if made and gear[made] then map[id] = gear[made] end
    end
  end
  return map
end
