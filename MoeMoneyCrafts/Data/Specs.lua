-- Specs.lua: profession specialisations — what each takes and who starts it.
-- Levels and quest givers: WoW Forever quest data (NaowhForever_DiscoveryData, 2026-11). Skill: classic.
-- Which recipes need one: NaowhForever recipe data (spec =) for trainer recipes, and the pattern's own
-- tooltip ("Requires Tribal Leatherworking") for patterns — read in game, so it matches Forever.
-- quest: where you hand it in (Forever coordinates from NaowhForever_DiscoveryData), and what it asks for:
--   items = { { itemID, count, spell that makes it (a craft of this profession) }, … } — classic quest text.
--   first = a step before the hand-in (another quest chain, or getting the quest from a trainer).
--   train = true: no items — the NPC trains you when you talk to them.
local _, ns = ...
-- [profession line] = { { spell, name, short, group, level, skill, start = { A = { {npc, zone}, … }, H = … } }, … }
-- one spec per group; a master spec needs `requires` first
ns.SpecData = {
  [165] = {
    { spell = 10656, name = "Dragonscale Leatherworking", short = "Dragonscale", group = "lw", level = 40, skill = 225,
      summary = "Mail armor — Dragonscale pieces for hunters and shamans.",
      start = { A = { { "Peter Galen", "Azshara" } }, H = { { "Thorkaf Dragoneye", "Badlands" } } },
      quest = { name = "Dragonscale Leatherworking",
        A = { "Peter Galen", 1447, 37.6, 65.4 }, H = { "Thorkaf Dragoneye", 1418, 62.7, 57.4 },
        items = { { 8203, 2, 10525 }, { 8204, 2, 10542 }, { 8165, 10 } } } },
    { spell = 10658, name = "Elemental Leatherworking", short = "Elemental", group = "lw", level = 40, skill = 225,
      summary = "Leather with elemental power — Stormshroud set, resist gear.",
      start = { A = { { "Sarah Tanner", "Searing Gorge" } }, H = { { "Brumn Winterhoof", "Arathi Highlands" } } },
      quest = { name = "Elemental Leatherworking",
        A = { "Sarah Tanner", 1427, 63.6, 76.0 }, H = { "Brumn Winterhoof", 1417, 28.3, 45.1 },
        items = { { 7077, 2 }, { 7079, 2 }, { 7075, 2 }, { 7081, 2 } } } },
    { spell = 10660, name = "Tribal Leatherworking", short = "Tribal", group = "lw", level = 40, skill = 225,
      summary = "Wild leather and caster pieces. Needs the Wild Leather quests first.",
      start = { A = { { "Caryssia Moonhunter", "Feralas" } }, H = { { "Se'Jib", "Stranglethorn Vale" } } },
      quest = { name = "Tribal Leatherworking",
        A = { "Caryssia Moonhunter", 1444, 89.4, 46.6 }, H = { "Se'Jib", 1434, 36.5, 34.1 },
        first = { text = "Finish the Wild Leather quests first (Master of the Wild Leather)",
          A = { "Pratt McGrubben", 1444, 30.6, 42.7 }, H = { "Jangdor Swiftstrider", 1444, 74.4, 42.9 } },
        items = { { 8211, 1, 10544 }, { 8214, 1, 10546 } } } },
  },
  [164] = {
    { spell = 9788, name = "Armorsmith", short = "Armorsmith", group = "bs", level = 40, skill = 200,
      summary = "Plate armor recipes. The Ornate Mithril plans come from the Mithril Order quests.",
      start = { A = { { "Grumnus Steelshaper", "Ironforge" } }, H = { { "Okothos Ironrager", "Orgrimmar" } } },
      quest = { name = "The Art of the Armorsmith",
        A = { "Grumnus Steelshaper", 1455, 50.0, 43.1 }, H = { "Okothos Ironrager", 1454, 79.8, 24.1 },
        first = { text = "Get the Ornate Mithril plans: the Mithril Order quests start with McGavan",
          A = { "McGavan", 1434, 28.9, 75.4 }, H = { "McGavan", 1434, 28.9, 75.4 } },
        items = { { 7937, 4, 9980 }, { 7936, 2, 9979 }, { 7935, 1, 9972 } } } },
    { spell = 9787, name = "Weaponsmith", short = "Weaponsmith", group = "bs", level = 40, skill = 200,
      summary = "Weapon recipes, and the way to Master Sword-, Hammer- or Axesmith later.",
      start = { A = { { "Ironus Coldsteel", "Ironforge" } }, H = { { "Borgosh Corebender", "Orgrimmar" } } },
      quest = { name = "The Way of the Weaponsmith",
        A = { "Ironus Coldsteel", 1455, 50.6, 43.7 }, H = { "Borgosh Corebender", 1454, 79.4, 23.7 },
        items = { { 3853, 4, 3496 }, { 3855, 4, 3498 }, { 7941, 2, 9993 }, { 7945, 2, 10001 } } } },
    { spell = 17039, name = "Master Swordsmith", short = "Swordsmith", group = "bsm", requires = 9787, level = 50, skill = 250,
      summary = "Sword recipes (up to Dawn's Edge).",
      quest = { name = "Master Swordsmith", train = true, note = "Their Stratholme quest (Corruption) is optional — it gives a plan.",
        A = { "Seril Scourgebane", 1452, 61.3, 37.2 }, H = { "Seril Scourgebane", 1452, 61.3, 37.2 } } },
    { spell = 17040, name = "Master Hammersmith", short = "Hammersmith", group = "bsm", requires = 9787, level = 50, skill = 250,
      summary = "Mace recipes (up to Hammer of the Titans).",
      quest = { name = "Master Hammersmith", train = true, note = "Their Stratholme quest (Sweet Serenity) is optional — it gives a plan.",
        A = { "Lilith the Lithe", 1452, 61.3, 37.1 }, H = { "Lilith the Lithe", 1452, 61.3, 37.1 } } },
    { spell = 17041, name = "Master Axesmith", short = "Axesmith", group = "bsm", requires = 9787, level = 50, skill = 250,
      summary = "Axe recipes (up to Annihilator).",
      quest = { name = "Master Axesmith", train = true, note = "Their Zul'Gurub quest (Snakestone) is optional — it gives a plan.",
        A = { "Kilram", 1452, 61.3, 37.1 }, H = { "Kilram", 1452, 61.3, 37.1 } } },
  },
  [202] = {
    { spell = 20219, name = "Gnomish Engineering", short = "Gnomish", group = "eng", level = 30, skill = 200,
      summary = "Gadgets and gnomish gear — trinkets, helms, the Death Ray.",
      start = { A = { { "Lilliam Sparkspindle", "Stormwind" }, { "Springspindle Fizzlegear", "Ironforge" } },
        H = { { "Graham Van Talen", "Undercity" }, { "Tinkerwiz", "The Barrens" } } },
      quest = { name = "Show Your Work",
        A = { "Tinkmaster Overspark", 1455, 69.3, 50.5 }, H = { "Oglethorpe Obnoticus", 1434, 28.4, 76.4 },
        first = { text = "Get \"Gnome Engineering\" from an Engineering trainer, then sign the Pledge of Secrecy",
          A = { "Lilliam Sparkspindle", 1453, 62.1, 30.3 }, H = { "Graham Van Talen", 1458, 75.3, 73.1 } },
        items = { { 10559, 6, 12589 }, { 4407, 1, 3979 }, { 4392, 2, 3965 } } } },
    { spell = 20222, name = "Goblin Engineering", short = "Goblin", group = "eng", level = 30, skill = 200,
      summary = "Bombs and explosives, goblin gear and the Goblin Jumper Cables.",
      start = { A = { { "Springspindle Fizzlegear", "Ironforge" }, { "Lilliam Sparkspindle", "Stormwind" } },
        H = { { "Graham Van Talen", "Undercity" }, { "Tinkerwiz", "The Barrens" } } },
      quest = { name = "Show Your Work",
        A = { "Nixx Sprocketspring", 1446, 52.5, 27.3 }, H = { "Nixx Sprocketspring", 1446, 52.5, 27.3 },
        first = { text = "Get \"Goblin Engineering\" from an Engineering trainer, then sign the Pledge of Secrecy",
          A = { "Lilliam Sparkspindle", 1453, 62.1, 30.3 }, H = { "Graham Van Talen", 1458, 75.3, 73.1 } },
        items = { { 4394, 20, 3967 }, { 10507, 20, 12586 }, { 4384, 5, 3955 } } } },
  },
}
