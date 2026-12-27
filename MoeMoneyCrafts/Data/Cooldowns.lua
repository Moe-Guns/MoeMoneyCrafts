-- Cooldowns.lua: profession crafts with a cooldown in WoW Forever, and how long it is (hours). Forever's durations
-- from the in-game tooltips as collected by kami-labs.fr and timesaver.gg (2026-11/12); what the game itself reports
-- (cooldown left after you craft) always wins over these.
local _, ns = ...
ns.CooldownCrafts = {
  [11479] = 1,       -- Transmute: Iron to Gold
  [11480] = 1,       -- Transmute: Mithril to Truesilver
  [17187] = 47,      -- Transmute: Arcanite
  [1317279] = 47,    -- Transmute: Legionite
  [25146] = 1 / 6,   -- Transmute: Elemental Fire (10 min)
  [17559] = 23,      -- Transmute: Air to Fire
  [17560] = 23,      -- Transmute: Fire to Earth
  [17561] = 23,      -- Transmute: Earth to Water
  [17562] = 23,      -- Transmute: Water to Air
  [17563] = 23,      -- Transmute: Undeath to Water
  [17564] = 23,      -- Transmute: Water to Undeath
  [17565] = 23,      -- Transmute: Life to Earth
  [17566] = 23,      -- Transmute: Earth to Life
  [18560] = 95,      -- Mooncloth (Tailoring)
  [19566] = 71,      -- Salt Shaker (Leatherworking 250): Deeprock Salt → Refined Deeprock Salt
}

-- The Salt Shaker isn't a recipe in the profession window: it's an item a leatherworker (250) uses. Shaped like a
-- recipe here so MMC lists it, prices it (refined salt − the salt) and can batch it; crafting it uses the item.
ns.ItemCrafts = {
  [19566] = { item = 15846, line = 165, skill = 250 },
}
if ns.RecipeData and not ns.RecipeData[19566] then
  ns.RecipeData[19566] = { skillLine = 165, reagents = { { itemID = 8150, quantity = 1 } }, output = { itemID = 15409, quantity = 1 }, useItem = 15846 }
end
if ns.Thresholds and not ns.Thresholds[19566] then ns.Thresholds[19566] = { 250, 250, 250, 250 } end -- no skill-ups
