-- Moe Money Crafts — your real sales from Journalator (current realm).
local _, ns = ...
local S = {}
ns.Sales = S

local function API()
  return Journalator and Journalator.API and Journalator.API.v1 and Journalator.Statistics and Journalator.API.v1
end
function S.Available() return API() ~= nil end

local cache = {}
function S.Invalidate() wipe(cache) end

local function Call(fn, name)
  local ok, v = pcall(fn, ns.CALLER, name)
  if ok then return v end
end

--[[ S.Get(itemID) -> { sold, failed, mean, last, status }
  status: "proven" (sells), "slow" (mostly expires), "unproven" (no data / mixed) ]]
function S.Get(itemID)
  if not API() then return nil end
  local name = ns.GetItemInfo(itemID)
  if not name then return nil end
  return S.GetByName(name)
end
-- the same by the item's full name: Journalator keeps "of the Wolf" versions apart ("Knight's Legguards of the Wolf")
function S.GetByName(name)
  local api = API()
  if not (api and name) then return nil end
  local hit = cache[name]
  if hit ~= nil then return hit or nil end
  local sold = Call(api.GetRealmSuccessCountByItemName, name) or 0
  local failed = Call(api.GetRealmFailureCountByItemName, name) or 0
  local info = false
  if sold > 0 or failed > 0 then
    info = { sold = sold, failed = failed }
    info.mean = Call(api.GetRealmMeanSoldByItemName, name)
    -- Journalator's average is rounded DOWN to whole copper: 4.4c bullets came out as 4c (10% low, and on 10,000
    -- bullets that's 40s). Its saved totals give the exact average and what all the sales brought in.
    local st = type(JOURNALATOR_STATISTICS) == "table" and type(JOURNALATOR_STATISTICS.Items) == "table" and JOURNALATOR_STATISTICS.Items[name]
    if type(st) == "table" then
      local total, count = 0, 0
      for _, realm in pairs(st) do
        local ts = type(realm) == "table" and realm.totalSold
        if type(ts) == "table" and tonumber(ts.count) and tonumber(ts.value) then total, count = total + ts.value, count + ts.count end
      end
      if count > 0 then info.mean, info.soldValue, info.soldCount = total / count, total, count end
    end
    info.last = Call(api.GetRealmLastSoldByItemName, name)
    local rate = sold / (sold + failed)
    info.rate = rate
    -- 20+ sold is proven even with lots of reposts (undercut, cancelled, posted again: each one counts as a
    -- "failure" — Cloudy Gustwoven Gloves sold 104 of 241 and kept making money — Moe, 2026-12-16)
    if (sold > 0 and rate >= 0.5) or sold >= 20 then info.status = "proven"
    elseif failed >= 3 and rate < 0.25 then info.status = "slow"
    else info.status = "unproven" end
  end
  cache[name] = info
  return info or nil
end

--[[ S.Posts(itemID) -> what you posted and at what price (Auctionator's posting history, oldest first),
  grouped by price: { { price = 2500, qty = 19, time = <last post at that price> }, ... } ]]
function S.Posts(itemID)
  local db = _G.AUCTIONATOR_POSTING_HISTORY
  local list = type(db) == "table" and db[tostring(itemID)]
  if type(list) ~= "table" then return nil end
  local out, byPrice = {}, {}
  for _, e in ipairs(list) do
    if type(e) == "table" and e.price then
      local g = byPrice[e.price]
      if not g then g = { price = e.price, qty = 0, time = 0 }; byPrice[e.price] = g; out[#out + 1] = g end
      g.qty = g.qty + (e.quantity or 1)
      g.time = math.max(g.time, e.time or 0)
    end
  end
  table.sort(out, function(a, b) return a.time < b.time end)
  return #out > 0 and out or nil
end

ns.On("Init", function()
  if not (Journalator and Journalator.Statistics) then return end
  local fire = ns.Debounce(1.0, function()
    S.Invalidate()
    ns.Fire("DataChanged", "sales")
  end)
  pcall(hooksecurefunc, Journalator.Statistics, "UpdateCache", fire)
end)

-- ================================================================ selling: dates, deposits, disenchant, advice

-- ---------------------------------------------------------------- your own sold / expired log (with dates)
-- Journalator only keeps totals; this keeps WHEN (from today on), per realm, by item name.
local function CleanName(name)
  return (name:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|H.-|h", ""):gsub("|h", ""):gsub("^%[", ""):gsub("%]$", ""))
end
local lastLog = {}
function S.Log(kind, name)
  if not name or not ns.db then return end
  name = CleanName(name)
  local key = kind .. name
  if lastLog[key] and GetTime() - lastLog[key] < 3 then return end -- the notice and the chat line both arrive
  lastLog[key] = GetTime()
  ns.db.saleLog = ns.db.saleLog or {}
  local realm = ns.RealmKey()
  ns.db.saleLog[realm] = ns.db.saleLog[realm] or {}
  local e = ns.db.saleLog[realm][name] or { sold = {}, expired = {} }
  ns.db.saleLog[realm][name] = e
  local list = e[kind]
  list[#list + 1] = time()
  while #list > 40 do table.remove(list, 1) end
end

-- { lastSold, soldWeek, lastExpired } for an item, or nil when nothing is logged yet
function S.Recent(itemID)
  local name = ns.GetItemInfo(itemID)
  local e = name and ns.db and ns.db.saleLog and ns.db.saleLog[ns.RealmKey()] and ns.db.saleLog[ns.RealmKey()][name]
  if not e then return nil end
  local r, week = { soldWeek = 0 }, time() - 7 * 86400
  for _, t in ipairs(e.sold or {}) do
    r.lastSold = math.max(r.lastSold or 0, t)
    if t >= week then r.soldWeek = r.soldWeek + 1 end
  end
  for _, t in ipairs(e.expired or {}) do r.lastExpired = math.max(r.lastExpired or 0, t) end
  return r
end

local N = Enum and Enum.AuctionHouseNotification
ns.RegisterEvent("AUCTION_HOUSE_SHOW_FORMATTED_NOTIFICATION", function(_, notification, text)
  if not N then return end
  if notification == N.AuctionSold then S.Log("sold", text)
  elseif N.AuctionExpired and notification == N.AuctionExpired then S.Log("expired", text) end
end)
local function Pattern(fmt) return fmt and ("^" .. fmt:gsub("%%s", "(.-)"):gsub("%.$", "%%.?") .. "$") end
local SOLD, EXPIRED = Pattern(ERR_AUCTION_SOLD_S), Pattern(ERR_AUCTION_EXPIRED_S)
ns.RegisterEvent("CHAT_MSG_SYSTEM", function(_, msg)
  if not msg then return end
  local name = SOLD and msg:match(SOLD)
  if name then S.Log("sold", name) return end
  name = EXPIRED and msg:match(EXPIRED)
  if name then S.Log("expired", name) end
end)

-- ---------------------------------------------------------------- deposits
-- The deposit is kept by the auction house when an auction expires or is cancelled (you get it back
-- when it sells). We learn the real amount from your own posts: the money that leaves right after
-- you post IS the deposit. Until then: an estimate from the item's vendor price.
S.DEFAULT_DEPOSIT_RATE = 0.15 -- share of the vendor price per item, until a real post teaches us
local posts = {}
local function OnPost(location, duration, quantity)
  local itemID
  if location and C_Item and C_Item.GetItemID then
    local ok, id = pcall(C_Item.GetItemID, location)
    if ok then itemID = id end
  end
  if itemID then posts[#posts + 1] = { itemID = itemID, qty = quantity or 1, money = GetMoney(), at = GetTime() } end
end
ns.RegisterEvent("PLAYER_MONEY", function()
  local p = table.remove(posts, 1)
  while p and GetTime() - p.at > 10 do p = table.remove(posts, 1) end
  if not p then return end
  local paid = p.money - GetMoney()
  if paid <= 0 then return end
  local each = paid / p.qty
  ns.db.deposits = ns.db.deposits or {}
  ns.db.deposits[p.itemID] = { v = each, t = time() }
  local vendor = ns.Prices.VendorSell(p.itemID)
  if vendor and vendor > 0 then ns.db.depositRate = each / vendor end
  for _, q in ipairs(posts) do q.money = GetMoney() end -- the next post's deposit starts from here
end)
ns.On("Init", function()
  if C_AuctionHouse and hooksecurefunc then
    if C_AuctionHouse.PostItem then
      pcall(hooksecurefunc, C_AuctionHouse, "PostItem", function(loc, duration, quantity) OnPost(loc, duration, quantity) end)
    end
    if C_AuctionHouse.PostCommodity then
      pcall(hooksecurefunc, C_AuctionHouse, "PostCommodity", function(loc, duration, quantity) OnPost(loc, duration, quantity) end)
    end
  end
end)

-- deposit for one item: amount, and true when it's from a real post of yours
function S.Deposit(itemID)
  local rec = ns.db and ns.db.deposits and ns.db.deposits[itemID]
  if rec then return rec.v, true end
  local vendor = ns.Prices.VendorSell(itemID) or 0
  return math.floor(vendor * ((ns.db and ns.db.depositRate) or S.DEFAULT_DEPOSIT_RATE) + 0.5), false
end

-- deposits you've lost per item sold, from your record: deposit × expired ÷ sold.
-- Nothing until something has actually expired on you.
function S.DepositLoss(itemID, sale)
  if not (sale and sale.failed and sale.failed > 0) then return 0 end
  local dep = S.Deposit(itemID)
  return dep * sale.failed / math.max(sale.sold or 0, 1)
end

-- ---------------------------------------------------------------- disenchanting
-- Classic disenchant tables (warcraft.wiki.gg "Disenchanting tables"). Forever may differ a little
-- (weapons especially), so values are shown as estimates.
-- ilvl from/to, dust id/min/max, essence id/min/max, shard id, armor dust/ess/shard %, weapon dust/ess/shard %
local DE_UNCOMMON = {
  { 5, 15, 10940, 1, 2, 10938, 1, 2, nil, 80, 20, 0, 20, 80, 0 },
  { 16, 20, 10940, 2, 3, 10939, 1, 2, 10978, 75, 20, 5, 20, 75, 5 },
  { 21, 25, 10940, 4, 6, 10998, 1, 2, 10978, 75, 15, 10, 15, 75, 10 },
  { 26, 30, 11083, 1, 2, 11082, 1, 2, 11084, 75, 20, 5, 20, 75, 5 },
  { 31, 35, 11083, 2, 5, 11134, 1, 2, 11138, 75, 20, 5, 20, 75, 5 },
  { 36, 40, 11137, 1, 2, 11135, 1, 2, 11139, 75, 20, 5, 20, 75, 5 },
  { 41, 45, 11137, 2, 5, 11174, 1, 2, 11177, 75, 20, 5, 20, 75, 5 },
  { 46, 50, 11176, 1, 2, 11175, 1, 2, 11178, 75, 20, 5, 20, 75, 5 },
  { 51, 55, 11176, 2, 5, 16202, 1, 2, 14343, 75, 20, 5, 22, 75, 3 },
  { 56, 60, 16204, 1, 2, 16203, 1, 2, 14344, 75, 20, 5, 22, 75, 3 },
  { 61, 65, 16204, 2, 5, 16203, 2, 3, 14344, 75, 20, 5, 22, 75, 3 },
}
local DE_RARE = { -- one shard
  { 1, 25, 10978 }, { 26, 30, 11084 }, { 31, 35, 11138 }, { 36, 40, 11139 },
  { 41, 45, 11177 }, { 46, 50, 11178 }, { 51, 55, 14343 }, { 56, 65, 14344 },
}
-- purples (classic): shards, then Nexus Crystals — estimates, no Forever disenchants logged yet
local DE_EPIC = { -- ilvl from/to, id, min, max
  { 40, 45, 11177, 2, 4 }, { 46, 50, 11178, 2, 4 }, { 51, 55, 14343, 2, 4 }, { 56, 60, 20725, 1, 1 }, { 61, 80, 20725, 1, 2 },
}
-- Enchanting skill needed, by item level
local ENCHANTING = 333

-- best Enchanting skill among your characters on this realm (nil = nobody has it)
function S.EnchantingSkill()
  local best = ns.Professions and ns.Professions.Skill and ns.Professions.Skill(ENCHANTING)
  for _, ch in pairs(ns.db and ns.db.characters or {}) do
    local s = ch.realm == GetRealmName() and ch.scannedAt and ch.scannedAt[ENCHANTING]
    if s and (not best or s > best) then best = s end
  end
  return best
end

-- what disenchanting one gives: { value (after the 5% AH cut, if you sold the mats), mats = { {id, chance, avg} },
-- skill = needed, mine = your best Enchanting, can = true/false } — nil if it can't be disenchanted
-- items Enchanting makes (wands): Forever won't let you disenchant them (Moe, 2026-11-16)
local enchantMade
local function MadeByEnchanting(itemID)
  if not enchantMade then
    enchantMade = {}
    for _, d in pairs(ns.RecipeData or {}) do
      if d.skillLine == 333 and d.output and d.output.itemID then enchantMade[d.output.itemID] = true end
    end
  end
  return enchantMade[itemID]
end

function S.Disenchant(itemID)
  if MadeByEnchanting(itemID) then return nil end
  local _, _, quality, ilvl, _, _, _, _, _, _, _, classID, subclassID = ns.GetItemInfo(itemID)
  if not classID and ns.ItemGear and ns.ItemGear[itemID] then classID = ns.ItemGear[itemID][2] end
  if not (quality and ilvl and (classID == 2 or classID == 4)) or quality < 2 or quality > 4 then return nil end
  -- wands: crafted ones can't be disenchanted in Forever, looted ones not confirmed — left out (Moe, 2026-11-24)
  if classID == 2 and subclassID == 19 then return nil end
  local mats = {}
  if quality == 2 then
    for _, r in ipairs(DE_UNCOMMON) do
      if ilvl >= r[1] and ilvl <= r[2] then
        if classID == 2 and ilvl < 6 then return nil end
        local o = classID == 4 and 10 or 13
        mats[#mats + 1] = { id = r[3], chance = r[o] / 100, avg = (r[4] + r[5]) / 2, min = r[4], max = r[5] }
        mats[#mats + 1] = { id = r[6], chance = r[o + 1] / 100, avg = (r[7] + r[8]) / 2, min = r[7], max = r[8] }
        if r[9] and r[o + 2] > 0 then mats[#mats + 1] = { id = r[9], chance = r[o + 2] / 100, avg = 1, min = 1, max = 1 } end
      end
    end
  elseif quality == 3 then
    for _, r in ipairs(DE_RARE) do
      if ilvl >= r[1] and ilvl <= r[2] then mats[#mats + 1] = { id = r[3], chance = 1, avg = 1, min = 1, max = 1 } end
    end
  else
    for _, r in ipairs(DE_EPIC) do
      if ilvl >= r[1] and ilvl <= r[2] then mats[#mats + 1] = { id = r[3], chance = 1, avg = (r[4] + r[5]) / 2, min = r[4], max = r[5] } end
    end
  end
  if #mats == 0 then return nil end
  local value, unpriced = 0, false
  for _, m in ipairs(mats) do
    local p = ns.Prices.Get(m.id)
    -- what it reliably sells for: the lowest of today's price, the usual price and the usual low — a mat
    -- that's pricey today (or flooded) is never counted at its high
    m.price = p and math.min(p.sell, p.usualLow or p.sell)
    m.flooded = p and p.listed and p.usualListed and p.usualListed > 0 and p.listed >= 2 * p.usualListed or false
    if m.price then value = value + m.chance * m.avg * m.price * ns.AH_CUT else unpriced = true end
  end
  -- Forever removed the classic skill-by-item-level rule: any Enchanting skill disenchants anything
  -- (Moe disenchants level-28 greens at 67; wow-professions.com Forever guide says the same).
  local mine = S.EnchantingSkill()
  local flooded = false
  for _, m in ipairs(mats) do if m.flooded and m.chance >= 0.2 then flooded = true end end
  return { value = math.floor(value + 0.5), mats = mats, unpriced = unpriced, mine = mine, can = mine ~= nil, flooded = flooded,
    quality = quality, ilvl = ilvl, weapon = classID == 2 }
end

-- ---------------------------------------------------------------- stock
-- everything you own of an item: { bags, bank, mail, listed, alts, total }
function S.Stock(itemID)
  local st = { bags = ns.GetItemCount(itemID) or 0, mail = 0, listed = 0, alts = 0 }
  st.bank = math.max(0, (ns.GetItemCount(itemID, true) or 0) - st.bags)
  if Syndicator and Syndicator.API and Syndicator.API.GetInventoryInfoByItemID then
    local ok, info = pcall(Syndicator.API.GetInventoryInfoByItemID, itemID, true, true)
    if ok and type(info) == "table" and type(info.characters) == "table" then
      local me = ns.MyName()
      for _, c in ipairs(info.characters) do
        -- Syndicator's "Name-Realm": this character, not another one
        local name = type(c.character) == "string" and c.character:gsub("%-.*$", "") or c.character
        if name == me then
          st.mail, st.listed = c.mail or 0, c.auctions or 0
        else
          st.alts = st.alts + (c.bags or 0) + (c.bank or 0) + (c.mail or 0) + (c.auctions or 0)
        end
      end
    end
  end
  st.total = st.bags + st.bank + st.mail + st.listed + st.alts
  return st
end

function S.StockDetail(st)
  local bits = {}
  for _, k in ipairs({ { "bags", "bags" }, { "bank", "bank" }, { "mail", "mail" }, { "listed", "listed on the AH" }, { "alts", "other characters" } }) do
    if (st[k[1]] or 0) > 0 then bits[#bits + 1] = st[k[1]] .. " " .. k[2] end
  end
  return table.concat(bits, " · ")
end

-- ---------------------------------------------------------------- what to do with one you've made
--[[ S.Advice(row) -> {
  suggested   price to post at: 1 copper under the lowest listing (Forever's AH takes copper)
  ahNet       what posting nets you per item: suggested after the 5% cut, minus deposits you tend to lose
  depositLoss deposits lost per item sold, from your record
  vendor      what a merchant pays
  de          S.Disenchant(...) or nil
  best        "ah" / "vendor" / "de"   (disenchant only counts if one of your characters can do it)
  stopMaking  true when no way of selling it covers the mats any more
  text        "Post at 19s (+9s each)" / "Try 18s (+7s each)" / "Vendor it (2s 10c)" / "Disenchant (≈ 3s)"
} ]]
function S.Advice(row)
  if not row or not row.itemID or row.noItem then return nil end
  local itemID = row.itemID
  local Money = function(c) return ns.FormatMoney(c, true) end
  local a = { depositLoss = S.DepositLoss(itemID, row.sale), vendor = ns.Prices.VendorSell(itemID) or 0 }
  local p = ns.Prices.Get(itemID)
  if p and p.latest then
    local low = p.latest
    -- (it used to drop to a whole silver: 3s 91c became 3s, and a craft that pays said "don't make more" — 2026-12-27)
    local s = low > 1 and low - 1 or low
    a.suggested = s
    a.ahNet = s * ns.AH_CUT - a.depositLoss
    a.lowNet = low * ns.AH_CUT - a.depositLoss
  end
  a.de = S.Disenchant(itemID)
  local each = row.cost and (row.cost + (row.stationEach or 0)) / (row.yield or 1) -- (its share of a rack too, like the profit)
  a.profitAt = a.ahNet and each and (a.ahNet - each) or nil
  local best, bestV = nil, -1
  if a.ahNet then best, bestV = "ah", a.ahNet end
  if a.vendor > bestV then best, bestV = "vendor", a.vendor end
  if a.de and a.de.can and a.de.value > bestV then best, bestV = "de", a.de.value end
  a.best, a.bestValue = best, bestV
  -- judged at the lowest listing itself, like the profit: on a 3c item the 1c undercut alone looked like a loss
  a.stopMaking = each ~= nil and best ~= nil and math.max(bestV, a.lowNet or 0) < each
  -- the profit goes by the lower of today's price and the usual one, "Post at" by today's: when only today's high
  -- price makes it pay, say so (Truesilver Champion: LOSS on top, "Post at 26g (+12g)" below — 2026-12-27)
  if best == "ah" and not a.stopMaking and row.profit and row.profit < 0 and p.typical and p.latest > p.typical then
    a.aboveUsual = p.typical
    a.warn = "Listed above its usual " .. Money(p.typical) .. ", may not sell at this price."
  end
  if best == "ah" then
    local hist = S.Posts(itemID)
    local last = hist and hist[#hist].price
    a.text = ((last and a.suggested < last) and "Try " or "Post at ") .. Money(a.suggested)
    if a.profitAt then a.text = a.text .. " (" .. (a.profitAt >= 0 and "+" or "-") .. Money(math.abs(a.profitAt)) .. " each)" end
  elseif best == "vendor" then
    a.text = "Vendor it (" .. Money(a.vendor) .. ")"
  elseif best == "de" then
    a.text = "Disenchant (≈ " .. Money(a.de.value) .. ")"
  else
    a.text = "No price yet — scan the AH"
  end
  return a
end

-- ---------------------------------------------------------------- undercut check
-- Your auctions (read when the auction house is open, remembered per character) against the newest
-- lowest price Auctionator has for today. If the lowest is under yours, someone undercut you.
-- No extra searches: it uses what Auctionator already saw (its scans and your own searches).
function S.ReadOwned()
  if not (C_AuctionHouse and C_AuctionHouse.GetNumOwnedAuctions) then return end
  local ok, n = pcall(C_AuctionHouse.GetNumOwnedAuctions)
  if not ok or not n then return end
  local owned = {}
  for i = 1, n do
    local ok2, a = pcall(C_AuctionHouse.GetOwnedAuctionInfo, i)
    if ok2 and a and a.itemKey and a.itemKey.itemID and (a.status == nil or a.status == 0) and (a.buyoutAmount or 0) > 0 then
      local id = a.itemKey.itemID
      local e = owned[id] or { itemID = id, unit = a.buyoutAmount, qty = 0 }
      e.unit = math.min(e.unit, a.buyoutAmount)
      e.qty = e.qty + (a.quantity or 1)
      owned[id] = e
    end
  end
  ns.char.owned = owned
  ns.char.ownedAt = time()
  ns.Fire("DataChanged", "owned")
end
ns.RegisterEvent("OWNED_AUCTIONS_UPDATED", function() S.ReadOwned() end)
ns.RegisterEvent("AUCTION_HOUSE_SHOW", function()
  if C_AuctionHouse and C_AuctionHouse.QueryOwnedAuctions then
    pcall(C_AuctionHouse.QueryOwnedAuctions, { { sortOrder = 0, reverseSort = false } })
  end
end)

-- account-wide: your auctions on every character of this realm (each remembered when that character
-- last opened the auction house). { itemID, unit = yours (cheapest), lowest, qty, who } or nil
function S.Undercut(itemID)
  local p = ns.Prices.Get(itemID)
  if not (p and p.latest and p.ageDays == 0) then return nil end
  local best
  for _, ch in pairs(ns.db and ns.db.characters or {}) do
    local o = ch.realm == GetRealmName() and ch.owned and ch.owned[itemID]
    if o and p.latest < o.unit then
      if not best then best = { itemID = itemID, unit = o.unit, lowest = p.latest, qty = 0, who = {} } end
      best.unit = math.min(best.unit, o.unit)
      best.qty = best.qty + o.qty
      best.who[#best.who + 1] = ch.name
    end
  end
  return best
end

function S.Undercuts()
  local out, seen = {}, {}
  for _, ch in pairs(ns.db and ns.db.characters or {}) do
    for id in pairs(ch.realm == GetRealmName() and ch.owned or {}) do
      if not seen[id] then
        seen[id] = true
        local u = S.Undercut(id)
        if u then out[#out + 1] = u end
      end
    end
  end
  table.sort(out, function(a, b) return (a.unit - a.lowest) * a.qty > (b.unit - b.lowest) * b.qty end)
  return out
end

-- ---------------------------------------------------------------- gold tally (from Journalator's own records)
-- ---------------------------------------------------------------- craft log
-- Every item you craft, on any character (account-wide): [itemID] = { [day] = count }. The gold tally only
-- counts a sale as "crafted" up to what this log says you made, so a looted or bought item you sell
-- never counts as crafting profit. Before the log existed: an item counts if a recipe one of your
-- characters knows makes it. When the log starts, what you already own of those (bags, bank, mail,
-- listed, other characters) is entered once as made by you.
local function Day(t) return math.floor((t or time()) / 86400) end
local function KnownOutputs()
  local set = {}
  for _, ch in pairs(ns.db.characters or {}) do
    for _, known in pairs(ch.known or {}) do
      for spellID in pairs(known) do
        local d = ns.RecipeData[spellID]
        local out = d and d.output and d.output.itemID
        if out then set[out] = true end
      end
    end
  end
  return set
end
S.KnownOutputs = KnownOutputs
function S.LogCraft(itemID, qty, at)
  if not (ns.db and itemID and qty and qty > 0) then return end
  ns.db.craftLog = ns.db.craftLog or {}
  local log = ns.db.craftLog[itemID] or {}
  local d = Day(at)
  log[d] = (log[d] or 0) + qty
  ns.db.craftLog[itemID] = log
  S.ClearTally()
end
function S.StartCraftLog()
  if not ns.db or ns.db.craftLogSince then return end
  ns.db.craftLogSince = time()
  ns.db.craftLog = ns.db.craftLog or {}
  for id in pairs(KnownOutputs()) do
    local ok, st = pcall(S.Stock, id)
    local n = ok and st and st.total or 0
    if n > 0 then S.LogCraft(id, n, ns.db.craftLogSince) end
  end
end
ns.RegisterEvent("UNIT_SPELLCAST_SUCCEEDED", function(_, unit, _, spellID)
  if unit ~= "player" then return end
  local d = ns.RecipeData and ns.RecipeData[spellID]
  if d and d.output and d.output.itemID then S.LogCraft(d.output.itemID, d.output.quantity or 1) end
end)
ns.On("Init", function() C_Timer.After(10, function() pcall(S.StartCraftLog) end) end)

-- ---------------------------------------------------------------- gold tally
-- Crafting profit over a period, all your characters on this realm:
--   what you crafted and sold (AH after the 5% cut + vendors) + enchanting customers
--   − crafting mats you bought (AH + vendors) − deposits lost on crafted items
-- Shown beside it, not counted: other AH sales (loot, gathering) and other AH buys (gear, bags…).
-- Journalator records a sale when you open the mail with the gold, so it's exact up to your last mailbox visit.
-- Uses Journalator's internal reader (no public API for this): if Journalator changes, the tally just hides.
local tallyCache = {}
function S.ClearTally() wipe(tallyCache) end
-- which items a recipe uses (crafting mats)
local reagentSet
local function Reagents()
  if reagentSet then return reagentSet end
  reagentSet = {}
  for _, data in pairs(ns.RecipeData or {}) do
    for _, r in ipairs(data.reagents or {}) do reagentSet[r.itemID] = true end
  end
  return reagentSet
end
local function LinkID(link) return tonumber(type(link) == "string" and link:match("item:(%d+)") or nil) end

function S.Tally(days)
  local hit = tallyCache[days]
  if hit and GetTime() - hit.at < 30 then return hit.t end
  local t
  local ok = pcall(function()
    if not (Journalator and Journalator.Archiving and Journalator.Archiving.GetRange and JOURNALATOR_ARCHIVE_TIMES) then return end
    local now = time()
    local from = now - days * 86400
    local since = ns.db.craftLogSince or now
    local readFrom = math.min(from, since, now - 60 * 86400)
    local realm = GetRealmName()
    -- Journalator has saved this realm under more than one name over time ("CAMWOW US2 Realm 2 PvP", "PvP",
    -- and blank): a record counts if it's this realm by name, has no realm, or is one of your characters here
    local mine = {}
    for _, ch in pairs(ns.db.characters or {}) do
      if ch.name and (not ch.realm or ch.realm == realm) then mine[ch.name] = true end
    end
    local function Here(e)
      if not e.time then return false end
      local src = e.source
      if not src or not src.realm or src.realm == "" or src.realm == realm then return true end
      return src.character ~= nil and mine[src.character] == true
    end
    t = { from = from, crafted = 0, craftedSold = 0, vendorCrafted = 0, vendorSold = 0, enchant = 0, enchants = 0,
      mats = 0, lostDeposits = 0, otherSales = 0, otherSold = 0, otherBought = 0,
      depositsPaid = 0, depositsBack = 0 }
    local invoices = Journalator.Archiving.GetRange(readFrom, "Invoices") or {}
    local posting = Journalator.Archiving.GetRange(readFrom, "Posting") or {}
    local vendoring = Journalator.Archiving.GetRange(readFrom, "Vendoring") or {}
    -- AH sale invoices only carry the item's name: learn name → itemID from your postings and purchases
    local idByName = {}
    for _, e in ipairs(posting) do local id = LinkID(e.itemLink); if id and e.itemName then idByName[e.itemName] = id end end
    for _, e in ipairs(invoices) do local id = LinkID(e.itemLink); if id and e.itemName then idByName[e.itemName] = idByName[e.itemName] or id end end
    local knownOut = KnownOutputs()
    local reagents = Reagents()
    local log = ns.db.craftLog or {}
    local function NameID(name)
      if not name then return nil end
      local id = idByName[name]
      if id ~= nil then return id or nil end
      for out in pairs(knownOut) do if ns.GetItemInfo(out) == name then idByName[name] = out; return out end end
      idByName[name] = false
    end
    local function Craftable(id) return id and (knownOut[id] or log[id] ~= nil) end
    -- every sale of something you can craft, oldest first; each takes from what you've made so far
    local sales = {}
    for _, e in ipairs(invoices) do
      if Here(e) and e.invoiceType == "seller" then
        local id = NameID(e.itemName)
        sales[#sales + 1] = { time = e.time, id = id, n = e.count or 1, gold = (e.value or 0) - (e.consignment or 0), ah = true, deposit = e.deposit or 0 }
      end
    end
    for _, e in ipairs(vendoring) do
      if Here(e) and e.vendorType == "sell" then
        local id = LinkID(e.itemLink)
        if Craftable(id) then
          sales[#sales + 1] = { time = e.time, id = id, n = tonumber(e.count) or 1, gold = math.floor((tonumber(e.unitPrice) or 0) * (tonumber(e.count) or 1) + 0.5) }
        end
      end
    end
    table.sort(sales, function(x, y) return x.time < y.time end)
    local made, usedTo = {}, {} -- per item: crafts counted so far (log days up to the sale), crafts already used by sales
    local function MadeBy(id, at)
      local n = 0
      for d, c in pairs(log[id] or {}) do if d <= Day(at) then n = n + c end end
      return n
    end
    for _, sl in ipairs(sales) do
      local mine = 0
      if Craftable(sl.id) then
        if sl.time < since then
          mine = knownOut[sl.id] and sl.n or 0 -- before the log: a recipe you know makes it
        else
          local pool = MadeBy(sl.id, sl.time) - (usedTo[sl.id] or 0)
          mine = math.max(0, math.min(sl.n, math.floor(pool + 0.001)))
          usedTo[sl.id] = (usedTo[sl.id] or 0) + mine
        end
      end
      if sl.time >= from then
        local share = sl.n > 0 and mine / sl.n or 0
        local g = math.floor(sl.gold * share + 0.5)
        if sl.ah then
          t.crafted = t.crafted + g; t.craftedSold = t.craftedSold + mine
          t.otherSales = t.otherSales + (sl.gold - g); t.otherSold = t.otherSold + (sl.n - mine)
          if Craftable(sl.id) then t.depositsBack = t.depositsBack + sl.deposit end
        else
          t.vendorCrafted = t.vendorCrafted + g; t.vendorSold = t.vendorSold + mine
        end
      end
    end
    -- buying: crafting mats (anything a recipe uses) count; everything else is shown, not counted
    for _, e in ipairs(invoices) do
      if Here(e) and e.time >= from and e.invoiceType ~= "seller" then
        local id = LinkID(e.itemLink) or NameID(e.itemName)
        if id and reagents[id] then t.mats = t.mats + (e.value or 0) else t.otherBought = t.otherBought + (e.value or 0) end
      end
    end
    for _, e in ipairs(vendoring) do
      if Here(e) and e.time >= from and e.vendorType == "purchase" then
        local id = LinkID(e.itemLink)
        if id and reagents[id] then t.mats = t.mats + math.floor((tonumber(e.unitPrice) or 0) * (tonumber(e.count) or 1) + 0.5) end
      end
    end
    -- deposits: only on things you can craft
    for _, e in ipairs(posting) do
      if Here(e) and e.time >= from and Craftable(LinkID(e.itemLink)) then t.depositsPaid = t.depositsPaid + (e.deposit or 0) end
    end
    t.lostDeposits = math.max(0, t.depositsPaid - t.depositsBack)
    -- enchanting customers: gold from trades where you cast an enchant (recorded by the Enchanting shop)
    local fromDay = date("%Y-%m-%d", from)
    for _, ch in pairs(ns.db.characters or {}) do
      if not ch.realm or ch.realm == realm then
        for day, v in pairs(ch.enchTally or {}) do
          if day >= fromDay and (v.enchants or 0) > 0 then
            t.enchant = t.enchant + (v.enchMoney or v.money or 0)
            t.enchants = t.enchants + v.enchants
          end
        end
      end
    end
    t.net = t.crafted + t.vendorCrafted + t.enchant - t.mats - t.lostDeposits
    -- older names some callers use
    t.sales, t.sold, t.bought, t.vendorSales, t.vendorMats = t.crafted, t.craftedSold, t.mats, t.vendorCrafted, 0
  end)
  if not ok then t = nil end
  tallyCache[days] = { at = GetTime(), t = t }
  return t
end
-- collecting gold from the mailbox is when Journalator records sales: recount right after
ns.RegisterEvent("MAIL_CLOSED", function() S.ClearTally(); ns.Fire("DataChanged", "tally") end)
