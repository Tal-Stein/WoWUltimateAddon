local ns = __ns

-- Questie's Forever database: two Copper Vein object IDs in Elwynn (area 12 -> map 1429), and
-- Peacebloom in Elwynn and Westfall (area 40 -> map 1436).
local OBJECTS = {
  [1731] = { [12] = { { 10, 20 }, { 30, 40 } } },
  [103713] = { [12] = { { 50, 60 } } },
  [1618] = { [12] = { { 1, 2 }, { -1, -1 } }, [40] = { { 5, 5 }, { 6, 6 }, { 7, 7 } } },
}
local IDS = { ["Copper Vein"] = { 1731, 103713 }, ["Peacebloom"] = { 1618 } }
local lookups = 0
LibQuestieDB = {
  RequireContract = function() return true end,
  Object = {
    IdsByName = function(name) lookups = lookups + 1; return IDS[name] end,
    BuildNameIndexAsync = function() __asyncIndex = true end,
    Get = function(id, field) if field == "spawns" then return OBJECTS[id] end end,
  },
}
local NPCS = {
  [116] = { name = "Defias Bandit", minLevel = 10, maxLevel = 11, rank = 0, spawns = { [40] = { { 1, 1 }, { 2, 2 } } } },
  [100] = { name = "Gruff Swiftbite", minLevel = 12, maxLevel = 12, rank = 4, spawns = { [12] = { { 1, 1 } } } },
  [500] = { name = "Ogre", minLevel = 30, maxLevel = 31, rank = 0, spawns = { [40] = { { 3, 3 } } } },
}
NPCS[200] = { name = "Stormwind Guard", minLevel = 55, maxLevel = 55, rank = 0, friendlyToFaction = "A", spawns = { [12] = { { 1, 1 } } } }
NPCS[201] = { name = "Rabbit", minLevel = 1, maxLevel = 1, rank = 0, factionID = 188, spawns = { [12] = { { 1, 1 } } } }
NPCS[202] = { name = "Kobold Vermin", minLevel = 2, maxLevel = 3, rank = 0, spawns = { [12] = { { 1, 1 }, { 2, 2 }, { 3, 3 } } } }
NPCS[203] = { name = "Innkeeper", minLevel = 30, maxLevel = 30, rank = 0, npcFlags = 128, spawns = { [12] = { { 1, 1 } } } }
LibQuestieDB.Npc = {
  Get = function(id, field) local n = NPCS[id]; return n and n[field] end,
  GetAllIds = function() local ids = {} for id in pairs(NPCS) do ids[#ids + 1] = id end table.sort(ids) return ids end,
}
UnitFactionGroup = function() return "Alliance" end
UnitLevel = function() return 10 end
local AREA = { [12] = 1429, [40] = 1436 }
QuestieLoader = { _modules = { ZoneDB = {
  GetUiMapIdByAreaId = function(_, a) return AREA[a] end,
  GetAreaIdByUiMapId = function(_, m) for a, id in pairs(AREA) do if id == m then return a end end end,
} } }
local versions = { Questie = "12.11.1", QuestieDB = "1.1.3", ForeverDB = "2026-11-27" }
local foreverLoads = 0
C_AddOns = {
  GetAddOnMetadata = function(a, k) if k == "Version" then return versions[a] end end,
  IsAddOnLoaded = function(a) return versions[a] ~= nil end,
  LoadAddOn = function(a)
    if a ~= "ForeverDB" then return false end
    foreverLoads = foreverLoads + 1
    ForeverDB = {
      gold = { [116] = { 7, 2, 15, 16 } },
      drop = { [2589] = { 116, 2972, 117, 5 }, [1019] = { 116, 6600 } },
      skin = { [2318] = { 116, 900 } },
      item = { [14001] = { "Pattern: Brightcloth Gloves", 2, 0, nil, 9, 2 },
        [14002] = { "Brightcloth Gloves", 2, 40, 35, 4, 1 } },
    }
    return true
  end,
}
C_SkillInfo = { GetSkillLineInfoByID = function(id)
  if id == 182 then return { skillID = 182, name = "Herbalism", rank = 120 } end
end }
local scans = { [2447] = 15 }
Auctionator = { API = { v1 = {
  GetAuctionPriceByItemID = function(_, id) return scans[id] end,
  GetAuctionAgeByItemID = function(_, id) if scans[id] then return 2 end end,
  RegisterForDBUpdate = function(_, fn) Auctionator.__update = fn end,
} } }
C_Item = { GetItemInfo = function(id)
  if id == 2770 then return "Copper Ore", nil, 1, 1, 1, "Trade Goods", "Metal", 20, "", 0, 5 end
end }

__boot(nil, {})
local FS = ns.FarmSources

describe("Questie's name index", function()
  it("is built a little at a time from login, so the map never hangs building it", function()
    assertTrue(__asyncIndex)
  end)
end)

describe("Your professions", function()
  it("reads gathering skill levels from the game", function()
    assertEq(FS.Skills(), { herbalism = 120 })
  end)
end)

describe("Node counts from Questie's Forever database", function()
  it("doesn't keep an empty result while Questie's data isn't ready", function()
    local saved = IDS
    IDS = {}
    assertEq(FS.Zones(), {})
    assertNil(UltimateDB.farmNodes)
    IDS = saved
  end)
  it("counts every object of a node's name, per map", function()
    local zones = FS.Zones()
    assertEq(zones[1429]["Copper Vein"], 3)
    assertEq(zones[1429]["Peacebloom"], 1)
    assertEq(zones[1436]["Peacebloom"], 3)
  end)
  it("keeps the counts, so the database is read once", function()
    local before = lookups
    FS.Zones()
    assertEq(lookups, before)
    assertEq(UltimateDB.farmNodes.zones[1436]["Peacebloom"], 3)
  end)
  it("reads them again when Questie updates", function()
    local before = lookups
    versions.QuestieDB = "1.1.4"
    FS.Zones()
    assertTrue(lookups > before, "re-read after an update")
  end)
  it("gives a map's node positions for its pins (0-1 coordinates)", function()
    local spawns = FS.Spawns(1436)
    assertEq(#spawns, 3)
    assertEq(spawns[1].name, "Peacebloom")
    assertEq(spawns[1].x, 0.05)
  end)
end)

describe("Node counts from GatherMate2", function()
  it("are used when they cover more nodes than Questie (GatherMate2_Data imported)", function()
    local gm = {
      GetNodesForZone = function(_, mapID, nodeType)
        local t = {}
        if mapID == 1436 and nodeType == "Mining" then for i = 1, 9 do t[i * 100] = 1 end end
        return pairs(t)
      end,
      GetNameForNode = function(_, nodeType, id) if nodeType == "Mining" and id == 1 then return "Copper Vein" end end,
    }
    LibStub = function() return { GetAddon = function(_, name) if name == "GatherMate2" then return gm end end } end
    versions.GatherMate2 = "1.0"
    C_Map = { GetMapChildrenInfo = function() return { { mapID = 1429 }, { mapID = 1436 } } end }
    function gm:DecodeLoc(coord) return coord / 1000, 0.5 end
    local zones, source = FS.Zones()
    assertEq(source, "gathermate")
    assertEq(zones, { [1436] = { ["Copper Vein"] = 9 } })
    local pins = FS.Spawns(1436)
    assertEq(#pins, 9, "pins from the same source")
    assertEq(pins[1].name, "Copper Vein")
    LibStub = nil
    versions.GatherMate2 = nil
    C_Map = nil
  end)
  it("are used only when Questie has fewer", function()
    local gm = {
      GetNodesForZone = function(_, mapID, nodeType)
        local t = {}
        if mapID == 1429 and nodeType == "Mining" then t[12345600] = 1; t[22345600] = 1 end
        return pairs(t)
      end,
      GetNameForNode = function(_, nodeType, id) if nodeType == "Mining" and id == 1 then return "Copper Vein" end end,
    }
    LibStub = function() return { GetAddon = function(_, name) if name == "GatherMate2" then return gm end end } end
    versions.GatherMate2 = "1.0"
    C_Map = { GetMapChildrenInfo = function() return { { mapID = 1429 }, { mapID = 1436 } } end }
    assertEq(FS.Zones()[1429]["Copper Vein"], 3, "Questie's spawn points win")
    local savedIDs, savedCache = IDS, UltimateDB.farmNodes
    IDS, UltimateDB.farmNodes = {}, nil
    assertEq(FS.Zones(), { [1429] = { ["Copper Vein"] = 2 } })
    IDS, UltimateDB.farmNodes = savedIDs, savedCache
    LibStub = nil
    versions.GatherMate2 = nil
    C_Map = nil
  end)
end)

describe("Mobs you've killed", function()
  it("values each recorded mob and counts its spawns per map from Questie", function()
    UltimateDB.farmMobs = {
      [116] = { kills = 8, copper = 400, items = {}, skins = {}, maps = {} },
      [100] = { kills = 8, copper = 4000, items = {}, skins = {}, maps = {} },
      [500] = { kills = 8, copper = 4000, items = {}, skins = {}, maps = {} },
    }
    local mobs = FS.Mobs({})
    assertEq(mobs.zones[1436], { [116] = 2 })
    assertEq(mobs.values[116].perKill, 50)
    assertEq(mobs.names[116], "Defias Bandit")
  end)
  it("leaves out elites and rares, and mobs well above your level", function()
    local mobs = FS.Mobs({})
    assertNil(mobs.zones[1429])
    assertNil(mobs.values[500])
  end)
end)

describe("Which mobs live where", function()
  it("is built from Questie a few at a time, then kept", function()
    assertNil(FS.MobIndex(), "still building")
    __advance(1, true)
    local index, levels = FS.MobIndex()
    assertEq(index[1429][202], 3)
    assertEq(index[1436][116], 2)
    assertEq(levels[202], { 2, 3 })
    assertEq(UltimateDB.farmMobIndex.maps[1429][202], 3)
  end)
  it("leaves out friendly NPCs, critters, townsfolk and elites", function()
    local index = FS.MobIndex()
    assertNil(index[1429][200])
    assertNil(index[1429][201])
    assertNil(index[1429][203])
    assertNil(index[1429][100])
  end)
end)

describe("Where a mob spawns", function()
  it("gives its points on a map, skipping Questie's unplaced ones", function()
    NPCS[116].spawns[40][3] = { -1, -1 }
    assertEq(FS.MobPoints(1436, 116), { { x = 0.01, y = 0.01 }, { x = 0.02, y = 0.02 } })
    NPCS[116].spawns[40][3] = nil
  end)
end)

describe("ForeverDB", function()
  it("is read in the background when its version is new, and kept compact", function()
    FS.Forever() -- (an earlier lookup may already have started it)
    __advance(1, true)
    local d = FS.Forever()
    assertEq(d.gold[116], { 7, 2, 15, 16 })
    assertEq(d.drops[116], d.drops[116][1] == 2589 and { 2589, 2972, 1019, 6600 } or { 1019, 6600, 2589, 2972 })
    assertNil(d.drops[117], "drops rarer than 0.2% left out")
    assertEq(d.skins[116], { 2318, 900 })
    assertEq(UltimateDB.farmForeverDB.version, "2026-11-27")
    assertEq(foreverLoads, 1)
  end)
  it("knows what gear a recipe makes", function()
    assertEq(FS.CraftedItem(14001), 14002)
    assertNil(FS.CraftedItem(2589))
  end)
  it("isn't loaded again until its version changes", function()
    FS.Forever(); FS.Forever()
    assertEq(foreverLoads, 1)
  end)
  it("gives a mob's value and its best drops", function()
    scans[2589] = 10
    local v = FS.MobValue(116, {})
    assertEq(v.source, "forever")
    assertTrue(math.abs(v.perKill - (7 + 10 * 0.2972)) < 1e-9, tostring(v.perKill))
    local drops = FS.TopDrops(116, 3)
    assertEq(drops[1].itemID, 2589)
    assertEq(drops[1].chance, 0.2972)
  end)
end)

describe("Caching", function()
  it("keeps vendor prices for good once read, and asks for items it hasn't seen", function()
    local requested = {}
    C_Item.RequestLoadItemDataByID = function(id) requested[#requested + 1] = id end
    local itemInfo = C_Item.GetItemInfo
    assertNil((FS.Price(4242)))
    assertEq(requested, { 4242 })
    C_Item.GetItemInfo = function(id)
      if id == 4242 then return "Thing", nil, 1, 1, 1, "", "", 1, "", 0, 30 end
      return itemInfo(id)
    end
    local gen = FS.generation
    __fire("GET_ITEM_INFO_RECEIVED", 4242, true)
    __advance(3, true)
    assertTrue(FS.generation > gen, "the data is bumped once it arrives")
    assertEq((FS.Price(4242)), 30)
    assertEq(UltimateDB.farmSellPrices[4242], 30)
    C_Item.GetItemInfo = itemInfo
    FS.Bump(true)
    assertEq((FS.Price(4242)), 30, "from the kept price, without the item cache")
  end)
  it("works a mob's value out once until the data changes", function()
    local calls = 0
    local price = FS.Price
    local oldMV = ns.Farming.DataMobValue
    ns.Farming.DataMobValue = function(...) calls = calls + 1; return oldMV(...) end
    FS.Bump(true)
    FS.MobValue(116); FS.MobValue(116); FS.MobValue(116)
    assertEq(calls, 1)
    FS.Bump(true)
    FS.MobValue(116)
    assertEq(calls, 2)
    ns.Farming.DataMobValue = oldMV
  end)
  it("reads ForeverDB again once for a copy kept before recipes were added", function()
    local loads = foreverLoads
    UltimateDB.farmForeverDB.format = nil
    FS.Bump(true)
    __advance(1, true)
    FS.CraftedItem(14001)
    assertEq(foreverLoads, loads + 1)
    __advance(1, true)
    assertEq(FS.CraftedItem(14001), 14002)
    assertEq(foreverLoads, loads + 1, "and not again")
  end)
  it("doesn't reload a newer ForeverDB within a week of reading one", function()
    local loads = foreverLoads
    versions.ForeverDB = "2026-11-28"
    FS.Forever()
    assertEq(foreverLoads, loads)
    __time = __time + 8 * 86400
    FS.Forever()
    assertEq(foreverLoads, loads + 1, "a week on, it is")
    __advance(1, true)
  end)
end)

describe("Prices", function()
  it("uses your Auctionator scan, with its age", function()
    local p, source, age = FS.Price(2447)
    assertEq({ p, source, age }, { 15, "auction", 2 })
  end)
  it("falls back to the vendor price", function()
    local p, source = FS.Price(2770)
    assertEq({ p, source }, { 5, "vendor" })
  end)
  it("knows nothing for an item with neither", function()
    assertNil(FS.Price(999))
  end)
end)

describe("Data sources", function()
  it("reports what it's reading from", function()
    local s = FS.Status()
    assertEq(s.questie, "12.11.1")
    assertTrue(s.auctionator)
    assertFalse(s.gathermate)
  end)
end)

describe("Fetching prices", function()
  it("lists the items whose prices aren't known yet, those that make up a kill's value first", function()
    local d = { drops = { [1] = { 10, 3000, 11, 200 }, [2] = { 12, 100, 10, 600 } }, skins = { [1] = { 13, 900 } } }
    local q = FS.PriceQueue(d, { [12] = 0 })
    assertEq(#q, 3)
    assertTrue(q[3] == 11, "the rare drop last")
    local set = {}
    for _, id in ipairs(q) do set[id] = true end
    assertTrue(set[10] and set[13] and set[11] and not set[12], "known prices left out, each item once")
  end)
  it("asks the game for them a batch at a time, out of combat, and redoes the ratings at the end", function()
    for _ = 1, 30 do __advance(5, true) end -- the fetch started at login runs to its end
    assertFalse(FS.Prefetching())
    local requested = {}
    C_Item.RequestLoadItemDataByID = function(id) requested[#requested + 1] = id end
    UltimateDB.farmSellPrices = {}
    FS.PREFETCH_BATCH = 1
    __inCombat = false
    local gen = FS.generation
    FS.PrefetchPrices()
    assertEq(#requested, 1, "one batch")
    __inCombat = true
    __advance(FS.PREFETCH_EVERY, true)
    assertEq(#requested, 1, "waits out combat")
    __inCombat = false
    __advance(FS.PREFETCH_EVERY, true)
    assertEq(#requested, 2)
    -- an answer meanwhile doesn't redo the ratings on its own
    local itemInfo = C_Item.GetItemInfo
    C_Item.GetItemInfo = function(id)
      if id == requested[1] then return "Thing", nil, 1, 1, 1, "", "", 1, "", 0, 7 end
      return itemInfo(id)
    end
    __fire("GET_ITEM_INFO_RECEIVED", requested[1], true)
    __advance(3, true)
    assertEq(FS.generation, gen, "not while fetching")
    for _ = 1, 10 do __advance(FS.PREFETCH_EVERY, true) end
    assertEq(#requested, 3, "all of them")
    __advance(10, true)
    assertTrue(FS.generation > gen, "once done")
    assertEq(UltimateDB.farmSellPrices[requested[1]], 7, "kept for good")
    assertFalse(FS.Prefetching())
    C_Item.GetItemInfo = itemInfo
    FS.PREFETCH_BATCH = 50
  end)
end)
