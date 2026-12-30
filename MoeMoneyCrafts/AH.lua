-- Moe Money Crafts — live auction house: price ladders for your mats and buying them.
local _, ns = ...
local AH = {}
ns.AH = AH

AH.ladders = {}    -- [itemID] = { tiers = { {price=, qty=, auctionID=} }, kind = "commodity"|"item", time = }
AH.open = false
AH.purchase = nil  -- current purchase in progress

local queue, queued, inflight = {}, {}, nil
local tries = {} -- searches that got no reply (another add-on's search can replace ours): retry, then give up

local function Sorts()
  return { { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false } }
end

AH.JUMP = 1.10 -- a quote more than 10% over the plan is stopped, not offered
function AH.IsOpen() return AH.open end

function AH.Pump()
  if not AH.open or inflight or #queue == 0 then return end
  if C_AuctionHouse.IsThrottledMessageSystemReady and not C_AuctionHouse.IsThrottledMessageSystemReady() then
    C_Timer.After(0.3, AH.Pump)
    return
  end
  local itemID = table.remove(queue, 1)
  queued[itemID] = nil
  inflight = itemID
  local key = C_AuctionHouse.MakeItemKey(itemID)
  C_AuctionHouse.SendSearchQuery(key, Sorts(), false)
  C_Timer.After(3, function()
    if inflight ~= itemID then return end
    inflight = nil
    tries[itemID] = (tries[itemID] or 0) + 1
    if tries[itemID] < 3 then
      queue[#queue + 1] = itemID; queued[itemID] = true -- try again
    else
      -- still nothing: stop waiting. Buying still works — the game quotes the real price first.
      tries[itemID] = nil
      AH.ladders[itemID] = { tiers = {}, kind = "commodity", time = time(), failed = true }
      if ns.Engine and ns.Engine.Invalidate then ns.Engine.Invalidate() end -- its old live price is gone too
      ns.Fire("LadderUpdated", itemID)
    end
    AH.Pump()
  end)
end

-- queue live searches (one at a time, so the AH's search limit is never hit)
function AH.Search(itemIDs, force)
  if not AH.open then return end
  for _, id in ipairs(itemIDs) do
    local l = AH.ladders[id]
    local fresh = l and (time() - l.time) < 60
    if (force or not fresh) and not queued[id] and inflight ~= id then
      queue[#queue + 1] = id
      queued[id] = true
    end
  end
  AH.Pump()
end

local function Finish(itemID)
  tries[itemID] = nil
  if inflight == itemID then inflight = nil end
  if ns.Engine and ns.Engine.Invalidate then ns.Engine.Invalidate() end -- live prices feed every view
  ns.Fire("LadderUpdated", itemID)
  AH.Pump()
end

ns.RegisterEvent("COMMODITY_SEARCH_RESULTS_UPDATED", function(_, itemID)
  if not itemID then return end
  local tiers = {}
  for i = 1, C_AuctionHouse.GetNumCommoditySearchResults(itemID) or 0 do
    local r = C_AuctionHouse.GetCommoditySearchResultInfo(itemID, i)
    if r and r.unitPrice and r.quantity then
      local qty = r.quantity - (r.numOwnerItems or 0) -- you can't buy your own
      if qty > 0 then
        local last = tiers[#tiers]
        if last and last.price == r.unitPrice then last.qty = last.qty + qty
        else tiers[#tiers + 1] = { price = r.unitPrice, qty = qty } end
      end
    end
  end
  AH.ladders[itemID] = { tiers = tiers, kind = "commodity", time = time() }
  Finish(itemID)
end)

-- how many of an item fit in one stack (1 = gear, bags: never stacks)
local function MaxStack(itemID)
  if C_Item and C_Item.GetItemMaxStackSizeByID then
    local ok, n = pcall(C_Item.GetItemMaxStackSizeByID, itemID)
    if ok and type(n) == "number" and n > 0 then return n end
  end
  local ok, n = pcall(function() return select(8, ns.GetItemInfo(itemID)) end)
  return ok and type(n) == "number" and n > 0 and n or 1
end
AH.MaxStack = MaxStack

ns.RegisterEvent("ITEM_SEARCH_RESULTS_UPDATED", function(_, itemKey)
  local itemID = itemKey and itemKey.itemID
  if not itemID then return end
  local tiers = {}
  local stackable = MaxStack(itemID) > 1
  for i = 1, C_AuctionHouse.GetNumItemSearchResults(itemKey) or 0 do
    local r = C_AuctionHouse.GetItemSearchResultInfo(itemKey, i)
    if r and r.buyoutAmount and r.quantity and r.quantity > 0 and not r.containsOwnerItem then
      -- buyoutAmount is the price of ONE item. quantity: for gear/bags, how many identical listings the game
      -- grouped into this row (19 bags at 2g 99s = one row; one Buy = one bag). Never divide (that showed 15s bags).
      -- For things that stack (Bronze Bar), it's ONE auction of that many: one Buy gets the whole stack (x20) —
      -- it was counted as 1, so the box kept saying Buy and you bought stack after stack.
      tiers[#tiers + 1] = { price = r.buyoutAmount, qty = r.quantity,
        auctionID = r.auctionID, buyout = r.buyoutAmount, stack = stackable and r.quantity or 1 }
    end
  end
  table.sort(tiers, function(a, b) return a.price < b.price end)
  AH.ladders[itemID] = { tiers = tiers, kind = "item", time = time() }
  Finish(itemID)
end)

ns.RegisterEvent("AUCTION_HOUSE_SHOW", function()
  AH.open = true
  ns.Fire("AHChanged", true)
end)

ns.RegisterEvent("AUCTION_HOUSE_CLOSED", function()
  AH.open = false
  wipe(AH.ladders); wipe(queue); wipe(queued); wipe(tries); inflight = nil
  AH.KeepLate(AH.purchase)
  if AH.purchase and AH.purchase.stage ~= "buying" then pcall(C_AuctionHouse.CancelCommoditiesPurchase) end
  AH.purchase = nil
  -- the live listings are gone: nothing keeps a price worked out from them while the rest uses your last scan
  if ns.Engine and ns.Engine.Invalidate then ns.Engine.Invalidate() end
  ns.Fire("AHChanged", false)
end)

-- ---------------------------------------------------------------- buying
-- A purchase must never get stuck: if the auction house refuses (not enough gold, an error) or simply
-- doesn't answer, the purchase is dropped and the button goes back to Buy.
-- A purchase you already confirmed may still go through after we stopped waiting for it (a slow server, the auction
-- house closed): it's remembered, and when the game says it succeeded it's recorded like any other. Otherwise the
-- mat still said Buy, and you could buy it twice.
AH.LATE_SECS = 300
function AH.KeepLate(p)
  if p and p.kind == "commodity" and p.stage == "buying" then p.sentAt = GetTime(); AH.late = p end
end
local function TakeLate()
  local p = AH.late
  AH.late = nil
  if p and GetTime() - (p.sentAt or 0) <= AH.LATE_SECS then return p end
end
local function Drop(msg, itemID, refused) -- refused: the game said no, so nothing is still on its way
  if not refused then AH.KeepLate(AH.purchase) end
  AH.purchase = nil
  if msg then ns.Print(msg) end
  if itemID then AH.Search({ itemID }, true) end
  ns.Fire("PurchaseChanged")
end
-- a quote gets 10 s; one you confirmed gets 30 s (it's most likely just slow, and Buy stays off meanwhile)
AH.QUOTE_WAIT, AH.BUY_WAIT = 10, 30
local function Watch(p, stage)
  C_Timer.After(stage == "buying" and AH.BUY_WAIT or AH.QUOTE_WAIT, function()
    if AH.purchase == p and p.stage == stage then
      if stage == "buying" then
        Drop("No answer from the auction house — check your mailbox before buying it again.", p.itemID)
      else
        if p.kind == "commodity" then pcall(C_AuctionHouse.CancelCommoditiesPurchase) end
        Drop("No answer from the auction house — try again.", p.itemID)
      end
    end
  end)
end
local function CanAfford(total)
  if total and GetMoney and GetMoney() < total then
    ns.Print("Not enough gold: this costs " .. ns.FormatMoney(total) .. ", you have " .. ns.FormatMoney(GetMoney()) .. ".")
    return false
  end
  return true
end

-- Step 1 (a click): ask the game for a quote on exactly `qty`.
function AH.StartBuy(itemID, qty, expectedTotal)
  if not AH.open or AH.purchase or qty <= 0 then return false end
  if not CanAfford(expectedTotal) then return false end
  local ladder = AH.ladders[itemID]
  if not ladder then return false end
  -- (a failed search still buys as a commodity: the quote shows the real price before you confirm)
  if ladder.kind == "item" then
    -- single listings (rare for mats): buy the cheapest listing per click
    local t = ladder.tiers[1]
    if not t then return false end
    local n = t.stack or 1 -- a stack comes whole: x20 Bronze Bar is 20, at the unit price each
    local total = (t.price or t.buyout) * n
    if not CanAfford(total) then return false end
    AH.purchase = { itemID = itemID, qty = n, total = total, unit = t.price, stage = "confirm",
      kind = "item", auctionID = t.auctionID, bid = t.buyout, expected = total, moved = false }
    ns.Fire("PurchaseChanged")
    return true
  end
  AH.purchase = { itemID = itemID, qty = qty, expected = expectedTotal, stage = "quoting", kind = "commodity" }
  C_AuctionHouse.StartCommoditiesPurchase(itemID, qty)
  Watch(AH.purchase, "quoting")
  ns.Fire("PurchaseChanged")
  return true
end

-- Step 2 (a second click): confirm at the quoted price.
function AH.Confirm()
  local p = AH.purchase
  if not p or p.stage ~= "confirm" then return end
  if not CanAfford(p.total) then
    if p.kind == "commodity" then pcall(C_AuctionHouse.CancelCommoditiesPurchase) end
    Drop()
    return
  end
  p.stage = "buying"
  Watch(p, "buying")
  if p.kind == "item" then
    C_AuctionHouse.PlaceBid(p.auctionID, p.bid or p.total) -- the listing's own buyout (what the game showed)
    C_Timer.After(1, function()
      -- still ours (no error dropped it): it's bought, and on its way to your mailbox
      local bought = AH.purchase == p
      if bought then AH.purchase = nil; ns.Inventory.AddToMail(p.itemID, p.qty or 1, p.total) end
      AH.Search({ p.itemID }, true)
      ns.Fire("PurchaseChanged")
      if bought then ns.Fire("Purchased", p.itemID, p) end
    end)
  else
    C_AuctionHouse.ConfirmCommoditiesPurchase(p.itemID, p.qty)
  end
  ns.Fire("PurchaseChanged")
end

function AH.Cancel()
  if AH.purchase and AH.purchase.kind == "commodity" then pcall(C_AuctionHouse.CancelCommoditiesPurchase) end
  AH.purchase = nil
  ns.Fire("PurchaseChanged")
end

-- the game said no (e.g. "You don't have enough money") while we were quoting / buying
-- Only messages about buying count: any other red text ("You are too far away", "Your bags are full") used to
-- drop a purchase that then went through.
local BUY_ERRORS = { "ERR_NOT_ENOUGH_MONEY", "ERR_AUCTION_DATABASE_ERROR", "ERR_AUCTION_HIGHER_BID", "ERR_AUCTION_BID_OWN",
  "ERR_AUCTION_BID_INCREMENT", "ERR_AUCTION_MIN_BID", "ERR_ITEM_NOT_FOUND", "ERR_RESTRICTED_ACCOUNT_TRIAL" }
local function AboutBuying(message)
  if type(message) ~= "string" then return false end
  for _, k in ipairs(BUY_ERRORS) do if _G[k] == message then return true end end
  local m = message:lower()
  return m:find("enough money", 1, true) ~= nil or m:find("enough gold", 1, true) ~= nil or m:find("auction", 1, true) ~= nil
end
ns.RegisterEvent("UI_ERROR_MESSAGE", function(_, _, message)
  local p = AH.purchase
  if not p or (p.stage ~= "quoting" and p.stage ~= "buying") or not AboutBuying(message) then return end
  if p.kind == "commodity" then pcall(C_AuctionHouse.CancelCommoditiesPurchase) end
  Drop("Purchase stopped: " .. tostring(message or "the auction house refused it") .. ".", p.itemID, true)
end)
-- the auction house's own reason, in plain words (the game sends a number; its name is in Enum.AuctionHouseError)
local AH_REASONS = {
  NotEnoughMoney = "not enough gold", ItemNotFound = "those listings are gone", IsBusy = "the auction house is busy — wait a second and click Buy again",
  Unavailable = "the auction house is unavailable right now", DatabaseError = "the auction house had a server error — click Buy again",
  ItemHasQuote = "another purchase was still pending — click Buy again", NotEnoughItems = "not enough left at that price",
  BidOwn = "that's your own listing", HasRestriction = "your account can't buy that", RestrictedAccountTrial = "trial accounts can't buy",
}
function AH.ErrorText(code)
  local name
  for k, v in pairs(Enum and Enum.AuctionHouseError or {}) do if v == code then name = k end end
  if name then return AH_REASONS[name] or name end
  return code and ("error " .. tostring(code)) or nil
end
ns.RegisterEvent("AUCTION_HOUSE_SHOW_ERROR", function(_, code)
  local p = AH.purchase
  if not p or (p.stage ~= "quoting" and p.stage ~= "buying") then return end
  if p.kind == "commodity" then pcall(C_AuctionHouse.CancelCommoditiesPurchase) end
  local why = AH.ErrorText(code)
  Drop("Purchase stopped — the auction house refused it" .. (why and (": " .. why) or "") .. ".", p.itemID, true)
end)

ns.RegisterEvent("COMMODITY_PRICE_UPDATED", function(_, unit, total)
  local p = AH.purchase
  if not p or p.stage ~= "quoting" then return end
  p.unit, p.total = unit, total
  -- a big jump (more than 10% over the plan): don't leave it one click away — cancel, reread the
  -- listings and let the new total show. Click Buy again if you still want it.
  if p.expected and p.expected > 0 and total > p.expected * AH.JUMP + 1 then
    pcall(C_AuctionHouse.CancelCommoditiesPurchase)
    -- the Making box shows it as an alert on top of the box (is it still worth it at this price? buy again there)
    local shown = ns.Tracker and ns.Tracker.PriceAlert and ns.Tracker.PriceAlert({ itemID = p.itemID, qty = p.qty, planned = p.expected, now = total })
    if shown then Drop(nil, p.itemID) return end
    Drop(string.format("Price jumped %d%%: planned %s, now %s for %d. Stopped — listings refreshed; click Buy again if you still want it.",
      math.floor((total / p.expected - 1) * 100 + 0.5), ns.FormatMoney(p.expected), ns.FormatMoney(total), p.qty or 0), p.itemID)
    return
  end
  -- a small move (up to 10%): say so (red Confirm) and let you decide
  p.moved = p.expected and total > p.expected * 1.01 + 1 or false
  p.stage = "confirm"
  ns.Fire("PurchaseChanged")
end)

ns.RegisterEvent("COMMODITY_PRICE_UNAVAILABLE", function()
  local p = AH.purchase
  AH.purchase = nil
  if p then ns.Print("Couldn't get a price for that — listings changed. Refreshing."); AH.Search({ p.itemID }, true) end
  ns.Fire("PurchaseChanged")
end)

ns.RegisterEvent("COMMODITY_PURCHASE_SUCCEEDED", function()
  local p = AH.purchase
  if p and p.stage == "buying" then AH.purchase = nil
  else p = TakeLate() end -- one we'd stopped waiting for (a new purchase you've started since stays as it is)
  if p then ns.Inventory.AddToMail(p.itemID, p.qty, p.total) end
  if p then AH.Search({ p.itemID }, true) end
  ns.Fire("PurchaseChanged")
  ns.Fire("Purchased", p and p.itemID, p)
end)

ns.RegisterEvent("COMMODITY_PURCHASE_FAILED", function()
  local p = AH.purchase
  if (not p or p.stage == "confirm") and AH.late then AH.late = nil return end -- an old one: nothing was bought
  AH.purchase = nil
  ns.Print("Purchase failed — prices may have moved. Refreshing.")
  if p then AH.Search({ p.itemID }, true) end
  ns.Fire("PurchaseChanged")
end)
