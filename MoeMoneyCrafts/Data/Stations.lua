-- Stations.lua: recipes that need something placed nearby to craft (Forever camp stations).
-- Tanning Rack: a Leatherworking camp item (Forever) — used up when placed, anyone at that camp can craft
-- with it for 15 minutes, every camp item shares a 1-hour cooldown. Recipe list: wow-professions.com
-- (Forever beta, 48 recipes, 2026-11). The open profession window also tells the add-on what a recipe
-- needs (C_TradeSkillUI.GetRecipeRequirements) — that's saved in db.recipeReq and wins over this list.
local _, ns = ...
ns.StationData = {
  { key = "rack", name = "Tanning Rack", line = 165, craft = 1263031, item = 279941, window = 15 * 60, cooldown = 60 * 60,
    recipes = {
      [1255087] = true, -- Brawler's Leather Legguards
      [1255081] = true, -- Prowler's Leather Belt
      [1255080] = true, -- Skulker's Leather Belt
      [1255071] = true, -- Prowler's Leather Gloves
      [1255070] = true, -- Skulker's Leather Gloves
      [1255064] = true, -- Prowler's Leather Shoes
      [1255063] = true, -- Skulker's Leather Shoes
      [1255085] = true, -- Defender's Leather Kilt
      [1255078] = true, -- Warden's Leather Belt
      [1255068] = true, -- Warden's Leather Gloves
      [1255062] = true, -- Warden's Leather Shoes
      [1255086] = true, -- Trapper's Leather Legguards
      [1255079] = true, -- Stalker's Leather Belt
      [1255069] = true, -- Stalker's Leather Gloves
      [1255011] = true, -- Stalker's Mail Boots
      [1255007] = true, -- Stalker's Mail Shoulders
      [1255003] = true, -- Stalker's Mail Bracers
      [1255084] = true, -- Totemic Leather Leggings
      [1255077] = true, -- Skirmisher's Leather Belt
      [1255067] = true, -- Skirmisher's Leather Gloves
      [1255009] = true, -- Skirmisher's Mail Boots
      [1255005] = true, -- Skirmisher's Mail Shoulders
      [1255001] = true, -- Skirmisher's Mail Bracers
      [1255083] = true, -- Stormrider's Leather Kilt
      [1255076] = true, -- Skycaller's Leather Belt
      [1255066] = true, -- Skycaller's Leather Gloves
      [1255061] = true, -- Skycaller's Leather Shoes
      [1255010] = true, -- Skycaller's Mail Boots
      [1255006] = true, -- Skycaller's Mail Shoulders
      [1255002] = true, -- Skycaller's Mail Bracers
      [1255082] = true, -- Wisdom's Leather Leggings
      [1255075] = true, -- Mender's Leather Belt
      [1255065] = true, -- Mender's Leather Gloves
      [1255060] = true, -- Mender's Leather Shoes
      [1255008] = true, -- Mender's Mail Boots
      [1255004] = true, -- Mender's Mail Shoulders
      [1255000] = true, -- Mender's Mail Bracers
      [23399] = true, -- Barbaric Bracers
      [3778] = true, -- Gem-studded Leather Belt
      [22711] = true, -- Shadowskin Gloves
      [10619] = true, -- Dragonscale Gauntlets
      [10621] = true, -- Wolfshead Helm
      [10630] = true, -- Gauntlets of the Sea
      [19047] = true, -- Cured Rugged Hide
      [10647] = true, -- Feathered Breastplate
      [10632] = true, -- Helm of Fire
      [10650] = true, -- Dragonscale Breastplate
      [19050] = true, -- Green Dragonscale Breastplate
    } },
}
