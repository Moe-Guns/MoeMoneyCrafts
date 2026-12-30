-- Moe Money Crafts — the math: recipe cost, value, profit, skill-up chance, and the three lists.
local _, ns = ...
local E = {}
ns.Engine = E

E.ORANGE, E.YELLOW, E.GREEN, E.GREY, E.RED = 0, 1, 2, 3, -1

-- ---------------------------------------------------------------- indexes (built once)
local byLine
local function Index()
  if byLine then return end
  byLine = {}
  for spellID, data in pairs(ns.RecipeData) do
    -- item crafts, plus enchants and other non-item crafts (they still give skill-ups)
    if (data.output == false or (data.output and data.output.itemID)) and ns.Thresholds[spellID] then
      byLine[data.skillLine] = byLine[data.skillLine] or {}
      table.insert(byLine[data.skillLine], spellID)
    end
  end
end
function E.RecipesFor(line) Index(); return byLine[line] or {} end

-- ---------------------------------------------------------------- per-refresh caches
local matCache, makers = {}, nil
E.gen = 0 -- goes up whenever a price or recipe may have changed
E.listGen = 0 -- the same, but not for things that can't change a price or a recipe (your bags, mail, bank)
function E.Invalidate(countsOnly)
  wipe(matCache); makers = nil; E.gen = E.gen + 1
  if not countsOnly then E.listGen = E.listGen + 1 end
end
local COUNTS_ONLY = { bags = true, mail = true, bank = true, tally = true, owned = true }
ns.On("DataChanged", function(what) E.Invalidate(COUNTS_ONLY[what]) end)

-- The recipe lists are kept until a price, a recipe, your skill or a choice changes: they were worked out again on
-- every bag change. Never longer than KEEP_SECS, nor past the moment a live auction house price runs out (then
-- everything goes back to the last scan). An item the game hasn't loaded yet: asked again a second later.
E.KEEP_SECS = 20
local kept, partial = {}, false
local function Keep(slot, key, build)
  local now = time()
  key = key .. "|" .. E.listGen .. "|" .. ns.Prices.version
  local k = kept[slot]
  if k and k.key == key and now >= k.at and now < k.till then return k.list end
  partial = false
  local list = build()
  local till = now + (partial and 1 or E.KEEP_SECS)
  for _, l in pairs(ns.AH and ns.AH.ladders or {}) do
    local ends = (l.time or 0) + E.LIVE_SECS + 1
    if ends > now and ends < till then till = ends end
  end
  kept[slot] = { key = key, at = now, till = till, list = list, partial = partial }
  return list
end
-- the game just loaded an item: lists that were waiting for one are worked out again
function E.ItemLoaded()
  for slot, k in pairs(kept) do if k.partial then kept[slot] = nil end end
end
-- what you are right now in a profession: skill, how far it can go, which specialisations you have
local function Standing(line)
  local p = ns.Professions.Get(line)
  local out = { line, p and p.skill or 0, p and p.max or 0, tostring(E.HasWowheadData(line)) }
  for _, sp in ipairs(ns.SpecData and ns.SpecData[line] or {}) do out[#out + 1] = E.HasSpell(sp.spell) and 1 or 0 end
  return table.concat(out, ",")
end

-- which of this character's known recipes make an item (for "make it yourself" pricing)
local function Makers()
  if makers then return makers end
  makers = {}
  for _, set in pairs(ns.char.known) do
    for spellID in pairs(set) do
      local data = ns.RecipeData[spellID]
      if data and data.output and data.output.itemID then
        makers[data.output.itemID] = makers[data.output.itemID] or {}
        table.insert(makers[data.output.itemID], spellID)
      end
    end
  end
  return makers
end

-- display name / icon for a recipe (items use the item, enchants use the spell)
local spellNames
function E.RecipeName(row)
  if row.itemID then
    local name = ns.GetItemInfo(row.itemID)
    if name then return name, true end
    -- item not in the game's cache yet (never seen this session): ask for it, use the recipe's name meanwhile
    if C_Item and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, row.itemID) end
    if not row.spellID then return nil, false end
  end
  local name = GetSpellInfo and GetSpellInfo(row.spellID) or (C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(row.spellID))
  if name then return name, true end
  if not spellNames then
    spellNames = {}
    for _, set in pairs(ns.RecipeNames) do
      for n, id in pairs(set) do if type(id) == "number" then spellNames[id] = n end end
    end
  end
  return spellNames[row.spellID] or ("spell " .. row.spellID), true
end
function E.RecipeIcon(row)
  if row.itemID then return ns.GetItemIcon(row.itemID) end
  return (GetSpellTexture and GetSpellTexture(row.spellID)) or (C_Spell and C_Spell.GetSpellTexture and C_Spell.GetSpellTexture(row.spellID)) or 136244
end

-- ---------------------------------------------------------------- colors and chance
function E.ColorFromThresholds(th, skill)
  if skill < th[1] then return E.RED end
  if skill < th[2] then return E.ORANGE end
  if skill < th[3] then return E.YELLOW end
  if skill < th[4] then return E.GREEN end
  return E.GREY
end

-- odds that one craft gives +1 skill
function E.Chance(color, th, skill)
  if color == E.ORANGE then return 1 end
  if color == E.GREY or color == E.RED then return 0 end
  local yellow, grey = th[2], th[4]
  if grey <= yellow then return 0 end
  return ns.Clamp((grey - skill) / (grey - yellow), 0, 1)
end

-- the game's own color wins when it was read at this exact skill
function E.Color(line, spellID, skill)
  local th = ns.Thresholds[spellID]
  local known = ns.Professions.KnownDifficulty(line, spellID)
  if known and known >= 0 and ns.char.scannedAt[line] == skill then return known end
  return E.ColorFromThresholds(th, skill)
end

-- ---------------------------------------------------------------- costs
-- unit cost of a reagent: cheapest of AH (vetted buy price), merchant, or crafting it yourself
function E.MatCost(itemID, depth)
  depth = depth or 0
  local key = itemID .. ":" .. depth
  local hit = matCache[key]
  if hit and not (hit.liveUntil and time() > hit.liveUntil) then return hit.unit, hit.src end
  local best, src
  if ns.Vendor.IsVendorItem(itemID) then
    -- a merchant sells it: always from the vendor, never the auction house
    best = ns.Vendor.Price(itemID)
    matCache[key] = { unit = best, src = "vendor" }
    return best, "vendor"
  end
  local p = ns.Prices.Get(itemID)
  if p then best, src = p.buy, "AH" end
  -- one source of truth: when you've just looked it up on the AH (live listings, last 10 min), every view
  -- prices it from those listings — what a stack of 20 really costs — instead of the last full scan
  local live, liveUntil = E.LiveUnit(itemID)
  if live then best, src = live, "AH" end
  local buyUnit, makeUnit, makeSpell = best, nil, nil
  if depth < 2 then
    for _, spellID in ipairs(Makers()[itemID] or {}) do
      local cost = E.RecipeCost(spellID, depth + 1)
      local yield = ns.RecipeData[spellID].output.quantity or 1
      if cost and yield > 0 then
        cost = cost / yield
        -- a craft on a long cooldown (the Salt Shaker, transmutes, Mooncloth) makes one now and then — never the
        -- way the box plans to get all of them (it flipped between "make" and "buy" — Moe, 2026-12-14). It stays
        -- an option you can pick (Make), and a batch that has it as its own recipe counts what it makes.
        local slow = ns.CooldownCrafts and (ns.CooldownCrafts[spellID] or 0) >= 1
        if not makeUnit or cost < makeUnit then makeUnit, makeSpell = cost, spellID end
        if not slow and (not best or cost < best) then best, src = cost, "make" end
      end
    end
  end
  -- your pick wins (Buy / Make buttons); otherwise the cheaper route
  local choice = ns.db and ns.db.matChoice and ns.db.matChoice[itemID]
  if choice == "buy" and buyUnit then best, src = buyUnit, "AH"
  elseif choice == "make" and makeUnit then best, src = makeUnit, "make" end
  matCache[key] = { unit = best, src = src, buyUnit = buyUnit, makeUnit = makeUnit, makeSpell = makeSpell, liveUntil = liveUntil, live = live ~= nil }
  return best, src
end

-- the live price of a mat (average for a stack of 20 from the listings you just saw), and until when it counts
E.LIVE_SECS = 600
E.LIVE_STACK = 20
function E.LiveUnit(itemID)
  local L = ns.AH and ns.AH.ladders and ns.AH.ladders[itemID]
  if not (L and not L.failed and L.tiers and L.tiers[1] and L.time) then return nil end
  local age = time() - L.time
  if age > E.LIVE_SECS then return nil end
  local cost, got = E.LadderCost(L.tiers, E.LIVE_STACK)
  if not (got and got > 0) then return nil end
  return cost / got, L.time + E.LIVE_SECS
end
-- is this mat priced from live listings right now?
function E.MatLive(itemID)
  E.MatCost(itemID, 0)
  local hit = matCache[itemID .. ":0"]
  return hit and hit.live and hit.src == "AH" or false
end

function E.SetMatChoice(itemID, route)
  ns.db.matChoice = ns.db.matChoice or {}
  ns.db.matChoice[itemID] = route
  E.Invalidate()
  ns.Fire("DataChanged", "choice")
end

-- seconds one craft takes (the game's cast time), nil if unknown
function E.CastSeconds(spellID)
  local ms
  if C_Spell and C_Spell.GetSpellInfo then
    local info = C_Spell.GetSpellInfo(spellID)
    ms = info and info.castTime
  end
  if not ms and GetSpellInfo then ms = select(4, GetSpellInfo(spellID)) end
  if ms and ms > 0 then return ms / 1000 end
end

-- seconds for one craft, with the parts its price says you make yourself (the same Buy / Make choice). nil when a time
-- isn't known, or when it (or a part) has a cooldown: you can't make those for an hour. Returns all, just this craft
local function SecsWithParts(spellID, depth)
  if ns.CooldownCrafts and ns.CooldownCrafts[spellID] then return nil end
  local own = ns.Tracker and ns.Tracker.CraftSecs and ns.Tracker.CraftSecs(spellID)
  local data = ns.RecipeData[spellID]
  if not (own and data) then return nil end
  local all = own
  for _, r in ipairs(data.reagents or {}) do
    local _, src = E.MatCost(r.itemID, depth)
    if src == "make" then
      local hit = matCache[r.itemID .. ":" .. depth]
      local spell = hit and hit.makeSpell
      local secs = spell and SecsWithParts(spell, depth + 1)
      if not secs then return nil end
      all = all + secs * r.quantity / math.max(1, ns.RecipeData[spell].output.quantity or 1)
    end
  end
  return all, own
end
-- profit if you crafted it nonstop for an hour and it all sold: { gold, secs, own, rack = crafts one rack holds when that's
-- the limit }. A Tanning Rack lasts 15 minutes and you can place one an hour, so that's all an hour can make.
function E.Hourly(row)
  if not (row and row.profit) or row.noItem then return nil end
  local secs, own = SecsWithParts(row.spellID, 0)
  if not (secs and secs > 0) then return nil end
  local n, rack = 3600 / secs, nil
  local st = row.station
  if row.perStation and st then
    local most = row.perStation * math.max(1, 3600 / (st.cooldown or 3600))
    if most < n then n, rack = most, row.perStation end
  end
  return { gold = row.profit * n, secs = secs, own = own, rack = rack }
end

-- both routes for a mat you could also craft: buy price, make price, and the recipe
function E.MatOptions(itemID)
  E.MatCost(itemID, 0)
  local hit = matCache[itemID .. ":0"]
  return hit and hit.buyUnit, hit and hit.makeUnit, hit and hit.makeSpell
end

-- total mats cost for one craft; nil if any reagent has no price
function E.RecipeCost(spellID, depth)
  local total, missing = 0, nil
  for _, r in ipairs(ns.RecipeData[spellID].reagents or {}) do
    local unit = E.MatCost(r.itemID, depth)
    if unit then total = total + unit * r.quantity else missing = true end
  end
  if missing then return nil end
  return total
end

-- what one unit of a product brings in after the AH cut (or from a merchant if that's more)
function E.UnitValue(itemID)
  local price = ns.Prices.Get(itemID)
  local sale = ns.Sales.Get(itemID)
  local unit, src
  -- ONE price for what it sells for, used everywhere: the market (the lower of the latest price and the usual
  -- price). Your own sales say whether it sells, not what for — your average can be from before the price fell
  -- (Crocolisk Steak: sold at 5s65, now 3s) or from when you priced low (Barbaric Bracers: sold at 1g02, the
  -- market's 1g36). Only with no market data at all does your average stand in.
  if price and price.sell then
    unit, src = price.sell, "AH"
  elseif sale and sale.status == "proven" and sale.mean and sale.mean > 0 then
    unit, src = sale.mean, "sold"
  end
  local ah = unit and unit * ns.AH_CUT
  local vendor = ns.Prices.VendorSell(itemID) or 0
  if not ah or vendor >= ah then return vendor, "vendor" end
  return ah, src
end

-- ---------------------------------------------------------------- one recipe, fully priced
-- ---------------------------------------------------------------- stations (Tanning Rack…)
-- Some recipes need a station placed nearby (Forever's Tanning Rack). A rack is used up when placed and
-- lasts STATION window seconds, so its price is shared by the crafts that fit in that window:
-- crafts per rack = window ÷ (cast time + a short gap); a list's "each" assumes a full rack, a batch pays
-- for as many racks as its crafts need.
E.STATION_GAP = 0.5      -- seconds between one craft ending and the next starting
E.STATION_CAST_GUESS = 3 -- cast time when the game doesn't say (most crafts are 3 s)
function E.Station(spellID)
  local req = ns.db and ns.db.recipeReq and ns.db.recipeReq[spellID]
  if type(req) == "table" and req[1] then
    for _, st in ipairs(ns.StationData or {}) do
      for _, n in ipairs(req) do if n == st.name then return st end end
    end
    return { name = req[1] } -- something else nearby (Anvil, Forge…): a tag only
  end
  for _, st in ipairs(ns.StationData or {}) do if st.recipes and st.recipes[spellID] then return st end end
end
-- one placed station: the cheaper of buying one or making it (nil if its mats aren't priced)
function E.StationCost(st)
  if not (st and st.item) then return nil end
  local unit = E.MatCost(st.item, 0)
  if unit then return unit end
  local data = st.craft and ns.RecipeData[st.craft]
  if not data then return nil end
  local c = 0
  for _, r in ipairs(data.reagents or {}) do
    local u = E.MatCost(r.itemID, 0)
    if not u then return nil end
    c = c + u * r.quantity
  end
  return c
end
-- seconds of station time one craft takes (cast + gap), and whether the cast time was a guess
function E.StationSecs(spellID)
  local cast = E.CastSeconds(spellID)
  return (cast or E.STATION_CAST_GUESS) + E.STATION_GAP, cast == nil
end
-- at the open profession window: is the station there right now? (true / false, nil = can't tell)
function E.StationMet(spellID, st)
  local f = C_TradeSkillUI and C_TradeSkillUI.GetRecipeRequirements
  if not (f and st and ns.Professions.CanCraft and ns.Professions.CanCraft(st.line or 0)) then return nil end
  local ok, reqs = pcall(f, spellID)
  if not (ok and type(reqs) == "table") then return nil end
  for _, r in ipairs(reqs) do if r.name == st.name then return r.met and true or false end end
  return nil
end
-- the open window says what each of its recipes needs nearby (the ones you know, and the ones it lists that
-- you don't yet): saved account-wide, and it wins over the list in Data\Stations.lua
function E.LearnStations(ids)
  local f = C_TradeSkillUI and C_TradeSkillUI.GetRecipeRequirements
  if not (f and ids and ns.db) then return end
  ns.db.recipeReq = ns.db.recipeReq or {}
  local changed = false
  for _, spellID in ipairs(ids) do
    local ok, reqs = pcall(f, spellID)
    if ok and type(reqs) == "table" then
      local names = {}
      for _, r in ipairs(reqs) do if type(r) == "table" and type(r.name) == "string" and r.name ~= "" then names[#names + 1] = r.name end end
      -- only what the game names is saved (an empty answer never takes a recipe off the list: a rack might
      -- be checked another way than this call reports)
      local old = ns.db.recipeReq[spellID]
      if #names > 0 and not (type(old) == "table" and table.concat(old, "|") == table.concat(names, "|")) then
        ns.db.recipeReq[spellID] = names; changed = true
      end
    end
  end
  if changed then E.Invalidate() end
end

function E.Row(line, spellID, skill)
  local data = ns.RecipeData[spellID]
  local th = ns.Thresholds[spellID]
  local itemID = data.output and data.output.itemID or nil
  local yield = data.output and data.output.quantity or 1
  local known = ns.Professions.KnownDifficulty(line, spellID) ~= nil
  local row = { spellID = spellID, line = line, itemID = itemID, yield = yield, known = known }
  row.color = known and E.Color(line, spellID, skill) or E.ColorFromThresholds(th, skill)
  row.chance = E.Chance(row.color, th, skill)
  row.mats = {}
  local cost, missing = 0, false
  for _, r in ipairs(data.reagents or {}) do
    local unit, src = E.MatCost(r.itemID, 0)
    local buyUnit, makeUnit, makeSpell = E.MatOptions(r.itemID)
    table.insert(row.mats, { itemID = r.itemID, qty = r.quantity, unit = unit, src = src,
      buyUnit = buyUnit, makeUnit = makeUnit, makeSpell = makeSpell })
    if unit then cost = cost + unit * r.quantity else missing = true end
  end
  row.missing = missing
  row.cost = (not missing) and cost or nil
  if itemID then
    local unitValue, valueSrc = E.UnitValue(itemID)
    row.unitValue, row.valueSrc = unitValue, valueSrc
    row.sale = ns.Sales.Get(itemID)
    row.price = ns.Prices.Get(itemID)
  else
    row.unitValue, row.valueSrc, row.noItem = 0, "none", true -- an enchant: nothing to sell
  end
  -- deposits you keep losing to expired auctions are a real cost: deposit × expired ÷ sold, per item.
  -- If that makes the auction house worse than a merchant, it's worth the merchant price instead.
  if itemID and row.valueSrc ~= "vendor" then
    local loss = ns.Sales.DepositLoss(itemID, row.sale)
    if loss > 0 then
      local vendor = ns.Prices.VendorSell(itemID) or 0
      if row.unitValue - loss <= vendor then row.unitValue, row.valueSrc = vendor, "vendor"
      else row.depositLoss = loss end
    end
  end
  row.value = row.unitValue * yield
  -- a station recipe (Tanning Rack): its share of the rack, assuming a full rack of crafts
  local st = E.Station(spellID)
  if st then
    row.station = st
    if st.window then
      local secs, guess = E.StationSecs(spellID)
      row.stationSecs, row.stationGuess = secs, guess
      row.perStation = math.max(1, math.floor(st.window / secs))
      row.stationCost = E.StationCost(st)
      row.stationEach = row.stationCost and row.stationCost / row.perStation or nil
    end
  end
  row.profit = row.cost and (row.value - row.cost - (row.stationEach or 0) - (row.depositLoss or 0) * yield) or nil
  row.slow = row.sale and row.sale.status == "slow" or false
  -- odds it sells, from your record: (sold + 1) / (posted + 2). No record = 50%;
  -- 10/10 ≈ 92%; 0/10 ≈ 8%. Expected profit = profit × odds — what Max profit sorts by.
  local sold, failed = row.sale and row.sale.sold or 0, row.sale and row.sale.failed or 0
  row.sellOdds = (sold + 1) / (sold + failed + 2)
  row.expected = row.profit and row.profit * row.sellOdds or nil
  return row
end

-- craft it, or sell the mats you already have? For one craft: what the ones you own (bags, bank, mail) would sell for
-- (after the cut, never more than buying them costs), and what crafting makes on top of that. nil when you own none.
-- Returns sells, gain, all (you have every mat for one)
function E.CraftOrSell(row)
  if not (row and row.profit and row.cost) or row.noItem then return nil end
  local sells, gain, any, all = 0, row.profit, false, true
  for _, m in ipairs(row.mats or {}) do
    local own = math.min(m.qty, (ns.Inventory.Have(m.itemID) or 0) + (ns.Inventory.InMail(m.itemID) or 0))
    if own < m.qty then all = false end
    if own > 0 then
      any = true
      local net = math.min(E.UnitValue(m.itemID) or 0, m.unit)
      sells, gain = sells + own * net, gain + own * (m.unit - net)
    end
  end
  if not any or sells <= 0 then return nil end
  return sells, gain, all
end

-- Naowh's recipe/rank/trainer data is load-on-demand (NaowhForever_ProfessionsData): Naowh only loads it when its own
-- profession window first needs it, so until then the table isn't there. Load it ourselves, once, out of combat.
function E.NaowhData(line)
  local nf = _G.NaowhForever
  if not nf then return nil end
  if not nf.RecipeData and not E.naowhTried and not (InCombatLockdown and InCombatLockdown()) then
    E.naowhTried = true
    local load = (C_AddOns and C_AddOns.LoadAddOn) or _G.LoadAddOn
    if load then pcall(load, "NaowhForever_ProfessionsData") end
  end
  return nf.RecipeData and nf.RecipeData[line]
end

-- Wowhead Forever recipe sources. Naowh Forever: Professions (installed) ships them as
-- NaowhForever.RecipeData; we read that table live and copy nothing.
local wowhead = {}
local function WowheadEntry(line, spellID)
  local data = E.NaowhData(line)
  if type(data) ~= "table" or type(data.recipes) ~= "table" then return nil end
  local index = wowhead[line]
  if not index then
    index = {}
    for _, r in ipairs(data.recipes) do if r.spell then index[r.spell] = r end end
    wowhead[line] = index
  end
  return index[spellID]
end
function E.HasWowheadData(line)
  local data = E.NaowhData(line)
  return type(data) == "table" and type(data.recipes) == "table"
end

local function ZoneName(mapID)
  if not mapID then return nil end
  local ok, info = pcall(C_Map.GetMapInfo, mapID)
  return ok and info and info.name or nil
end

-- "A", "H", "AH" or "-" (anyone): can this character use it?
local function ForMe(side)
  if type(side) ~= "string" or side == "-" or side == "" then return true end
  local me = (UnitFactionGroup("player") or ""):sub(1, 1)
  return side:find(me, 1, true) ~= nil
end

local function AreaName(areaID)
  if not areaID then return nil end
  local ok, name = pcall(C_Map.GetAreaInfo, areaID)
  return ok and name or nil
end

local function PlayerMap()
  local ok, map = pcall(C_Map.GetBestMapForUnit, "player")
  return ok and map or nil
end

-- vendors of your faction: { name, zone, mapID, x, y, price } — ones in your current zone first
local function MyVendors(w)
  local list, other = {}, false
  for _, v in ipairs(type(w.vendors) == "table" and w.vendors or {}) do
    -- { npcID, name, side, mapID, x, y [, cost] }
    if ForMe(v[3]) then
      list[#list + 1] = { npcID = v[1], name = v[2], zone = ZoneName(v[4]), mapID = v[4], x = v[5], y = v[6], price = v[7] }
    else other = true end
  end
  for _, v in ipairs(type(w.sellers) == "table" and w.sellers or {}) do
    -- { name, side, areaID [, cost] } — named by zone only, no map spot
    if ForMe(v[2]) then
      list[#list + 1] = { name = v[1], zone = AreaName(v[3]), price = v[4] }
    else other = true end
  end
  local here = PlayerMap()
  if here then table.sort(list, function(a, b) return (a.mapID == here and 1 or 0) > (b.mapID == here and 1 or 0) end) end
  return list, other
end

-- reputation needed for a quartermaster's pattern (from Naowh's faction data, when installed)
local repIndex
local STANDING = { [4] = "Neutral", [5] = "Friendly", [6] = "Honored", [7] = "Revered", [8] = "Exalted" }
local function RepFor(itemID)
  if not itemID then return nil end
  if not repIndex then
    repIndex = {}
    local J = _G.NaowhForever and _G.NaowhForever.Journal
    if J and J.Factions then
      pcall(function()
        for _, f in ipairs(J.Factions("reputation") or {}) do
          for _, tier in ipairs(f.tiers or {}) do
            for _, id in ipairs(tier.items or {}) do
              repIndex[id] = (f.name or "?") .. " — " .. (_G["FACTION_STANDING_LABEL" .. tier.standing] or STANDING[tier.standing] or tier.standing)
            end
          end
        end
      end)
    end
  end
  return repIndex[itemID]
end

-- quests that reward the pattern, yours only: { name, level, giver, zone, mapID, x, y }
local function MyQuests(w)
  local list = {}
  for _, q in ipairs(type(w.quests) == "table" and w.quests or {}) do
    if ForMe(q.side) then
      local npc = q.npc or {}
      list[#list + 1] = { name = q.name, level = q.level, giver = npc[2], mapID = npc[4], zone = ZoneName(npc[4]), x = npc[5], y = npc[6] }
    end
  end
  return list
end

local function PatternOnAH(scrollID)
  local p = scrollID and ns.Prices.Get(scrollID)
  if p and (p.ageDays or 0) <= 7 then return p.latest end
end

-- ---------------------------------------------------------------- Merchant's Favor recipes
-- the Forever trading camps sell recipes for Merchant's Favor: cost, reputation needed (0 none, 1 Friendly,
-- 2 Honored), and whether the cost was seen at the vendor in game (that wins over Data\Favor.lua)
function E.Favor(line, spellID)
  local w = WowheadEntry(line, spellID)
  local sc = ns.RecipeScrolls and ns.RecipeScrolls[spellID]
  local item = (w and w.recipe) or (sc and sc[1])
  local f = ns.FavorData and ns.FavorData[spellID]
  local seen = item and ns.db and ns.db.favorSeen and ns.db.favorSeen[item]
  if seen then return seen, f and f[2] or nil, true end
  if f then return f[1], f[2], false end
end
-- Merchant's Favor this character has (nil if the game doesn't say)
function E.FavorHave()
  local f = C_CurrencyInfo and C_CurrencyInfo.GetCurrencyInfo
  if not f then return nil end
  local ok, info = pcall(f, ns.FAVOR_CURRENCY)
  return ok and type(info) == "table" and info.quantity or nil
end

-- how a recipe you don't know is learned — confirmed sources only
-- skill needed to learn a recipe when no source says so. The game data leaves a placeholder 1 on
-- trainer recipes (e.g. Dragonscale Gauntlets), which made them look learnable at any skill. In order:
-- the game's real minimum (or pattern requirement) -> the trainer's requirement (Data\Trainer.lua,
-- CMaNGOS classic-db moved to Forever's ranges, via skillup-forever) -> the skill where it turns yellow
function E.MinSkill(spellID)
  local t = ns.Thresholds[spellID]
  if t and (t[1] or 0) > 1 then return t[1] end
  local fee = ns.TrainerFees and ns.TrainerFees[spellID]
  if fee and (fee[2] or 0) > 0 then return fee[2] end
  if not t then return 0 end
  return t[2] or t[1] or 0
end
-- where MinSkill's number comes from: "game", "trainer" or "estimate" (yellow)
function E.MinSkillSource(spellID)
  local t = ns.Thresholds[spellID]
  if t and (t[1] or 0) > 1 then return "game" end
  local fee = ns.TrainerFees and ns.TrainerFees[spellID]
  if fee and (fee[2] or 0) > 0 then return "trainer" end
  return "estimate"
end

function E.LearnInfo(line, spellID, skill)
  local w = WowheadEntry(line, spellID)
  if w and w.source and w.source ~= "unknown" then
    local info = { skill = (tonumber(w.skill) or 0) > 1 and w.skill or E.MinSkill(spellID), itemID = w.recipe, provenance = "forever" }
    local ah = PatternOnAH(w.recipe)
    if w.source == "trainer" or w.source == "teacher" then
      info.kind, info.source, info.where, info.price = "trainer", "trainer", "", w.cost
    elseif w.source == "vendor" then
      info.source = "vendor"
      -- list the vendor AND the auction house: the vendor is often far cheaper
      local vendors, other = MyVendors(w)
      info.kind, info.vendors = "pattern", vendors
      info.otherFaction = #vendors == 0 and other or nil -- only the other faction's vendors sell it
      info.vendorPrice = (vendors[1] and vendors[1].price) or ns.Prices.VendorBuy(w.recipe)
      info.rep = RepFor(w.recipe)
      info.favor, info.favorRep, info.favorSeen = E.Favor(line, spellID)
      local parts = {}
      if #vendors > 0 then
        local v = vendors[1]
        local place = v.zone or v.name
        parts[#parts + 1] = (info.vendorPrice and ns.FormatMoney(info.vendorPrice, true) or "")
          .. (place and ((info.vendorPrice and " " or "") .. "(" .. place .. ")") or "")
      elseif other then
        parts[#parts + 1] = "(other faction)"
      end
      if ah then parts[#parts + 1] = "AH " .. ns.FormatMoney(ah, true); info.ahPrice = ah end
      info.where = table.concat(parts, " · ")
      if ah and info.vendorPrice and info.vendorPrice < ah then info.vendorCheaper = true end
    elseif w.source == "drop" then
      info.kind, info.source = "pattern", "drop"
      info.dropLevel = (w.world or 0) > 1 and w.world or nil
      if type(w.bosses) == "table" then
        info.bosses = {}
        for i, b in ipairs(w.bosses) do if i <= 3 then info.bosses[i] = { name = b[1], zone = AreaName(b[2]) } end end
      elseif type(w.drops) == "table" then
        info.mobs = {}
        for i, d in ipairs(w.drops) do if i <= 3 then info.mobs[i] = { name = d[1], zone = AreaName(d[2]), chance = d[5], minLevel = d[3], maxLevel = d[4] } end end
      end
      if ah then info.where, info.ahPrice = "AH " .. ns.FormatMoney(ah, true), ah
      else info.where = "check the AH" end
    elseif w.source == "quest" then
      info.kind, info.source = "quest", "quest"
      info.quests = MyQuests(w)
      info.otherFaction = #info.quests == 0 or nil -- only the other faction's quest gives it
      local q = info.quests[1]
      info.where = q and (q.zone and ("(" .. q.zone .. ")") or "") or "(other faction)"
    elseif ah then
      info.kind, info.source, info.where, info.ahPrice = "pattern", "ah", ns.FormatMoney(ah, true), ah
    else
      info.kind, info.source, info.where = "pattern", "pattern", ""
    end
    return info
  end
  local scroll = ns.RecipeScrolls[spellID]
  if scroll then
    local scrollID, reqSkill = scroll[1], scroll[2]
    local p = ns.Prices.Get(scrollID)
    local info = { kind = "pattern", itemID = scrollID, skill = reqSkill or E.MinSkill(spellID), provenance = "game" }
    if p and (p.ageDays or 0) <= 7 then
      info.source, info.where, info.ahPrice = "ah", ns.FormatMoney(p.latest, true), p.latest
    else
      info.source, info.where = "pattern", "source not listed yet"
    end
    return info
  end
  local t = ns.Professions.TrainerInfo(line, spellID)
  if t then
    return { kind = "trainer", source = "trainer", where = "", price = t.cost, skill = t.skill > 0 and t.skill or E.MinSkill(spellID), provenance = "visit" }
  end
  return nil -- not confirmed anywhere yet
end

-- ---------------------------------------------------------------- the three lists
local function ByColorThenProfit(a, b)
  if a.color ~= b.color then return a.color < b.color end
  if a.slow ~= b.slow then return not a.slow end
  return a.profit > b.profit
end
local function ByProfit(a, b) return a.profit > b.profit end
-- cheapest loss per expected skill point first
local function ByCostPerSkill(a, b)
  return (-a.profit / a.chance) < (-b.profit / b.chance)
end

-- ---------------------------------------------------------------- Disenchant deals (2026-11-24)
-- Every item on your latest scan that disenchants into more than it costs. What it turns into comes from
-- the classic disenchant tables (they matched Moe's ~160 logged Forever disenchants for greens; blues and
-- purples are estimates), valued at what those mats usually sell for after the 5% cut (Sales.Disenchant),
-- minus the cheapest listing on the scan. Kept when the profit is at least 20% of the price AND 10s.
-- Replaces the old Flips / Cheap mats (Moe: they didn't work in practice).
E.DE_MIN_MARGIN = 0.20
E.DE_MIN_PROFIT = 500 -- 5s (Moe, 2026-11-25; was 10s)
E.DE_CLOSE = 5 -- when nothing clears the bar: the nearest few, marked "not worth it"
-- …and a batch of 10 must make money 90% of the time (Moe: losing on one now and then is fine, doing it over
-- and over must pay). Steady items (a blue = one shard) pass at 20%; swingy ones (essence or dust) need more.
E.DE_BATCH, E.DE_BATCH_SAFE = 10, 0.90
-- how much one disenchant's worth swings around its average (standard deviation)
function E.DeSpread(de)
  local mean, sq = 0, 0
  for _, m in ipairs(de.mats) do
    if m.chance > 0 and m.price then
      local lo, hi = m.min or math.floor(m.avg), m.max or math.ceil(m.avg)
      local n = hi - lo + 1
      for q = lo, hi do
        local v = q * m.price * ns.AH_CUT
        mean, sq = mean + m.chance / n * v, sq + m.chance / n * v * v
      end
    end
  end
  return math.sqrt(math.max(0, sq - mean * mean))
end
-- every result of one disenchant: { {chance, worth after cut}, … } (amounts even across min–max)
local function Outcomes(de)
  local out = {}
  for _, m in ipairs(de.mats) do
    if m.chance > 0 and m.price then
      local lo, hi = m.min or math.floor(m.avg), m.max or math.ceil(m.avg)
      local n = hi - lo + 1
      for q = lo, hi do out[#out + 1] = { m.chance / n, q * m.price * ns.AH_CUT } end
    end
  end
  return out
end
-- the exact chance a batch of n bought at `price` makes money: every mix of results (multinomial), no shortcuts
-- — lopsided items (a rare jackpot shard) are exactly where a rough estimate goes wrong
local lf = { [0] = 0 }
local function LogFact(k) for i = #lf + 1, k do lf[i] = lf[i - 1] + math.log(i) end return lf[k] end
function E.DeBatchWin(de, price, n)
  local oc = Outcomes(de)
  local k = #oc
  if k == 0 then return 0 end
  local win, counts = 0, {}
  local function walk(i, left, logp, sum)
    if i == k then
      local c = left
      local lp = logp + (c > 0 and (c * math.log(oc[i][1]) - LogFact(c)) or 0)
      if sum + c * (oc[i][2] - price) >= 0 then win = win + math.exp(lp + LogFact(n)) end
      return
    end
    for c = 0, left do
      if c == 0 or oc[i][1] > 0 then
        walk(i + 1, left - c, logp + (c > 0 and (c * math.log(oc[i][1]) - LogFact(c)) or 0), sum + c * (oc[i][2] - price))
      end
    end
  end
  walk(1, n, 0, 0)
  return math.min(1, win)
end
-- the most you can pay and still have a batch of n win `safe` of the time (it only gets safer as the price drops)
function E.DeBatchMax(de, n, safe)
  local lo, hi = 0, de.value
  if E.DeBatchWin(de, hi, n) >= safe then return hi end
  for _ = 1, 18 do
    local mid = (lo + hi) / 2
    if E.DeBatchWin(de, mid, n) >= safe then lo = mid else hi = mid end
  end
  return math.floor(lo)
end
local deCache, deVersion, deAt
local batchMaxCache = {}
-- item details asked from the game: each item once, and given up on after 20 s (some never answer) —
-- so "loading N items" only counts down and finishes (it used to ask again every rebuild and never end)
local requested = {}
E.DE_LOAD_WAIT = 20
-- when your last full / browse scan ran (Auctionator's time; nil if it never did)
function E.ScanTime()
  local P = ns.Prices
  local state = Auctionator and Auctionator.SavedState
  local scanAt
  for _, k in ipairs({ "TimeOfLastReplicateScan", "TimeOfLastGetAllScan", "TimeOfLastBrowseScan" }) do
    local t = state and tonumber(state[k])
    if t and (not scanAt or t > scanAt) then scanAt = t end
  end
  return scanAt or (P.LastScanTime and P.LastScanTime())
end
-- how many days old your last full / browse scan is (0 = today): what "on your last scan" means
function E.ScanAgeDays()
  local P = ns.Prices
  -- Auctionator's own full-scan time first (LastScanTime also moves when you search one item)
  local state = Auctionator and Auctionator.SavedState
  local scanAt
  for _, k in ipairs({ "TimeOfLastReplicateScan", "TimeOfLastGetAllScan", "TimeOfLastBrowseScan" }) do
    local t = state and tonumber(state[k])
    if t and (not scanAt or t > scanAt) then scanAt = t end
  end
  scanAt = scanAt or (P.LastScanTime and P.LastScanTime())
  if scanAt and P.DayOf then return math.max(0, P.Today() - P.DayOf(scanAt)) end
end

-- ---------------------------------------------------------------- Browse: every recipe you don't know
-- The whole map for a profession: every recipe this character doesn't know yet, with where it comes from.
-- Left out: a specialisation you passed on, and a pattern you can't get at all (only the other faction
-- sells or rewards it, it binds when picked up, and none is on the auction house).
--   mode "now" (learnable at your skill) / "all";  src "any" / "trainer" / "vendor" / "drop" / "quest"
--   sort "skill" (low to high, then profit) / "profit" (most first)
local BROWSE_SRC = { trainer = { trainer = true }, vendor = { vendor = true }, drop = { drop = true, ah = true, pattern = true }, quest = { quest = true } }
local function BindsOnPickup(itemID)
  if not itemID then return nil end
  local f = (C_Item and C_Item.GetItemInfo) or ns.GetItemInfo
  local ok, name, _, _, _, _, _, _, _, _, _, _, _, _, bind = pcall(f, itemID)
  if not (ok and name) then return nil end
  return bind == 1
end
function E.Browse(line, mode, src, sort)
  local key = table.concat({ Standing(line), tostring(mode), tostring(src), tostring(sort) }, "|")
  return Keep("browse", key, function() return E.BuildBrowse(line, mode, src, sort) end)
end
function E.BuildBrowse(line, mode, src, sort)
  local skill = ns.Professions.Skill(line) or 0
  local out = { hidden = 0 }
  for _, spellID in ipairs(E.RecipesFor(line)) do
    if ns.Professions.KnownDifficulty(line, spellID) == nil then
      local learn = E.LearnInfo(line, spellID, skill)
        or { kind = "unknown", source = "unknown", where = "", skill = E.MinSkill(spellID) }
      local spec = ns.SpecData and ns.SpecData[line] and E.RecipeSpec(line, spellID, learn)
      local st = spec and E.SpecStatus(spec)
      local unobtainable = learn.otherFaction and not learn.ahPrice and BindsOnPickup(learn.itemID) == true
      if st == "other" or unobtainable then
        out.hidden = out.hidden + 1
      else
        local need = E.RecipeMinSkill(line, spellID) or learn.skill or 0
        local now = need <= skill and st ~= "open"
        local okSrc = (src == nil or src == "any") or (BROWSE_SRC[src] and BROWSE_SRC[src][learn.source or "unknown"])
        if (mode ~= "now" or now) and okSrc then
          local r = E.Row(line, spellID, skill)
          if r.itemID and not ns.GetItemInfo(r.itemID) then partial = true end
          r.learn, r.minSkill, r.spec, r.learnNow = learn, need, spec, now
          out[#out + 1] = r
        end
      end
    end
  end
  table.sort(out, function(a, b)
    if sort == "profit" then
      if (a.profit == nil) ~= (b.profit == nil) then return a.profit ~= nil end
      if a.profit and b.profit and a.profit ~= b.profit then return a.profit > b.profit end
      return (a.minSkill or 0) < (b.minSkill or 0)
    end
    if (a.minSkill or 0) ~= (b.minSkill or 0) then return (a.minSkill or 0) < (b.minSkill or 0) end
    return (a.profit or -math.huge) > (b.profit or -math.huge)
  end)
  return out
end

-- ---------------------------------------------------------------- Browse groups
-- What a recipe's item is for, in a word or two, so Browse can group it: food and potions by what they give
-- (read from the item's Use: text — "Agility food", "Healing potions"), gear by slot ("Wrist"), anything else
-- by the game's own item type ("Bag", "Leather"). Cached once the text is in.
local groupCache = {}
local STATS = { "Attack Power", "Spell Damage", "Healing", "Stamina", "Strength", "Agility", "Intellect", "Spirit", "Armor",
  "Fishing", "Defense", "Critical", "Hit", "Resistance" }
local function StatIn(text)
  for _, st in ipairs(STATS) do if text:find(st) then return st end end
  if text:find("mana every") or text:find("[Mm]ana per 5") then return "Mana regen" end
  if text:find("[Hh]ealth every") then return "Health regen" end
end
local function UseText(itemID)
  if not (C_Item and C_Item.GetItemSpell) then return nil end
  local ok, _, spellID = pcall(C_Item.GetItemSpell, itemID)
  if not (ok and spellID) then return nil end
  local ok2, d = pcall(function() return C_Spell and C_Spell.GetSpellDescription and C_Spell.GetSpellDescription(spellID) end)
  if ok2 and type(d) == "string" and d ~= "" then return d end
end
function E.BrowseGroup(itemID)
  if not itemID then return "Other" end
  if groupCache[itemID] then return groupCache[itemID] end
  local classID, typeName, subName, equipLoc
  if C_Item and C_Item.GetItemInfoInstant then
    local ok, _, t, st, eq, _, c = pcall(C_Item.GetItemInfoInstant, itemID)
    if ok then typeName, subName, equipLoc, classID = t, st, eq, c end
  end
  local g, final = nil, true
  if classID == 2 or classID == 4 then
    local slot = equipLoc and equipLoc ~= "" and _G[equipLoc]
    g = slot or subName or "Gear"
  elseif classID == 0 then
    local d = UseText(itemID)
    if not d then
      g, final = subName or "Consumables", false -- the Use: text isn't loaded yet: ask again next time
    else
      local well = d:find("[Ww]ell [Ff]ed") or d:find("[Ss]pend at least")
      local stat = StatIn(d)
      local sub = (subName or ""):lower()
      if well then g = stat and (stat .. " food") or "Well Fed food"
      elseif sub:find("food") or d:find("must remain seated") then
        g = d:find("[Mm]ana") and (d:find("[Hh]ealth") and "Health & mana food" or "Drinks") or "Plain food"
      elseif d:find("[Rr]estores %d+ to %d+ health") or d:find("[Hh]eals") then g = "Healing potions"
      elseif d:find("[Rr]estores %d+ to %d+ mana") then g = "Mana potions"
      elseif stat then g = stat .. (sub:find("elixir") and " elixirs" or " consumables")
      else g = subName or "Consumables" end
    end
  else
    g = subName or typeName or "Other"
  end
  if final then groupCache[itemID] = g end
  return g
end

-- skill bands for Browse (the trainer ranks)
E.BROWSE_BANDS = { { 1, 74, "Apprentice" }, { 75, 149, "Journeyman" }, { 150, 224, "Expert" }, { 225, 299, "Artisan" }, { 300, 9999, "300+" } }
function E.BrowseBand(skill)
  for i, b in ipairs(E.BROWSE_BANDS) do if (skill or 0) >= b[1] and (skill or 0) <= b[2] then return i, b end end
  return 1, E.BROWSE_BANDS[1]
end

-- ---------------------------------------------------------------- Waylaid Crates
-- A Waylaid Crate is filled with ONE of several bundles (10 Silver Bar or 20 Iron Bar…). For each kind of crate
-- in your bags: what each bundle would cost you (what you already have counts as free; the rest at live
-- listings if the AH was just read, else your last scan), cheapest first. What goes in each crate comes from
-- NaowhForever's crate data (read live, nothing copied).
function E.CrateData()
  local nf = _G.NaowhForever
  return nf and type(nf.WaylaidCrates) == "table" and nf.WaylaidCrates or nil
end
-- Craftsman's Writs work the same way: each asks for one item (NaowhForever's writ data). Make it or buy it.
function E.WritData()
  local nf = _G.NaowhForever
  return nf and type(nf.WritRequests) == "table" and nf.WritRequests or nil
end
function E.Crates(ladders)
  local data, writs = E.CrateData(), E.WritData()
  local out = {}
  if not (data or writs) then out.noData = true; return out end
  ladders = ladders or (ns.AH and ns.AH.ladders) or {}
  local all = {}
  for crateID, bundles in pairs(data or {}) do all[#all + 1] = { crateID, bundles, false } end
  for writID, itemID in pairs(writs or {}) do
    if type(itemID) == "number" then all[#all + 1] = { writID, { { itemID, 1 } }, true } end
  end
  for _, entry in ipairs(all) do
    local crateID, bundles, isWrit = entry[1], entry[2], entry[3]
    -- your crates on this character: bags, bank and mailbox (they all need filling)
    local inBags = ns.GetItemCount(crateID) or 0
    local inBank = math.max(0, (ns.Inventory.Have(crateID) or 0) - inBags)
    local inMail = ns.Inventory.InMail(crateID) or 0
    local n = inBags + inBank + inMail
    if n > 0 then
      local c = { crateID = crateID, count = n, inBags = inBags, inBank = inBank, inMail = inMail,
        options = {}, kind = "crate", crate = true, itemID = crateID, writ = isWrit or nil }
      for _, b in ipairs(bundles) do
        local id, per = b[1], b[2]
        local need = per * n
        -- what you already have, wherever it is: bags, bank, this character's mailbox, your other characters
        local bags = ns.GetItemCount(id) or 0
        local bank = math.max(0, (ns.Inventory.Have(id) or 0) - bags)
        local mail = ns.Inventory.InMail(id) or 0
        local alts, altList = ns.Inventory.OnAlts(id)
        local have = bags + bank + mail + (alts or 0)
        local short = math.max(0, need - have)
        local o = { itemID = id, per = per, need = need, have = have, bags = bags, bank = bank, mail = mail,
          alts = alts or 0, altList = altList, short = short }
        local L = ladders[id]
        if short == 0 then o.cost = 0
        elseif L and L.tiers and #L.tiers > 0 and (time() - (L.time or 0)) <= 120 then
          local cost, got = E.LadderCost(L.tiers, short)
          o.cost, o.live = cost, true
          if got < short then o.notEnough = true; o.cost = nil end
        else
          local p = ns.Prices.Get(id)
          local unit = p and (p.buy or p.latest)
          o.unit = unit
          o.cost = unit and unit * short or nil
        end
        -- what this bundle really uses up: what you buy + what the ones you already own are worth (using 10
        -- Silver Bar you own instead of buying 20 cheap Iron Bar isn't free — you could sell the silver)
        local p = ns.Prices.Get(id)
        local worth = p and (p.sell or p.latest) or 0
        o.uses = o.cost and (o.cost + math.min(o.have, need) * worth) or nil
        c.options[#c.options + 1] = o
      end
      -- least to BUY first (so once you've bought one bundle it stays the pick — it never flips to buying a
      -- second kind), then, when it's a tie (you have enough of several), the one that uses up the least value
      table.sort(c.options, function(a, b)
        if (a.cost == nil) ~= (b.cost == nil) then return a.cost ~= nil end
        if (a.cost or 0) ~= (b.cost or 0) then return (a.cost or 0) < (b.cost or 0) end
        return (a.uses or 0) < (b.uses or 0)
      end)
      c.best = c.options[1]
      c.buy = c.best and c.best.short > 0 and c.best.cost or nil -- the Buy button never pays more than this
      local cp = ns.Prices.Get(crateID)
      c.cratePrice = cp and cp.latest or nil
      -- a writ's item you could craft instead: the recipe (one you know first) and what its mats cost
      if isWrit and c.best and ns.Tooltip and ns.Tooltip.PickRecipe then
        local okP, spell, line, known = pcall(ns.Tooltip.PickRecipe, c.best.itemID)
        if okP and spell then
          local okC, each = pcall(E.RecipeCost, spell, 0)
          c.make = { spell = spell, line = line, known = known, each = okC and each or nil,
            cost = okC and each and each * c.best.short or nil }
        end
      end
      out[#out + 1] = c
    end
  end
  -- crates first, then writs
  table.sort(out, function(a, b)
    if (a.writ ~= nil) ~= (b.writ ~= nil) then return a.writ == nil end
    return a.crateID < b.crateID
  end)
  return out
end

-- ---------------------------------------------------------------- patterns to buy
-- Patterns on your last scan for recipes this character doesn't know yet, where the item it makes turns a
-- profit. Learnable now first (most profit each first), then the ones that need more skill (or a spec).
-- A spec you passed on never shows. Buy: up to 10% over the scan's cheapest, one per click.
E.PATTERN_OVER = 1.10
function E.PatternDeals()
  local out = {}
  local newest = E.ScanAgeDays()
  for _, prof in ipairs(ns.Professions.List()) do
    local line, skill = prof.line, prof.skill or ns.Professions.Skill(prof.line) or 0
    -- a profession whose window you haven't opened yet: we don't know what you know, so it's left out
    local scanned = ns.Professions.Scanned(line)
    if not scanned then out.unscanned = (out.unscanned or 0) + 1 end
    for _, spellID in ipairs(scanned and E.RecipesFor(line) or {}) do
      if ns.Professions.KnownDifficulty(line, spellID) == nil then
        local learn = E.LearnInfo(line, spellID, skill)
        local sc = ns.RecipeScrolls and ns.RecipeScrolls[spellID]
        local patternID = (learn and learn.kind ~= "trainer" and learn.itemID) or (sc and sc[1])
        local p = patternID and ns.Prices.Get(patternID)
        if p and p.latest and p.latest > 0 and (newest == nil or (p.ageDays or 0) <= newest) then
          local row = E.Row(line, spellID, skill)
          if row and not row.noItem and not row.missing and row.profit and row.profit > 0 then
            local spec = ns.SpecData and ns.SpecData[line] and E.RecipeSpec(line, spellID, learn)
            local st = spec and E.SpecStatus(spec)
            if st ~= "other" then
              local need = E.RecipeMinSkill(line, spellID) or (learn and learn.skill) or 0
              local d = { kind = "pattern", pattern = true, itemID = patternID, line = line, spellID = spellID, row = row,
                price = p.latest, listed = p.listed, profit = row.profit, skill = skill, need = need,
                spec = spec, specOpen = st == "open", learn = learn,
                payback = math.ceil(p.latest / row.profit), buy = math.floor(p.latest * E.PATTERN_OVER),
                sells = E.IsMover(row.sale), sale = row.sale }
              d.now = need <= skill and st ~= "open"
              d.owned = (ns.GetItemCount and ns.GetItemCount(patternID) or 0) > 0
              out[#out + 1] = d
            end
          end
        end
      end
    end
  end
  -- the best ones first (so the list's cap never cuts a good one), then shown by the skill they need, lowest first
  table.sort(out, function(a, b) return a.profit > b.profit end)
  while #out > ns.TOP_N do table.remove(out) end
  table.sort(out, function(a, b)
    if a.need ~= b.need then return a.need < b.need end
    return a.profit > b.profit
  end)
  return out
end

function E.DisenchantDeals()
  local P = ns.Prices
  if deCache and deVersion == P.version and time() - deAt < 60 then return deCache end
  local out, waiting = {}, 0
  local close = {} -- the best of what didn't make it (kept small: a running top few)
  local ok, db = pcall(function() return Auctionator.Database.db end)
  if ok and type(db) == "table" then
    local instant = C_Item and C_Item.GetItemInfoInstant or GetItemInfoInstant
    -- only items on your last full scan count (older listings are likely gone). The scan's day, not the
    -- newest day any item was seen: one item you searched today must not hide yesterday's whole scan.
    local newest = E.ScanAgeDays()
    if not newest then
      for key in pairs(db) do
        local info = tonumber(key) and P.Get(tonumber(key))
        if info and info.ageDays and (not newest or info.ageDays < newest) then newest = info.ageDays end
      end
    end
    for key in pairs(db) do
      local itemID = tonumber(key)
      local cls = itemID and instant and select(6, instant(itemID))
      -- with the game's instant lookup, an item it doesn't know at all (cls nil) is skipped too
      if itemID and (cls == 2 or cls == 4 or (cls == nil and not instant)) then
        local info = P.Get(itemID)
        if info and info.latest and (newest == nil or (info.ageDays or 99) <= newest) then
          if not ns.GetItemInfo(itemID) then
            local asked = requested[itemID]
            if not asked then
              requested[itemID] = time()
              if C_Item and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, itemID) end
              waiting = waiting + 1
            elseif time() - asked < E.DE_LOAD_WAIT then
              waiting = waiting + 1
            end
          else
            local de = ns.Sales.Disenchant(itemID)
            if de and not de.unpriced and de.value > 0 then
              local price = info.latest
              local profit = de.value - price
              local spread = E.DeSpread(de)
              local batchMax
              if profit >= E.DE_MIN_PROFIT and profit >= price * E.DE_MIN_MARGIN then
                -- the batch rule as a price: the most you can pay and still have a batch of 10 win 90% of the time
                -- worked out once per item and mat prices (rebuilds while item details load don't redo it)
                local key = itemID .. ":" .. de.value
                batchMax = batchMaxCache[key] or E.DeBatchMax(de, E.DE_BATCH, E.DE_BATCH_SAFE)
                batchMaxCache[key] = batchMax
              end
              if not (batchMax and price <= batchMax) then
                if #close < E.DE_CLOSE or profit > close[#close].profit then
                  close[#close + 1] = { itemID = itemID, price = price, value = de.value, profit = profit, margin = profit / price,
                    de = de, info = info, kind = "de", close = true, maxBuy = 0, lossChance = E.DeLossChance(de, price) }
                  table.sort(close, function(x, y) return x.profit > y.profit end)
                  if #close > E.DE_CLOSE then table.remove(close) end
                end
              end
              if batchMax and price <= batchMax then
                out[#out + 1] = { itemID = itemID, price = price, value = de.value, profit = profit, margin = profit / price,
                  buy = nil, -- set below: the Buy button never pays more than maxBuy
                  de = de, info = info, kind = "de", lossChance = E.DeLossChance(de, price), spread = spread,
                  batchWin = E.DeBatchWin(de, price, E.DE_BATCH),
                  -- the most you'd pay and still clear every bar (what the live check and Buy go by)
                  maxBuy = math.floor(math.min(de.value - E.DE_MIN_PROFIT, de.value / (1 + E.DE_MIN_MARGIN), batchMax)) }
              end
            end
          end
        end
      end
    end
  end
  table.sort(out, function(x, y) return x.profit > y.profit end)
  while #out > ns.TOP_N do table.remove(out) end
  for _, d in ipairs(out) do d.buy = d.maxBuy end
  out.waiting = waiting
  out.close = close
  deCache, deVersion, deAt = out, P.version, time()
  return out
end
function E.InvalidateDeals() deCache = nil end
-- Find deals asked the game for item details: how many it's still waiting on (gives up after DE_LOAD_WAIT)
function E.DeLoadLeft()
  local n, now = 0, time()
  for itemID, asked in pairs(requested) do
    if now - asked < E.DE_LOAD_WAIT and not ns.GetItemInfo(itemID) then n = n + 1 end
  end
  return n
end
-- the chance ONE disenchant is worth less than you paid (each result and amount, amounts even across min–max).
-- The list goes by the average; this says how often a single one comes up short.
function E.DeLossChance(de, price)
  local lose = 0
  for _, m in ipairs(de.mats) do
    if m.chance > 0 and m.price then
      local lo, hi = m.min or math.floor(m.avg), m.max or math.ceil(m.avg)
      local n = hi - lo + 1
      for q = lo, hi do
        if q * m.price * ns.AH_CUT < price then lose = lose + m.chance / n end
      end
    end
  end
  return lose
end

-- ---------------------------------------------------------------- At the trainer
-- Everything the open trainer will teach you now (that you don't know), priced:
--   "profit": most profit per craft first, with how many crafts pay back the training cost
--   "skill":  cheapest skill-ups first = (training cost + what a craft loses) per expected point
-- Rows that lose money AND give no skill-up are marked notWorth (shown last, grayed).
function E.TrainerRows(line, mode)
  local t = ns.Professions.trainer
  if not (t and t.line == line) then return nil end
  local skill = ns.Professions.Skill(line) or 0
  local out = {}
  for spellID, s in pairs(t.services) do
    if s.kind == "available" and ns.RecipeData[spellID] and ns.Thresholds[spellID] then
      local row = E.Row(line, spellID, skill)
      if not row.known then
        row.trainCost, row.trainSpell = s.cost or 0, spellID
        row.learn = { kind = "trainer", source = "trainer", where = "", price = s.cost, skill = s.skill }
        if row.profit and row.profit > 0 then row.payback = math.max(1, math.ceil(row.trainCost / row.profit)) end
        if row.chance > 0 then
          row.costPerPoint = (row.trainCost + math.max(0, -(row.profit or 0))) / row.chance
        end
        row.notWorth = not ((row.profit and row.profit > 0) or row.chance > 0)
        out[#out + 1] = row
      end
    end
  end
  table.sort(out, function(a, b)
    if a.notWorth ~= b.notWorth then return not a.notWorth end
    if mode == "skill" then
      if (a.costPerPoint ~= nil) ~= (b.costPerPoint ~= nil) then return a.costPerPoint ~= nil end
      if a.costPerPoint and b.costPerPoint and a.costPerPoint ~= b.costPerPoint then return a.costPerPoint < b.costPerPoint end
    end
    return (a.profit or -math.huge) > (b.profit or -math.huge)
  end)
  return out
end

-- ---------------------------------------------------------------- Profession report
-- Which crafting profession makes the most money in each skill bracket, from usual prices (not
-- today's cheapest listing), so one cheap dump or one fluke item can't make a profession look good.
--   sell  = what the item usually bottoms out at (median of its daily lows; never above the usual high)
--   mats  = the conservative buy price (the higher of today's and usual)
--   needs 5+ days of scans of the product; bind-on-pickup items don't count
--   weight: your proven seller 1, your known bad seller 0.1, thin market (listed on under half the
--           scan days, or ~1–2 listed) 0.5, flooded (2× the usual number listed) × 0.75
--   cell  = the middle profit of the 5 best recipes (best = ranked by profit × weight, so hard-to-sell
--           items rank lower; the number itself is a real profit per craft, not a weighted one)
E.REPORT_BANDS = { { 1, 74, "1–75" }, { 75, 149, "75–150" }, { 150, 224, "150–225" }, { 225, 300, "225–300" } }
E.REPORT_LINES = { 171, 164, 333, 202, 165, 197, 185, 129 }
E.REPORT_MIN_DAYS = 5
-- the skill a recipe really starts at. The game data often leaves "orange" at a placeholder 1
-- (Shadoweave Robe: 1 / 195 / 210 / 225) — then use the learn requirement (trainer / pattern /
-- Wowhead data), else 10 below yellow.
function E.RecipeMinSkill(line, spellID)
  local th = ns.Thresholds[spellID]
  if not th then return 1 end
  if th[1] and th[1] > 1 then return th[1] end
  local yellow = th[2] or 1
  -- a learn requirement only counts if it's believable: at most 45 below where it turns yellow
  local function fits(v) return v and v > 1 and v <= yellow and yellow - v <= 45 end
  local ok, learn = pcall(E.LearnInfo, line, spellID, 0)
  if ok and learn and fits(learn.skill) then return learn.skill end
  local t = ns.Professions.TrainerInfo(line, spellID)
  if t and fits(t.skill) then return t.skill end
  return math.max(1, yellow - 10)
end

local reportCache, reportVersion, reportAt
function E.ProfessionReport()
  local P = ns.Prices
  if reportCache and reportVersion == P.version and time() - reportAt < 120 then return reportCache end
  -- pass 1: every sellable product, and how many scan days there are at most
  local cand, scanDays = {}, 0
  for spellID, data in pairs(ns.RecipeData) do
    local th = ns.Thresholds[spellID]
    local out = data.output and data.output.itemID
    if th and out then
      local info = P.Get(out)
      if info then
        scanDays = math.max(scanDays, info.days or 0)
        cand[#cand + 1] = { spellID = spellID, line = data.skillLine, itemID = out, skill = E.RecipeMinSkill(data.skillLine, spellID), info = info }
      end
    end
  end
  local grid = { bands = E.REPORT_BANDS, scanDays = scanDays, lines = {} }
  for _, line in ipairs(E.REPORT_LINES) do grid.lines[line] = {} end
  for _, c in ipairs(cand) do
    local cells = grid.lines[c.line]
    local info = c.info
    local bind = select(14, ns.GetItemInfo(c.itemID))
    if cells and info.days >= E.REPORT_MIN_DAYS and bind ~= 1 then
      local band
      for i, b in ipairs(E.REPORT_BANDS) do if c.skill >= b[1] and c.skill <= b[2] then band = i end end
      local row = band and E.Row(c.line, c.spellID, 0)
      if row and row.cost then
        local sell = math.min(info.usualLow or info.typical, info.typical)
        local sale = row.sale
        if sale and sale.status == "proven" and sale.mean then sell = math.min(sell, sale.mean) end
        local profit = sell * ns.AH_CUT * (row.yield or 1) - row.cost - (row.depositLoss or 0) * (row.yield or 1)
        local active = scanDays > 0 and info.days / scanDays or 1
        local thin = active < 0.5 or (info.usualListed and info.usualListed < 3) or false
        local flooded = info.listed and info.usualListed and info.listed >= 2 * info.usualListed and info.listed >= 6 or false
        local weight
        if sale and sale.status == "proven" then weight = 1
        elseif sale and sale.status == "slow" then weight = 0.1
        else weight = thin and 0.5 or 1 end
        if flooded then weight = weight * 0.75 end
        cells[band] = cells[band] or { recipes = {} }
        table.insert(cells[band].recipes, { row = row, sell = sell, mats = row.cost, profit = profit, score = profit * (profit > 0 and weight or 1),
          thin = thin, flooded = flooded, proven = sale and sale.status == "proven", slow = sale and sale.status == "slow", info = info })
      end
    end
  end
  for _, cells in pairs(grid.lines) do
    for _, cell in pairs(cells) do
      table.sort(cell.recipes, function(a, b) return a.score > b.score end)
      local top, thinCount = {}, 0
      for i = 1, math.min(5, #cell.recipes) do
        top[i] = cell.recipes[i]
        if cell.recipes[i].thin then thinCount = thinCount + 1 end
      end
      local byProfit = {}
      for i, e in ipairs(top) do byProfit[i] = e end
      table.sort(byProfit, function(a, b) return a.profit < b.profit end)
      local n = #byProfit
      if n > 0 then
        local mid = byProfit[math.floor((n + 1) / 2)] -- the middle one (lower middle for an even count)
        cell.value, cell.middle = mid.profit, mid
        cell.bestProfit = byProfit[n].profit
      end
      cell.n = #cell.recipes
      cell.thin = n > 0 and thinCount * 2 > n
    end
  end
  -- leader of each bracket
  grid.best = {}
  for b = 1, #E.REPORT_BANDS do
    local bestLine, bestV
    for line, cells in pairs(grid.lines) do
      local v = cells[b] and cells[b].value
      if v and v > 0 and (not bestV or v > bestV) then bestLine, bestV = line, v end
    end
    grid.best[b] = bestLine
  end
  reportCache, reportVersion, reportAt = grid, P.version, time()
  return grid
end

-- the Deals list (the side panel on the auction house): flips or cheap mats, only what you can
-- afford with the gold on this character (unless you asked to see all), up to 50.
-- returns list, how many were left out for gold, your gold
-- ---------------------------------------------------------------- craft & vendor (2026-11-16)
-- Buy the mats on the AH, craft, sell to a merchant: the merchant's price never moves, so the only risk is
-- the mats getting dearer as you buy deeper. So it walks the live listings craft by craft and stops at the
-- first craft that would earn less than the margin: that's how many to make. Every known recipe, every
-- profession, most profit first.
E.VENDOR_MIN_MARGIN = 0.05 -- each craft must clear 5% of what the merchant pays …
E.VENDOR_MIN_COPPER = 20   -- … and at least 20c
E.VENDOR_MAX_CRAFTS = 200
function E.VendorFlips(ladders)
  ladders = ladders or (ns.AH and ns.AH.ladders) or {}
  local out = {}
  for line, set in pairs(ns.char and ns.char.known or {}) do
    local skill = ns.Professions.Skill(line) or 0
    for spellID in pairs(set) do
      local data = ns.RecipeData[spellID]
      local itemID = data and type(data.output) == "table" and data.output.itemID or nil
      local vend = itemID and ns.Prices.VendorSell(itemID)
      if vend and vend > 0 then
        local yield = data.output.quantity or 1
        local value = vend * yield
        local fixed, ok, live = 0, true, true
        local mats = {}
        for _, r in ipairs(data.reagents or {}) do
          if ns.Vendor.IsVendorItem(r.itemID) then
            local p = ns.Vendor.Price(r.itemID)
            if not p then ok = false break end
            fixed = fixed + p * r.quantity
          else
            local lad = ladders[r.itemID]
            if lad and lad.tiers and #lad.tiers > 0 and not lad.failed then
              mats[#mats + 1] = { itemID = r.itemID, qty = r.quantity, tiers = lad.tiers, ti = 1, left = lad.tiers[1].qty or 0, spent = 0, bought = 0 }
            else
              local info = ns.Prices.Get(r.itemID)
              if not (info and info.buy) then ok = false break end
              mats[#mats + 1] = { itemID = r.itemID, qty = r.quantity, flat = info.buy, spent = 0, bought = 0 }
              live = false
            end
          end
        end
        if ok and #mats > 0 then
          local minProfit = math.max(E.VENDOR_MIN_COPPER, value * E.VENDOR_MIN_MARGIN)
          -- cost of the next craft's mats (nil = not enough listed)
          local function NextCraft(commit)
            local cost, parts = fixed, {}
            for i, m in ipairs(mats) do
              local need, c = m.qty, 0
              if m.flat then c = m.flat * need
              else
                local ti, left = m.ti, m.left
                while need > 0 do
                  local t = m.tiers[ti]
                  if not t then return nil end
                  local take = math.min(need, left)
                  c = c + take * t.price
                  need, left = need - take, left - take
                  if left <= 0 then ti = ti + 1; left = m.tiers[ti] and (m.tiers[ti].qty or 0) or 0 end
                end
                if commit then m.ti, m.left = ti, left end
              end
              parts[i] = c
              cost = cost + c
            end
            if commit then for i, m in ipairs(mats) do m.spent = m.spent + parts[i]; m.bought = m.bought + m.qty end end
            return cost, parts
          end
          local first, firstParts = NextCraft(false)
          if first and value - first >= minProfit then
            local f = { spellID = spellID, line = line, itemID = itemID, yield = yield, value = value, live = live,
              each = value - first, firstCost = first, mats = mats, fixed = fixed }
            -- the main mat (biggest share of the cost): the price it pays up to
            local main, mainCost = nil, -1
            for i, m in ipairs(mats) do if firstParts[i] > mainCost then main, mainCost = m, firstParts[i] end end
            f.mainID = main.itemID
            f.breakEven = math.floor((value - minProfit - (first - mainCost)) / main.qty)
            if live then
              local n, total = 0, 0
              while n < E.VENDOR_MAX_CRAFTS do
                local c = NextCraft(false)
                if not c or value - c < minProfit then break end
                NextCraft(true)
                n, total = n + 1, total + (value - c)
              end
              f.n, f.total = n, total
            else
              f.total = f.each -- one craft at the last scan's prices: check live at the AH
            end
            local cast = E.CastSeconds(spellID) or 3
            local secs = (f.n or 1) * (cast + 0.5) + 20 -- casting + a little for buying and selling
            f.secs = secs
            f.perHour = f.total / secs * 3600
            local color = E.Color(line, spellID, skill)
            f.skillUp = color ~= E.GREY and color ~= E.RED
            out[#out + 1] = f
          end
        end
      end
    end
  end
  -- most profit first; ones checked against live listings before last-scan guesses
  table.sort(out, function(a, b)
    if a.live ~= b.live then return a.live end
    if a.total ~= b.total then return a.total > b.total end
    return a.spellID < b.spellID
  end)
  return out
end

-- a "mover": it has proven it sells for you — 3+ sold and at least half of what you posted
E.MOVER_MIN_SOLD = 3
E.MOVER_MANY_SOLD = 20 -- this many sold counts as moving, whatever the reposts
function E.IsMover(sale)
  return sale ~= nil and sale.sold >= E.MOVER_MIN_SOLD and ((sale.rate or 0) >= 0.5 or sale.sold >= E.MOVER_MANY_SOLD)
end

-- ---------------------------------------------------------------- specialisations
-- Some recipes need a specialisation (Tribal Leatherworking, Armorsmith, Gnomish Engineering…). Those stay off
-- the main path until you have it; the ones for a spec you passed on (you took a different one) don't show at all.
function E.Spec(spell)
  if not spell then return nil end
  for line, list in pairs(ns.SpecData or {}) do
    for _, sp in ipairs(list) do if sp.spell == spell then sp.line = line; return sp end end
  end
end
function E.HasSpell(spell)
  for _, f in ipairs({ _G.IsPlayerSpell, _G.IsSpellKnown, C_SpellBook and C_SpellBook.IsSpellKnown }) do
    if f then local ok, v = pcall(f, spell); if ok and v then return true end end
  end
  return false
end
-- "mine" (you have it), "other" (you took a different one, so it's closed to you) or "open"
function E.SpecStatus(sp)
  if E.HasSpell(sp.spell) then return "mine" end
  for _, o in ipairs(ns.SpecData[sp.line] or {}) do
    if o.spell ~= sp.spell and o.group == sp.group and E.HasSpell(o.spell) then return "other" end
  end
  local need = sp.requires and E.Spec(sp.requires)
  if need and E.SpecStatus(need) == "other" then return "other" end
  return "open"
end
local function SpellName(spell)
  local ok, n = pcall(function() return (C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(spell)) or (GetSpellInfo and GetSpellInfo(spell)) end)
  return ok and n or nil
end
-- a pattern's tooltip says "Requires Tribal Leatherworking": read once (saved), so it matches Forever
local specAsked = {}
function E.SpecFromItem(line, itemID)
  local list = ns.SpecData and ns.SpecData[line]
  if not (list and itemID) then return nil end
  ns.db.specReq = ns.db.specReq or {}
  local saved = ns.db.specReq[itemID]
  if saved ~= nil then return saved or nil end
  if not (C_TooltipInfo and C_TooltipInfo.GetItemByID) then return nil end
  local info = (C_Item and C_Item.GetItemInfo) or ns.GetItemInfo
  local okInfo, loaded = pcall(info, itemID)
  if not (okInfo and loaded) then
    if not specAsked[itemID] then
      specAsked[itemID] = true
      if C_Item and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, itemID) end
    end
    if ns.UI then ns.UI.waitingForItems = true end
    partial = true
    return nil
  end
  local ok, data = pcall(C_TooltipInfo.GetItemByID, itemID)
  if not (ok and data and data.lines and #data.lines > 0) then return nil end
  local prefix = (type(ITEM_REQ_SKILL) == "string" and ITEM_REQ_SKILL:match("^(.-)%%s")) or "Requires "
  local found = false
  for _, l in ipairs(data.lines) do
    local t = l.leftText
    if type(t) == "string" and t:sub(1, #prefix) == prefix then
      local rest = t:sub(#prefix + 1)
      for _, sp in ipairs(list) do
        local n = SpellName(sp.spell)
        if rest == sp.name or (n and rest == n) then found = sp.spell end
      end
    end
  end
  ns.db.specReq[itemID] = found
  return found or nil
end
function E.RecipeSpec(line, spellID, learn)
  local w = WowheadEntry(line, spellID)
  local id = (w and tonumber(w.spec)) or E.SpecFromItem(line, learn and learn.itemID)
  return E.Spec(id)
end
-- the next rank to train (Artisan…) once you're able to: from NaowhForever's Forever data
function E.NextRank(line)
  -- MMC's own rank list (Data/Ranks.lua): works with or without Naowh
  local ranks = ns.RankData and ns.RankData[line]
  if type(ranks) ~= "table" then return nil end
  local max
  for _, p in ipairs(ns.Professions.List()) do if p.line == line then max = p.max end end
  local skill = ns.Professions.Skill(line) or 0
  if not max or max <= 0 then return nil end
  for _, rk in ipairs(ranks) do
    if (rk.cap or 0) > max then
      if skill < (rk.skill or 0) then return nil end -- not yet: keep leveling with the recipes below
      local info = { name = rk.name or rk.questName or ("skill to " .. rk.cap), cap = rk.cap, skill = rk.skill, cost = rk.cost,
        level = rk.level, book = rk.book, quest = rk.quest == true, questName = rk.questName }
      local ok, lvl = pcall(UnitLevel, "player")
      info.needLevel = rk.level and ok and type(lvl) == "number" and lvl < rk.level or false
      local who = {}
      for _, t in ipairs(rk.who or {}) do
        if ForMe(t[2]) then who[#who + 1] = { name = t[1], zone = ZoneName(t[3]), mapID = t[3], x = t[4], y = t[5], price = t[6] } end
      end
      info.who = who
      return info
    end
  end
  return nil
end

-- ---------------------------------------------------------------- specialisation: when it opens, and its quest
local function MyLevel() local ok, l = pcall(UnitLevel, "player"); return ok and type(l) == "number" and l or 0 end
local function MySide() return (UnitFactionGroup("player") or ""):sub(1, 1) end
-- the specialisation you can pick on this profession right now: level and skill are there, and nothing in that
-- group is taken yet (a master spec also needs its base spec). nil when there's none.
function E.SpecOffer(line)
  local list = ns.SpecData and ns.SpecData[line]
  if not list then return nil end
  local skill, lvl = ns.Professions.Skill(line) or 0, MyLevel()
  local groups, order = {}, {}
  for _, sp in ipairs(list) do
    sp.line = line
    if not groups[sp.group] then groups[sp.group] = {}; order[#order + 1] = sp.group end
    table.insert(groups[sp.group], sp)
  end
  for _, g in ipairs(order) do
    local opts, taken = groups[g], false
    for _, sp in ipairs(opts) do if E.SpecStatus(sp) ~= "open" then taken = true end end
    local need = opts[1].requires and E.Spec(opts[1].requires)
    if not taken and (not need or E.SpecStatus(need) == "mine")
      and lvl >= (opts[1].level or 0) and skill >= (opts[1].skill or 0) then
      return { group = g, line = line, options = opts }
    end
  end
  return nil
end
-- what one spec's quest asks of you: where to go, and each item with have / need / what the rest costs.
-- Prices: live listings you just saw (10 min), else the scan's buy price — the same rule as every mat.
function E.SpecPlan(sp)
  local q = sp and sp.quest
  if not q then return nil end
  local side = MySide()
  local function Spot(t) if type(t) == "table" then return { name = t[1], mapID = t[2], x = t[3], y = t[4] } end end
  local plan = { quest = q.name, train = q.train, note = q.note, giver = Spot(q[side] or q.A or q.H),
    items = {}, total = 0, missing = 0, unpriced = false }
  if q.first then plan.first = { text = q.first.text, at = Spot(q.first[side] or q.first.A or q.first.H) } end
  for _, it in ipairs(q.items or {}) do
    local id, need, spell = it[1], it[2], it[3]
    local bags, mail = ns.Inventory.Have(id), ns.Inventory.InMail(id)
    local have = bags + mail
    local r = { itemID = id, need = need, have = math.min(have, need), mail = mail, short = math.max(0, need - have), make = spell,
      known = spell and ns.Professions.KnownDifficulty(sp.line, spell) ~= nil or false }
    local unit = E.LiveUnit(id)
    r.live = unit ~= nil
    if not unit then local info = ns.Prices.Get(id); unit = info and info.buy end
    r.unit = unit
    if r.short > 0 then
      local L = r.live and ns.AH and ns.AH.ladders and ns.AH.ladders[id]
      if L and L.tiers then
        local c, got = E.LadderCost(L.tiers, r.short)
        if got == r.short then r.cost = c else r.notEnough = true end
      end
      if not r.cost and unit then r.cost = math.floor(unit * r.short + 0.5) end
      if r.make and r.known then r.cost = nil -- you make it: its mats are on the recipe
      elseif r.cost then plan.total = plan.total + r.cost else plan.unpriced = true end
      plan.missing = plan.missing + 1
    end
    plan.items[#plan.items + 1] = r
  end
  plan.ready = plan.missing == 0
  return plan
end
-- the next item "Buy all" should buy: missing, priced, and not one you make yourself
function E.SpecNextBuy(plan)
  for _, r in ipairs(plan and plan.items or {}) do
    if r.short > 0 and r.unit and not (r.make and r.known) then return r end
  end
end

function E.Lists(line)
  if ns.Professions.trainer then return E.BuildLists(line) end -- at a trainer: what's taught changes as you buy
  local db = ns.db or {}
  local key = table.concat({ Standing(line), tostring(db.skillSort), tostring(db.profitSort) }, "|")
  return Keep(line, key, function() return E.BuildLists(line) end)
end
function E.BuildLists(line)
  local skill = ns.Professions.Skill(line) or 0
  local out = { line = line, skill = skill, scanned = ns.Professions.Scanned(line),
    trainerSeen = ns.db.trainer[line] ~= nil or E.HasWowheadData(line), skillups = {}, maxprofit = {}, toget = {}, slow = {},
    movers = {}, highest = {} }
  local known, unknown, posted = {}, {}, {}
  for _, spellID in ipairs(E.RecipesFor(line)) do
    local row = E.Row(line, spellID, skill)
    if row.itemID and not ns.GetItemInfo(row.itemID) then partial = true end -- (its sales are looked up by name)
    if row.sale and row.sale.failed > 0 then posted[#posted + 1] = row end
    if row.known then
      if row.color ~= E.RED then known[#known + 1] = row end
    else
      unknown[#unknown + 1] = row
    end
  end

  -- Skill-ups: chance to skill up AND profitable; then cheapest skill-ups as fallback
  local good, cheap = {}, {}
  for _, r in ipairs(known) do
    if r.chance > 0 and r.profit then
      if r.profit > 0 then good[#good + 1] = r else cheap[#cheap + 1] = r end
    end
  end
  -- "surest": best chance of a skill-up first (then profit), cheapest skill-ups as fallback
  -- "profit": most profit first, every row still able to give a skill-up
  local mode = ns.db and ns.db.skillSort or "surest"
  out.skillSort = mode
  table.sort(good, mode == "profit" and ByProfit or ByColorThenProfit)
  table.sort(cheap, ByCostPerSkill)
  for _, r in ipairs(good) do if #out.skillups < ns.TOP_N then out.skillups[#out.skillups + 1] = r end end
  if mode ~= "profit" then
    for _, r in ipairs(cheap) do
      if #out.skillups < ns.TOP_N then r.fallback = true; out.skillups[#out.skillups + 1] = r end
    end
  end

  -- Profit tab (colors ignored), three views:
  --   Highest profit: everything you know that makes money, most profit per craft first
  --   Gold per hour: the same recipes, by profit for the time they take (E.Hourly); no known time or a cooldown = left out
  --   Top movers: your proven sellers (3+ sold and half of what you posted, or 20+ sold), the ones that have
  --   earned you the most first (after the cut and mats) — even when today's margin is thin or under (prices swing: they're your
  --   earners, so they stay findable; the profit shows red when it's under right now)
  local profitable, movers = {}, {}
  for _, r in ipairs(known) do
    if r.profit and r.profit > 0 then profitable[#profitable + 1] = r end
    if r.profit and E.IsMover(r.sale) then movers[#movers + 1] = r end
  end
  local function ByProfitEach(a, b) return a.profit > b.profit end
  local earned = {}
  for _, r in ipairs(movers) do earned[r] = ns.Tooltip.Earned(r) or -math.huge end
  local function ByEarned(a, b)
    -- (what's left after the cut and the mats, the number on the row: Living Shoulders brought in 167g, 17g of it earned)
    local ea, eb = earned[a], earned[b]
    if ea ~= eb then return ea > eb end
    return a.profit > b.profit
  end
  table.sort(profitable, ByProfitEach)
  table.sort(movers, ByEarned)
  for i = 1, math.min(ns.TOP_N, #profitable) do out.highest[i] = profitable[i] end
  for i = 1, math.min(ns.TOP_N, #movers) do out.movers[i] = movers[i] end
  out.profitSort = ns.db and ns.db.profitSort or "movers"
  out.maxprofit = out.profitSort == "highest" and out.highest or out.movers
  if out.profitSort == "hour" then
    local timed = {}
    for _, r in ipairs(profitable) do
      r.hourly = E.Hourly(r)
      if r.hourly then timed[#timed + 1] = r end
    end
    table.sort(timed, function(a, b)
      if a.hourly.gold ~= b.hourly.gold then return a.hourly.gold > b.hourly.gold end
      return a.spellID < b.spellID
    end)
    out.maxprofit = {}
    for i = 1, math.min(ns.TOP_N, #timed) do out.maxprofit[i] = timed[i] end
  end

  -- Recipes to get: learnable now, confirmed source, and better than what you have
  local profitBar = (#out.highest >= ns.TOP_N) and out.highest[ns.TOP_N].profit or 0
  local worstSkill = nil
  for _, r in ipairs(out.skillups) do
    local c = (-r.profit) / r.chance
    if not worstSkill or c > worstSkill then worstSkill = c end
  end
  local candidates, specRows = {}, {}
  for _, r in ipairs(unknown) do
    -- recipes whose source isn't known yet still show (tagged "Source unknown") — they'll update
    -- on their own once a source turns up (trainer visit, AH scan, Wowhead data)
    local learn = E.LearnInfo(line, r.spellID, skill)
      or { kind = "unknown", source = "unknown", where = "", skill = E.MinSkill(r.spellID) }
    local spec = ns.SpecData and ns.SpecData[line] and E.RecipeSpec(line, r.spellID, learn)
    local specState = spec and E.SpecStatus(spec)
    r.spec, r.specMine = spec, specState == "mine"
    if specState == "open" then
      -- needs a spec you don't have yet: kept aside in its own folded section, off the main path
      r.learn = learn
      r.minSkill = E.RecipeMinSkill(line, r.spellID)
      specRows[spec.spell] = specRows[spec.spell] or {}
      table.insert(specRows[spec.spell], r)
    elseif specState == "other" then
      -- you took a different spec: you can never learn this one on this character
    elseif (learn.skill or 0) <= skill and r.profit then
      r.learn = learn
      local forSkill = r.chance > 0 and (r.profit > 0 or #out.skillups < ns.TOP_N
        or (worstSkill and (-r.profit / r.chance) < worstSkill))
      local forProfit = r.profit > profitBar and not r.slow
      if forSkill or forProfit then
        r.betterFor = (forSkill and forProfit) and "Skill-ups + Profit" or (forSkill and "Skill-ups" or "Profit")
        candidates[#candidates + 1] = r
      end
    end
  end
  table.sort(candidates, function(a, b) return a.profit > b.profit end)
  -- grouped for the list (room left for the section headers):
  --   Get next   the most profitable recipe you can learn now that still gives you skill-ups
  --   brackets   the same skill brackets as "Which profession pays now", yours first, most profit first
  --   Profit only  recipes that no longer give you skill-ups (collapsed in the list)
  local keep = math.max(1, ns.TOP_N - #E.REPORT_BANDS - 2)
  local function BandOf(s)
    for i, b in ipairs(E.REPORT_BANDS) do if s >= b[1] and s <= b[2] then return i end end
    return s < E.REPORT_BANDS[1][1] and 1 or #E.REPORT_BANDS
  end
  local cur = BandOf(skill)
  local okRep, rep = pcall(E.ProfessionReport)
  local repCells = okRep and rep and rep.lines and rep.lines[line] or {}
  local nextRow
  local bands, grey = {}, {}
  for i = 1, math.min(keep, #candidates) do
    local r = candidates[i]
    r.minSkill = E.RecipeMinSkill(line, r.spellID)
    r.band = BandOf(r.minSkill)
    if r.chance > 0 and r.profit > 0 and not nextRow then nextRow = r
    elseif r.chance > 0 then bands[r.band] = bands[r.band] or {}; table.insert(bands[r.band], r)
    else grey[#grey + 1] = r end
  end
  local sections = {}
  if nextRow then sections[#sections + 1] = { key = "next", rows = { nextRow } } end
  for b = cur, 1, -1 do
    if bands[b] then
      sections[#sections + 1] = { key = "band", band = b, label = E.REPORT_BANDS[b][3], yours = b == cur,
        typical = repCells[b] and repCells[b].value or nil, rows = bands[b] }
    end
  end
  if #grey > 0 then sections[#sections + 1] = { key = "grey", rows = grey } end
  -- the next rank, once you can train it, goes first: that's the step forward
  local okRank, rank = pcall(E.NextRank, line)
  if okRank and rank then table.insert(sections, 1, { key = "rank", rank = rank, rows = {} }) end
  -- specialisation recipes last, one folded section per spec, lowest skill first
  for _, sp in ipairs(ns.SpecData and ns.SpecData[line] or {}) do
    local rows = specRows[sp.spell]
    if rows then
      table.sort(rows, function(a, b)
        local sa, sb = a.minSkill or 0, b.minSkill or 0
        if sa ~= sb then return sa < sb end
        return (a.profit or -math.huge) > (b.profit or -math.huge)
      end)
      while #rows > 15 do table.remove(rows) end
      sections[#sections + 1] = { key = "spec", spec = sp, rows = rows }
    end
  end
  out.togetSections = sections
  for _, sec in ipairs(sections) do for _, r in ipairs(sec.rows) do out.toget[#out.toget + 1] = r end end

  -- Slow sellers: everything you've had expire, worst sell rate first (then most expired) — so a bad
  -- seller never just quietly drops off the other lists
  table.sort(posted, function(a, b)
    if a.sale.rate ~= b.sale.rate then return a.sale.rate < b.sale.rate end
    return a.sale.failed > b.sale.failed
  end)
  for i = 1, math.min(ns.TOP_N, #posted) do out.slow[i] = posted[i] end

  -- at a trainer for this profession: Recipes to get becomes "what this trainer teaches you"
  out.trainerSort = ns.db and ns.db.trainerSort or "profit"
  out.trainer = E.TrainerRows(line, out.trainerSort)
  if out.trainer then out.togetNormal = out.toget; out.toget = out.trainer end
  return out
end

-- ---------------------------------------------------------------- craft panel plan
-- cost to buy q units walking a price ladder { {price=, qty=}, ... } (ascending)
function E.LadderCost(tiers, q)
  local cost, left = 0, q
  for _, t in ipairs(tiers) do
    if left <= 0 then break end
    local take = math.min(left, t.qty)
    cost = cost + take * t.price
    left = left - take
  end
  if left > 0 then return cost, q - left end -- not enough listed
  return cost, q
end

-- full plan for `qty` crafts of a row. ladders = ns.AH.ladders (may be empty)
function E.Plan(row, qty, ladders, inv)
  ladders = ladders or {}
  inv = inv or {}
  local plan = { qty = qty, mats = {}, cost = 0, estimated = false, short = false }
  for _, m in ipairs(row.mats) do
    local need = m.qty * qty
    local cached = inv[m.itemID]
    if not cached then
      local altTotal, altList = ns.Inventory.OnAlts(m.itemID)
      cached = { have = ns.Inventory.Have(m.itemID), bags = ns.GetItemCount(m.itemID) or 0, mail = ns.Inventory.InMail(m.itemID), altTotal = altTotal, altList = altList }
      cached.have0 = cached.have
      inv[m.itemID] = cached
    end
    -- how many you own that an earlier line of the box already uses (another recipe needs the same mat)
    local usedElsewhere = (cached.have0 or cached.have) - cached.have
    local have, altTotal, altList = cached.have, cached.altTotal, cached.altList
    -- bought but still in the mailbox: not to buy again (shows "In mailbox" until you take it out)
    local fromMail = math.min(cached.mail or 0, math.max(0, need - have))
    local short = math.max(0, need - have - fromMail)
    -- crafting only uses your bags: how many must come out of the bank first
    local bags = math.min(cached.bags or have, have)
    local fromBank = math.max(0, math.min(need, have) - bags)
    -- inv.spend (the Making box): what this mat uses is taken off the shared counts, so the same mat needed again
    -- further down (a part's own mats) only sees what's left
    if inv.spend then
      cached.have = math.max(0, cached.have - math.min(have, need))
      cached.bags = math.max(0, (cached.bags or 0) - math.min(bags, need))
      cached.mail = math.max(0, (cached.mail or 0) - fromMail)
    end
    local mat = { itemID = m.itemID, need = need, have = have, short = short,
      alts = altTotal, altList = altList, unit = m.unit, src = m.src, bags = bags, fromBank = fromBank, fromMail = fromMail,
      buyUnit = m.buyUnit, makeUnit = m.makeUnit, makeSpell = m.makeSpell, make = m.src == "make",
      usedElsewhere = usedElsewhere > 0 and usedElsewhere or nil }
    -- both routes possible: what making this batch's shortfall would take vs buying it
    if m.buyUnit and m.makeUnit and m.makeSpell then
      mat.dual = true
      local yield = ns.RecipeData[m.makeSpell].output.quantity or 1
      mat.makeCrafts = math.ceil(short / yield)
      local cast = E.CastSeconds(m.makeSpell)
      mat.makeSecs = cast and mat.makeCrafts * (cast + 0.3) or nil
      -- one simple comparison for this batch: buy the part on the AH, or buy its mats on the AH and
      -- make it. What you already own (here or on other characters) doesn't count either way.
      mat.makeSaves = (m.buyUnit - m.makeUnit) * short
    end
    local used = math.min(have, need) + fromMail -- bought and waiting in the mailbox is spent too
    -- what you just bought on the AH is priced at what you paid; the rest of what you own at the usual price
    local paidQty, paidUnit = ns.Inventory.Paid(m.itemID)
    if inv.spend and paidQty then paidQty = cached.paidLeft or paidQty end -- (an earlier line of the box used some of them)
    local atPaid = paidQty and math.min(used, paidQty) or 0
    if inv.spend and paidQty then cached.paidLeft = paidQty - atPaid end
    local ownedCost = (paidUnit or 0) * atPaid + (m.unit or 0) * (used - atPaid)
    mat.paidQty, mat.paidUnit = atPaid > 0 and atPaid or nil, paidUnit
    local ladder = ladders[m.itemID]
    if m.src == "make" then
      -- cheaper to craft it yourself: priced at your make cost, never bought on the AH
      mat.buyCost = m.unit * short
      mat.avg = m.unit
    elseif m.src == "vendor" then
      local price, confirmed = ns.Vendor.Price(m.itemID)
      mat.vendor, mat.vendorConfirmed = true, confirmed
      mat.types, mat.typesSeen = ns.Vendor.Types(m.itemID)
      mat.buyCost = price and price * short or nil
      mat.avg = price
      mat.atMerchant = ns.Vendor.MerchantIndex(m.itemID) ~= nil
      if short > 0 and not confirmed then plan.estimated = true end
    elseif short > 0 and ladder and ladder.failed then
      mat.buyCost = m.unit and m.unit * short or nil
      mat.avg, mat.available, mat.live, mat.estLive = m.unit, short, true, true
      plan.estimated = true
    elseif short > 0 and ladder and ladder.tiers and #ladder.tiers > 0 then
      local buyCost, got = E.LadderCost(ladder.tiers, short)
      mat.buyCost, mat.available = buyCost, got
      mat.cheapest = ladder.tiers[1].price
      mat.avg = got > 0 and buyCost / got or nil
      if got < short then mat.notEnough = true; plan.short = true end
      mat.live = true
    elseif short > 0 then
      mat.buyCost = m.unit and m.unit * short or nil
      mat.avg = m.unit
      plan.estimated = true
    else
      mat.buyCost = 0
    end
    if mat.buyCost == nil then plan.unpriced = true end
    mat.total = ownedCost + (mat.buyCost or 0)
    plan.cost = plan.cost + mat.total
    plan.mats[#plan.mats + 1] = mat
  end
  plan.value = row.value * qty
  plan.depositLoss = (row.depositLoss or 0) * (row.yield or 1) * qty
  -- station recipes: as many racks as these crafts need (a rack's window holds perStation of them)
  if row.station and row.station.window and row.stationSecs then
    plan.stations = math.max(1, math.ceil(row.stationSecs * qty / row.station.window - 1e-9))
    plan.stationCost = row.stationCost and row.stationCost * plan.stations or nil
    plan.perStation = row.perStation
    plan.station = row.station
  end
  plan.profit = (not plan.unpriced) and (plan.value - plan.cost - (plan.stationCost or 0) - plan.depositLoss) or nil
  plan.perCraft = (plan.profit and qty > 0) and plan.profit / qty or nil -- 0 left to make: no "each" (was 0 ÷ 0)
  -- mat row colors: green = near cheapest, yellow = deeper tiers but still profitable, red = past break-even
  for _, mat in ipairs(plan.mats) do
    if mat.short == 0 and mat.fromBank > 0 then mat.state = "bank"
    elseif mat.short == 0 and mat.fromMail > 0 then mat.state = "mail"
    elseif mat.short == 0 then mat.state = "have"
    elseif mat.vendor then mat.state = "vendor"
    elseif mat.make then mat.state = "make"
    elseif plan.profit and plan.profit <= 0 then mat.state = "red"
    elseif mat.live and mat.cheapest and mat.avg and mat.avg > mat.cheapest * 1.10 then mat.state = "yellow"
    else mat.state = "green" end
  end
  plan.fillCost, plan.vendorCost = 0, 0
  for _, mat in ipairs(plan.mats) do
    if mat.short > 0 then
      if mat.vendor then plan.vendorCost = plan.vendorCost + (mat.buyCost or 0)
      else plan.fillCost = plan.fillCost + (mat.buyCost or 0) end
    end
  end
  return plan
end

-- most crafts that each still add profit at the current listings; nil = no limit seen (estimates only)
function E.ProfitableUpTo(row, ladders, cap)
  cap = cap or 200
  local anyLadder = false
  for _, m in ipairs(row.mats) do if ladders and ladders[m.itemID] then anyLadder = true end end
  if not anyLadder then
    if row.profit and row.profit > 0 then return nil end
    return 0
  end
  local prev, inv = 0, {}
  for n = 1, cap do
    local plan = E.Plan(row, n, ladders, inv)
    if not plan.profit or plan.short then return n - 1 end
    if plan.profit - prev <= 0 then return n - 1 end
    prev = plan.profit
  end
  return cap
end

-- ---------------------------------------------------------------- Suit Up
-- Gear for a friend: their level, class and a one-click "lean" → the best piece for each armor slot that your
-- characters can craft (known recipes first; a better one you could learn is noted). Armor and cloaks only.
E.SUIT_LINES = { 164, 165, 197, 202 } -- Blacksmithing, Leatherworking, Tailoring, Engineering
E.SUIT_SLOTS = {
  { key = "head", label = "Head", loc = { INVTYPE_HEAD = true } },
  { key = "shoulder", label = "Shoulders", loc = { INVTYPE_SHOULDER = true } },
  { key = "back", label = "Back", loc = { INVTYPE_CLOAK = true } },
  { key = "chest", label = "Chest", loc = { INVTYPE_CHEST = true, INVTYPE_ROBE = true } },
  { key = "wrist", label = "Wrist", loc = { INVTYPE_WRIST = true } },
  { key = "hands", label = "Hands", loc = { INVTYPE_HAND = true } },
  { key = "waist", label = "Waist", loc = { INVTYPE_WAIST = true } },
  { key = "legs", label = "Legs", loc = { INVTYPE_LEGS = true } },
  { key = "feet", label = "Feet", loc = { INVTYPE_FEET = true } },
}
-- stat weights (game stat keys); every lean also counts armor a little, so plain armor still ranks
local S = {
  str = "ITEM_MOD_STRENGTH_SHORT", agi = "ITEM_MOD_AGILITY_SHORT", sta = "ITEM_MOD_STAMINA_SHORT",
  int = "ITEM_MOD_INTELLECT_SHORT", spi = "ITEM_MOD_SPIRIT_SHORT", ap = "ITEM_MOD_ATTACK_POWER_SHORT",
  sp = "ITEM_MOD_SPELL_POWER_SHORT", sd = "ITEM_MOD_SPELL_DAMAGE_DONE_SHORT", heal = "ITEM_MOD_SPELL_HEALING_DONE_SHORT",
  def = "ITEM_MOD_DEFENSE_SKILL_RATING_SHORT", armor = "RESISTANCE0_NAME",
}
E.SUIT_STAT_SHORT = { [S.str] = "Str", [S.agi] = "Agi", [S.sta] = "Sta", [S.int] = "Int", [S.spi] = "Spi", [S.ap] = "AP",
  [S.sp] = "SP", [S.sd] = "SP", [S.heal] = "Heal", [S.def] = "Def" }
local function W(t) local o = {}; for k, v in pairs(t) do o[S[k]] = v end; o[S.armor] = o[S.armor] or 0.02; return o end
local CASTER = W({ int = 1, sp = 0.9, sd = 0.9, spi = 0.6, heal = 0.6, sta = 0.4 })
E.SUIT_CLASSES = {
  { key = "WARRIOR", name = "Warrior", heaviest = function(l) return l >= 40 and 4 or 3 end, leans = {
    { key = "str", label = "Strength", w = W({ str = 1, agi = 0.5, sta = 0.5, ap = 0.45 }) },
    { key = "tank", label = "Tank", w = W({ sta = 1, def = 1, agi = 0.6, str = 0.5, armor = 0.05 }) } } },
  { key = "PALADIN", name = "Paladin", heaviest = function(l) return l >= 40 and 4 or 3 end, leans = {
    { key = "str", label = "Strength", w = W({ str = 1, agi = 0.4, sta = 0.5, int = 0.3, ap = 0.45 }) },
    { key = "sp", label = "Spell power", w = W({ sp = 1, sd = 1, int = 0.8, str = 0.5, sta = 0.5, heal = 0.5 }) } } },
  { key = "HUNTER", name = "Hunter", heaviest = function(l) return l >= 40 and 3 or 2 end, leans = {
    { key = "agi", label = "Agility", w = W({ agi = 1, ap = 0.45, sta = 0.5, int = 0.3 }) } } },
  { key = "ROGUE", name = "Rogue", heaviest = function() return 2 end, leans = {
    { key = "agi", label = "Agility", w = W({ agi = 1, str = 0.5, ap = 0.45, sta = 0.5 }) } } },
  { key = "DRUID", name = "Druid", heaviest = function() return 2 end, leans = {
    { key = "agi", label = "Feral · Agility", w = W({ agi = 1, str = 0.8, sta = 0.5, ap = 0.4 }) },
    { key = "str", label = "Feral · Strength", w = W({ str = 1, agi = 0.8, sta = 0.5, ap = 0.4 }) },
    { key = "caster", label = "Caster", w = CASTER } } },
  { key = "SHAMAN", name = "Shaman", heaviest = function(l) return l >= 40 and 3 or 2 end, leans = {
    { key = "melee", label = "Melee", w = W({ str = 1, agi = 0.7, sta = 0.5, ap = 0.45, int = 0.3 }) },
    { key = "caster", label = "Caster", w = CASTER } } },
  { key = "MAGE", name = "Mage", heaviest = function() return 1 end, leans = { { key = "caster", label = "Caster", w = CASTER } } },
  { key = "WARLOCK", name = "Warlock", heaviest = function() return 1 end, leans = { { key = "caster", label = "Caster", w = CASTER } } },
  { key = "PRIEST", name = "Priest", heaviest = function() return 1 end, leans = { { key = "caster", label = "Caster", w = CASTER } } },
}
function E.SuitClass(key) for _, c in ipairs(E.SUIT_CLASSES) do if c.key == key then return c end end return E.SUIT_CLASSES[1] end

-- item info that works on Forever (the plain GetItemInfo errored in some contexts — then every item looked "not loaded")
local suitAsked = {}
local function Pack(...) return { n = select("#", ...), ... } end
local function SuitItemInfo(itemID)
  for _, f in ipairs({ C_Item and C_Item.GetItemInfo or false, ns.GetItemInfo or false }) do
    if f then
      local r = Pack(pcall(f, itemID))
      if r[1] and r[2] then return unpack(r, 2, r.n) end
    end
  end
end
-- gear only a crafter can wear ("Requires Engineering (205)" — most goggles): a friend can't use it
local wearCache = {}
local PROF_NAMES = { Engineering = true, Blacksmithing = true, Leatherworking = true, Tailoring = true, Alchemy = true,
  Enchanting = true, Mining = true, Herbalism = true, Skinning = true, Fishing = true, Cooking = true, ["First Aid"] = true }
local function NeedsProfession(itemID)
  if wearCache[itemID] ~= nil then return wearCache[itemID] end
  if not (C_TooltipInfo and C_TooltipInfo.GetItemByID) then return false end
  local ok, data = pcall(C_TooltipInfo.GetItemByID, itemID)
  if not (ok and data and data.lines and #data.lines > 0) then return false end
  local found = false
  for _, l in ipairs(data.lines) do
    local prof = type(l.leftText) == "string" and l.leftText:match("^Requires ([%a ]+) %(%d+%)$")
    if prof and PROF_NAMES[prof] then found = true end
  end
  wearCache[itemID] = found
  return found
end
E.SuitNeedsProfession = NeedsProfession

local function ItemStats(itemID)
  local link = "item:" .. itemID
  local f = (C_Item and C_Item.GetItemStats) or GetItemStats
  if not f then return {} end
  local ok, t = pcall(f, link)
  return ok and type(t) == "table" and t or {}
end
E.ItemStats = ItemStats

-- what a Suit Up option costs to make, and (not known yet) where to learn it — worked out only when shown
function E.SuitDetail(c)
  if not c or c.cost ~= nil then return c end
  local skill = ns.Professions.Skill(c.line) or 0
  local row = E.Row(c.line, c.spellID, skill)
  c.cost = row.cost and row.cost / (row.yield or 1) or false
  if not c.known then c.learn = E.LearnInfo(c.line, c.spellID, skill) end
  return c
end

-- Who would buy this armor? Some class must be able to wear its armor type by a few levels past its required level,
-- AND care about its stats: its best stat (Stamina aside — everyone takes Stamina) must be one of that class's top
-- stats for one of its leans (weight 0.8+). Mail with Agility at level 30 fails: hunters and shamans only wear mail
-- from 40, warriors and paladins want Strength. Returns nil (fine / can't tell) or a short reason.
E.FEW_BUYERS_WINDOW = 5
function E.FewBuyers(itemID, link)
  local name, _, _, _, minLevel, _, _, _, equipLoc, _, _, classID, subclassID = SuitItemInfo(itemID)
  if not name or classID ~= 4 or not subclassID or subclassID < 1 or subclassID > 4 then return nil end
  if equipLoc == "INVTYPE_CLOAK" then return nil end
  local f = (C_Item and C_Item.GetItemStats) or GetItemStats
  local ok, stats = false, nil
  if f then ok, stats = pcall(f, link or ("item:" .. itemID)) end
  stats = ok and type(stats) == "table" and stats or {}
  local main, mainV = nil, 0
  for k, v in pairs(stats) do
    v = tonumber(v) or 0
    if E.SUIT_STAT_SHORT[k] and k ~= "ITEM_MOD_STAMINA_SHORT" and v > mainV then main, mainV = k, v end
  end
  if not main then return nil end -- no stats but Stamina (or none): can't tell, don't flag
  -- every stat that's a real part of it (at least half the top one): "of the Beast" is Agility AND Strength, and
  -- the Strength is what a warrior wants (it was flagged as "Agi on plate" — Moe, 2026-12-14)
  local big = {}
  for k, v in pairs(stats) do
    v = tonumber(v) or 0
    if E.SUIT_STAT_SHORT[k] and k ~= "ITEM_MOD_STAMINA_SHORT" and v >= 0.5 * mainV then big[#big + 1] = k end
  end
  local lvl = (minLevel or 0) + E.FEW_BUYERS_WINDOW
  for _, cls in ipairs(E.SUIT_CLASSES) do
    if subclassID <= cls.heaviest(lvl) then
      for _, lean in ipairs(cls.leans) do
        local w = lean.w
        for _, st in ipairs(big) do
          if (w[st] or 0) >= 0.8 then return nil end
          -- Attack Power goes with Strength / Agility; spell power, healing and Spirit with Intellect (casters, healers)
          if st == "ITEM_MOD_ATTACK_POWER_SHORT" and ((w.ITEM_MOD_STRENGTH_SHORT or 0) >= 0.8 or (w.ITEM_MOD_AGILITY_SHORT or 0) >= 0.8) then return nil end
          if (st == "ITEM_MOD_SPELL_POWER_SHORT" or st == "ITEM_MOD_SPELL_DAMAGE_DONE_SHORT" or st == "ITEM_MOD_SPELL_HEALING_DONE_SHORT"
            or st == "ITEM_MOD_SPIRIT_SHORT") and (w.ITEM_MOD_INTELLECT_SHORT or 0) >= 0.8 then return nil end
        end
      end
    end
  end
  local armor = ({ "cloth", "leather", "mail", "plate" })[subclassID]
  return E.SUIT_STAT_SHORT[main] .. " on " .. armor .. " at level " .. (minLevel or 0) .. ": no class that wears it then wants that"
end

-- out = { slots = { { slot, pick = c, upgrade = c } }, pending = n }; c = { spellID, line, itemID, level, score,
-- stats, cost, who, known, mine }
function E.SuitUp(level, classKey, leanKey)
  local cls = E.SuitClass(classKey)
  local lean = cls.leans[1]
  for _, l in ipairs(cls.leans) do if l.key == leanKey then lean = l end end
  local heaviest = cls.heaviest(level or 1)
  -- the professions your characters have, and who knows what
  local have, knownBy = {}, {}
  for guid, ch in pairs(ns.db.characters or {}) do
    for _, line in ipairs(E.SUIT_LINES) do
      local set = ch.known and ch.known[line]
      if set and next(set) then
        have[line] = true
        for sp in pairs(set) do
          if not knownBy[sp] or guid == ns.playerGUID then knownBy[sp] = { name = ch.name or "?", mine = guid == ns.playerGUID } end
        end
      end
    end
  end
  local out, pending = { slots = {}, pending = 0 }, 0
  local best = {}
  for _, line in ipairs(E.SUIT_LINES) do
    if have[line] then
      for _, spellID in ipairs(E.RecipesFor(line)) do
        local data = ns.RecipeData[spellID]
        local itemID = data and data.output and data.output.itemID
        if itemID then
          local name, _, quality, _, minLevel, _, _, _, equipLoc, _, _, classID, subclassID = SuitItemInfo(itemID)
          if not name then
            -- not in the game's cache yet: ask once, wait up to 15 s, then stop counting it (some recipes in the
            -- data make items Forever doesn't have — they never load)
            local asked = suitAsked[itemID]
            if not asked then
              suitAsked[itemID] = time()
              if C_Item and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, itemID) end
              pending = pending + 1
            elseif time() - asked < 15 then pending = pending + 1 end
          elseif classID == 4 and (subclassID or 0) <= cls.heaviest(math.max(level or 1, minLevel or 0)) and not NeedsProfession(itemID) then
            for _, slot in ipairs(E.SUIT_SLOTS) do
              if slot.loc[equipLoc] and (minLevel or 0) > (level or 1) then
                -- too high for them yet: remember the lowest one, so an empty slot can say what's next
                local b = best[slot.key] or {}
                best[slot.key] = b
                if not b.next or minLevel < b.next.level then b.next = { itemID = itemID, level = minLevel, line = line, spellID = spellID } end
              elseif slot.loc[equipLoc] and (subclassID or 0) <= heaviest then
                local stats, score = ItemStats(itemID), 0
                for k, v in pairs(stats) do score = score + (lean.w[k] or 0) * (tonumber(v) or 0) end
                local who = knownBy[spellID]
                local c = { spellID = spellID, line = line, itemID = itemID, level = minLevel or 0, score = score, stats = stats,
                  quality = quality, known = who ~= nil, who = who and who.name, mine = who and who.mine }
                local b = best[slot.key] or {}
                best[slot.key] = b
                b.all = b.all or {}
                b.all[#b.all + 1] = c
                local function Better(x) return not x or score > x.score or (score == x.score and c.level > x.level) end
                if c.known and Better(b.known) then b.known = c end
                if Better(b.any) then b.any = c end
              end
            end
          end
        end
      end
    end
  end
  local skillOf = function(line) return ns.Professions.Skill(line) or 0 end
  for _, slot in ipairs(E.SUIT_SLOTS) do
    local b = best[slot.key] or {}
    local pick = b.known or b.any
    -- every option for the slot: what your characters can already make first (best first), then ones to learn
    local opts = b.all or {}
    table.sort(opts, function(x, y)
      if x.known ~= y.known then return x.known end
      if x.score ~= y.score then return x.score > y.score end
      return x.level > y.level
    end)
    local s = { slot = slot, pick = pick, next = (not pick) and b.next or nil, options = opts }
    if b.known and b.any and not b.any.known and b.any.score > b.known.score then s.upgrade = b.any end
    for _, c in ipairs({ s.pick, s.upgrade }) do E.SuitDetail(c) end
    out.slots[#out.slots + 1] = s
  end
  out.pending, out.class, out.lean = pending, cls, lean
  return out
end
