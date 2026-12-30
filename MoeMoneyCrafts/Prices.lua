-- Moe Money Crafts — prices from Auctionator (your realm + faction), vetted.
local _, ns = ...
local P = {}
ns.Prices = P

local DAY0 = time({ year = 2020, month = 1, day = 1, hour = 0 })
function P.Today() return math.floor((time() - DAY0) / 86400) end
function P.DayOf(t) return math.floor((t - DAY0) / 86400) end

local cache = {}
P.version = 0 -- bumps whenever prices may have changed (lets heavy lists like Deals cache themselves)
local nextCache, warmSoon -- (see "ahead of time" at the end)
P.builtAt, P.builtDay = time(), P.Today()
function P.Invalidate()
  cache, nextCache = {}, nil
  P.version = P.version + 1
  P.builtAt, P.builtDay = time(), P.Today()
  if warmSoon then warmSoon() end
end

local function API() return Auctionator and Auctionator.API and Auctionator.API.v1 end
function P.HasAuctionator() return API() ~= nil and Auctionator.Database ~= nil end

-- Auctionator keeps ~21 days of history per item but exposes no API for it.
-- Read its database defensively; if the format ever changes we fall back to our own history.
local function InternalEntry(itemID)
  local ok, entry = pcall(function() return Auctionator.Database.db[tostring(itemID)] end)
  if ok and type(entry) == "table" and type(entry.h) == "table" and entry.m then return entry end
end

local function Median(list)
  if #list == 0 then return nil end
  table.sort(list)
  local mid = math.floor((#list + 1) / 2)
  if #list % 2 == 1 then return list[mid] end
  return math.floor((list[mid] + list[mid + 1]) / 2)
end

local function FromHistory(highs, avail, latest)
  local days, newest = {}, nil
  for day, h in pairs(highs) do
    local d = tonumber(day)
    if d then
      days[#days + 1] = h
      if not newest or d > newest then newest = d end
    end
  end
  local typical = Median(days)
  local todayHigh = newest and (highs[tostring(newest)] or highs[newest])
  local listed = avail and newest and (avail[tostring(newest)] or avail[newest])
  return typical, todayHigh, listed, #days, newest
end

-- market read: how many are usually listed, and which way the price is moving (daily lows,
-- newest 3 days vs the 2 weeks before). Needs 5+ days of scans.
local function MarketShape(entry, newest)
  local out = {}
  if type(entry.a) == "table" then
    local counts = {}
    for _, n in pairs(entry.a) do if tonumber(n) then counts[#counts + 1] = tonumber(n) end end
    out.usualListed = Median(counts)
  end
  local lows = type(entry.l) == "table" and next(entry.l) and entry.l or entry.h
  if type(lows) == "table" then
    local all = {}
    for _, v in pairs(lows) do if tonumber(v) then all[#all + 1] = tonumber(v) end end
    out.usualLow = Median(all) -- the price it usually bottoms out at (safer for resale than the highs)
  end
  -- the last 7 days of daily lows: how far the price moved this week (for the Stable / Swings tag)
  if newest and type(lows) == "table" then
    local lo, hi, n = nil, nil, 0
    for day, v in pairs(lows) do
      local dd, x = tonumber(day), tonumber(v)
      if dd and x and newest - dd < 7 then
        n = n + 1; lo = lo and math.min(lo, x) or x; hi = hi and math.max(hi, x) or x
      end
    end
    out.weekLow, out.weekHigh, out.weekDays = lo, hi, n
  end
  if newest and type(lows) == "table" then
    -- does the price actually move? The same low every single day means the same listing is just
    -- sitting there unsold (a "usual" price nobody pays).
    local seenLow, distinct = {}, 0
    for day, v in pairs(lows) do
      local dd, n = tonumber(day), tonumber(v)
      if dd and n and newest - dd < 14 and not seenLow[n] then seenLow[n] = true; distinct = distinct + 1 end
    end
    out.distinctLows = distinct
    local recent, before = {}, {}
    for day, v in pairs(lows) do
      local dd = tonumber(day)
      if dd and tonumber(v) then
        local age = newest - dd
        if age < 3 then recent[#recent + 1] = tonumber(v) elseif age < 17 then before[#before + 1] = tonumber(v) end
      end
    end
    if #recent > 0 and #before >= 2 and (#recent + #before) >= 5 then
      local r, b = Median(recent), Median(before)
      out.trend = (r < b * 0.9 and "falling") or (r > b * 1.1 and "rising") or "steady"
    end
  end
  return out
end

-- own fallback history (only used when Auctionator's internal table can't be read)
local function OwnHistory(itemID, latest)
  local realm = ns.RealmKey()
  ns.db.history[realm] = ns.db.history[realm] or {}
  local item = ns.db.history[realm][itemID] or {}
  ns.db.history[realm][itemID] = item
  local today = P.Today()
  if latest and latest > 0 then
    local rec = item[today] or {}
    rec.h = math.max(rec.h or 0, latest)
    item[today] = rec
  end
  local highs = {}
  for day, rec in pairs(item) do
    if today - day > 21 then item[day] = nil else highs[day] = rec.h end
  end
  return highs
end

--[[ P.Get(itemID) -> info
  latest     newest cheapest per-unit buyout
  typical    median of the daily highs of the cheapest listing
  todayHigh  newest day's high
  listed     how many were listed on the newest day
  buy        what a mat costs you now (estimate; at the AH the craft plan uses the live listings):
             the latest scan price if the scan is from today or yesterday, else the usual low.
             An odd cheap listing (under 60% of usual) isn't trusted: the usual low is used instead.
  buyFrom    "scan" | "usual" | "odd" — where buy came from
  sell       what a product really sells for = min(latest, typical)
  ageDays    days since the newest price
  flags      { "ONE-OFF-LOW", "SPIKE", "THIN", "NEW", "OLD" }
]]
-- key (optional): Auctionator's own key for one version of an item ("gr:7455:13" = Knight's Legguards with one
-- particular "of the …" suffix). Without it, the plain item: the cheapest of every version together.
function P.Get(itemID, key)
  if not itemID then return nil end
  local ck = key or itemID
  local hit = cache[ck]
  if hit ~= nil then return hit or nil end

  local info
  if P.HasAuctionator() then
    local latest, typical, todayHigh, listed, nDays, newest
    local entry
    if key then
      local ok, e = pcall(function() return Auctionator.Database.db[key] end)
      entry = ok and type(e) == "table" and type(e.h) == "table" and e.m and e or nil
      if not entry then cache[ck] = false; return nil end
    else
      entry = InternalEntry(itemID)
    end
    local shape
    if entry then
      latest = entry.m
      typical, todayHigh, listed, nDays, newest = FromHistory(entry.h, entry.a, latest)
      shape = MarketShape(entry, newest)
    else
      local ok, price = pcall(API().GetAuctionPriceByItemID, ns.CALLER, itemID)
      latest = ok and price or nil
      if latest then
        typical, todayHigh, listed, nDays, newest = FromHistory(OwnHistory(itemID, latest), nil, latest)
      end
    end
    if latest and latest > 0 then
      info = { latest = latest, typical = typical or latest, todayHigh = todayHigh or latest, listed = listed, days = nDays or 0 }
      if shape then
        info.usualListed, info.trend, info.usualLow, info.distinctLows = shape.usualListed, shape.trend, shape.usualLow, shape.distinctLows
        info.weekLow, info.weekHigh, info.weekDays = shape.weekLow, shape.weekHigh, shape.weekDays
        -- the price right now counts too: lows of ~3s all week and 8s20 in the last scan is a swing, not "stable"
        if info.weekLow then info.weekLow, info.weekHigh = math.min(info.weekLow, latest), math.max(info.weekHigh, latest) end
      end
      info.ageDays = newest and (P.Today() - newest) or nil
      local usual = info.usualLow or info.typical
      local fresh = info.ageDays ~= nil and info.ageDays <= 1
      if latest < 0.6 * usual then info.buy, info.buyFrom = usual, "odd"
      elseif fresh then info.buy, info.buyFrom = latest, "scan"
      else info.buy, info.buyFrom = usual, "usual" end
      info.sell = math.min(latest, info.typical)
      local flags = {}
      if latest < 0.6 * info.typical then flags[#flags + 1] = "ONE-OFF-LOW" end
      if latest > 1.4 * info.typical then flags[#flags + 1] = "SPIKE" end
      if listed and listed < 5 then flags[#flags + 1] = "THIN" end
      if info.days < 2 then flags[#flags + 1] = "NEW" end
      if info.ageDays and info.ageDays >= 3 then flags[#flags + 1] = "OLD" end
      info.flags = flags
    end
  end
  cache[ck] = info or false
  return info
end

-- the Auctionator key for the exact version in a link (random-suffix gear: "of the Wolf" sells for far more than
-- "of the Monkey"); nil when it's just the plain item or Auctionator can't tell yet
function P.VariantKey(link)
  if type(link) ~= "string" or not (Auctionator and Auctionator.Utilities and Auctionator.Utilities.DBKeyFromLink) then return nil end
  local keys
  pcall(Auctionator.Utilities.DBKeyFromLink, link, function(k) keys = k end) -- answers right away when the item is loaded
  local k = keys and keys[1]
  if type(k) == "string" and k:find("^gr?:") then return k end
end

-- one-line market read: "20s now (usually 28s) · 40 listed (usually 12) · falling"
function P.MarketText(info)
  if not info then return nil end
  local M = function(c) return ns.FormatMoney(c, true) end
  local t = M(info.latest) .. " now"
  if info.days >= 3 and math.abs(info.latest - info.typical) >= info.typical * 0.1 then t = t .. " (usually " .. M(info.typical) .. ")" end
  if info.listed then
    t = t .. " · " .. info.listed .. " listed"
    if info.usualListed and info.days >= 3 and math.abs(info.listed - info.usualListed) >= math.max(3, info.usualListed * 0.3) then
      t = t .. " (usually " .. math.floor(info.usualListed + 0.5) .. ")"
    end
  end
  if info.trend and info.trend ~= "steady" then t = t .. " · " .. (info.trend == "falling" and "|cffeb6161falling|r" or "|cff66d17arising|r") end
  return t
end

-- how steady the price is: "falling" / "rising" (last 3 days vs the 2 weeks before), else "stable" (this
-- week's daily lows stayed within about ±15%) or "swings". nil until there are 3+ days this week.
P.STABLE_SPREAD = 1.35 -- week's high low ÷ week's low low, at most
function P.Stability(info)
  if not (info and info.weekDays and info.weekDays >= 3 and info.weekLow and info.weekLow > 0) then return nil end
  if info.trend == "falling" or info.trend == "rising" then return info.trend end
  return (info.weekHigh <= info.weekLow * P.STABLE_SPREAD) and "stable" or "swings"
end
P.STABILITY_TAG = {
  stable = "|cff66d17aStable|r", swings = "|cfff5a623Swings|r",
  falling = "|cffeb6161Falling|r", rising = "|cff8cbfffRising|r",
}

-- merchant buy price Auctionator saw (reputation discount included)
function P.VendorBuy(itemID)
  local api = API()
  if not api then return nil end
  local ok, v = pcall(api.GetVendorPriceByItemID, ns.CALLER, itemID)
  if ok and v and v > 0 then return v end
end

-- what a merchant pays you
function P.VendorSell(itemID)
  local v = ns.ItemSellPrices and ns.ItemSellPrices[itemID]
  if v then return v end
  local price = select(11, ns.GetItemInfo(itemID))
  return price
end

-- newest price data we know of for this realm/faction
function P.LastScanTime()
  local t = ns.db and ns.db.lastData[ns.RealmKey()]
  local state = Auctionator and Auctionator.SavedState
  local full = state and (state.TimeOfLastReplicateScan or state.TimeOfLastGetAllScan or state.TimeOfLastBrowseScan)
  if full and (not t or full > t) then t = full end
  return t
end

-- hook Auctionator so new scan data refreshes the window
ns.On("Init", function()
  if not P.HasAuctionator() then return end
  local fire = ns.Debounce(1.0, function()
    P.Invalidate()
    ns.Fire("DataChanged", "prices")
  end)
  local ok = pcall(hooksecurefunc, Auctionator.Database, "SetPrice", function()
    ns.db.lastData[ns.RealmKey()] = time()
    fire()
  end)
  if not ok then ns.Debug("could not hook Auctionator SetPrice") end
end)

-- ---------------------------------------------------------------- ahead of time (Moe, 2026-12-29: opening the window froze)
-- Working out every price takes long enough to see. A new price, a sale or a recipe says so by itself, so opening the
-- window keeps the prices it has. They're worked out a few at a time while you play, after login and after a scan.
P.PER_FRAME = 40
P.KEEP_SECS = 1800 -- a price also gets old by itself: after this, or on a new day, opening the window works them out again
local function Items()
  local list, seen = {}, {}
  local mine = {}
  for _, p in ipairs(ns.Professions.List()) do mine[p.line] = true end
  local function Add(id) if id and not seen[id] then seen[id] = true; list[#list + 1] = id end end
  for _, d in pairs(ns.RecipeData or {}) do
    if mine[d.skillLine] then
      Add(d.output and d.output.itemID)
      for _, r in ipairs(d.reagents or {}) do Add(r.itemID) end
    end
  end
  return list
end
-- go through the items a few each frame, not in combat; still() = false stops it
local function Slowly(still, one, done)
  local list, i = Items(), 0
  local function Step()
    if not still() then return end
    if InCombatLockdown() then C_Timer.After(2, Step) return end
    for _ = 1, P.PER_FRAME do
      i = i + 1
      if not list[i] then if done then done() end return end
      one(list[i])
    end
    C_Timer.After(0, Step)
  end
  Step()
end
warmSoon = ns.Debounce(3, function()
  local v = P.version
  Slowly(function() return P.version == v end, P.Get)
end)
ns.On("Init", function() warmSoon() end)
-- the window opens: with the prices there are. Old ones are worked out again beside them, then changed over at once
function P.CatchUp()
  if nextCache or (P.builtDay == P.Today() and time() - P.builtAt < P.KEEP_SECS) then return end
  local mine = {}
  nextCache = mine
  Slowly(function() return nextCache == mine end, function(id)
    local now = cache
    cache = mine
    local ok, err = pcall(P.Get, id)
    cache = now
    if not ok then ns.Report("price", err, true) end
  end, function()
    cache, nextCache = mine, nil
    P.version = P.version + 1
    P.builtAt, P.builtDay = time(), P.Today()
    ns.Fire("DataChanged", "prices")
  end)
end
