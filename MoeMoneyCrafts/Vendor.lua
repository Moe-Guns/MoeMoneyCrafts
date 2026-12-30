-- Moe Money Crafts — mats that merchants sell (thread, dye, flux, spices...). These are never
-- bought on the auction house: they come from a vendor, and the Buy button works at a merchant.
local _, ns = ...
local V = {}
ns.Vendor = V

-- Standard vendor reagents and the kinds of vendors that usually stock them.
-- Replaced by what you actually see as soon as you visit a merchant that sells the item.
local THREAD_DYE = { "Trade Supplies", "Tailoring Supplies", "Leatherworking Supplies" }
local SPICE = { "Cooking Supplies", "Trade Supplies" }
local DRINK = { "Food & Drink", "Innkeeper" }
local FLUX = { "Blacksmithing Supplies", "Engineering Supplies", "Trade Supplies" }
local VIAL = { "Alchemy Supplies", "Trade Supplies" }
local BUILTIN = {
  [2320] = THREAD_DYE, [2321] = THREAD_DYE, [4291] = THREAD_DYE, [8343] = THREAD_DYE, [14341] = THREAD_DYE, -- threads
  [4340] = THREAD_DYE, [2324] = THREAD_DYE, [2604] = THREAD_DYE, [6260] = THREAD_DYE, [2605] = THREAD_DYE,  -- dyes
  [4341] = THREAD_DYE, [2325] = THREAD_DYE, [4342] = THREAD_DYE, [6261] = THREAD_DYE, [10290] = THREAD_DYE,
  [4289] = { "Leatherworking Supplies", "Trade Supplies", "Cooking Supplies" },                           -- Salt
  [2678] = SPICE, [2692] = SPICE, [3713] = SPICE,                                                           -- spices
  [159] = DRINK, [1179] = DRINK,                                                                            -- water, milk
  [2880] = FLUX, [3466] = FLUX,                                                                             -- fluxes
  [3857] = { "Blacksmithing Supplies", "Mining Supplies" },                                                 -- Coal
  [4470] = { "Trade Supplies" },                                                                            -- Simple Wood
  [4399] = { "Engineering Supplies", "Trade Supplies" },                                                    -- Wooden Stock
  [6217] = { "Enchanting Supplies", "Trade Supplies" },                                                     -- Copper Rod
  [3371] = VIAL, [3372] = VIAL, [8925] = VIAL, [18256] = VIAL,                                              -- vials
}

local function Seen() return ns.db and ns.db.vendor or {} end

-- Auctionator remembers the price of everything it has seen at a merchant
local function AuctionatorVendorPrice(itemID)
  local api = Auctionator and Auctionator.API and Auctionator.API.v1
  if not (api and api.GetVendorPriceByItemID) then return nil end
  local ok, v = pcall(api.GetVendorPriceByItemID, ns.CALLER, itemID)
  if ok and v and v > 0 then return v end
end

function V.IsVendorItem(itemID)
  return BUILTIN[itemID] ~= nil or Seen()[itemID] ~= nil
end

-- unit price, and whether it's a real merchant price (true) or an estimate (false)
function V.Price(itemID)
  local seen = Seen()[itemID]
  if seen and seen.price then return seen.price, true end
  local a = AuctionatorVendorPrice(itemID)
  if a then return a, true end
  local sell = ns.ItemSellPrices and ns.ItemSellPrices[itemID]
  if sell and sell > 0 then return sell * 4, false end -- merchants charge ~4x what they pay
  return nil, false
end

-- kinds of vendors; second value true = from your own visits
function V.Types(itemID)
  local seen = Seen()[itemID]
  if seen and seen.types and next(seen.types) then
    local list = {}
    for t in pairs(seen.types) do list[#list + 1] = t end
    table.sort(list)
    return list, true
  end
  return BUILTIN[itemID] or {}, false
end

function V.TypesText(itemID)
  local list = V.Types(itemID)
  if #list == 0 then return "a vendor" end
  return table.concat(list, ", ")
end

-- ---------------------------------------------------------------- the open merchant
V.open = false

local function MerchantItem(i)
  if C_MerchantFrame and C_MerchantFrame.GetItemInfo then
    local info = C_MerchantFrame.GetItemInfo(i)
    if info then return info.price, info.stackCount, info.numAvailable, info.hasExtendedCost end
    return
  end
  local _, _, price, stack, available, _, _, extended = GetMerchantItemInfo(i)
  return price, stack, available, extended
end

local scanTip
local function NpcTitle()
  local title
  if C_TooltipInfo and C_TooltipInfo.GetUnit then
    local data = C_TooltipInfo.GetUnit("npc")
    if data and data.lines and data.lines[2] then title = data.lines[2].leftText end
  end
  if not title then
    scanTip = scanTip or CreateFrame("GameTooltip", "MoeMoneyCraftsScanTip", UIParent, "GameTooltipTemplate")
    scanTip:SetOwner(UIParent, "ANCHOR_NONE")
    scanTip:SetUnit("npc")
    local line = _G["MoeMoneyCraftsScanTipTextLeft2"]
    title = line and line:GetText()
    scanTip:Hide()
  end
  if not title or title == "" or title:find("^Level") or title:find("%d") then return nil end
  return title
end

-- index of an item at the open merchant (unlimited stock, plain gold price)
function V.MerchantIndex(itemID)
  if not V.open then return nil end
  for i = 1, GetMerchantNumItems() or 0 do
    if GetMerchantItemID(i) == itemID then
      local price, _, available, extended = MerchantItem(i)
      if price and price > 0 and not extended and available ~= 0 then return i end
    end
  end
end

-- what each merchant had when you visited (all items, incl. limited-supply patterns):
-- ns.db.vendorStock[npcID] = { visited = time, items = { [itemID] = { avail = n (-1 = unlimited), seen = time } } }
local function MerchantNpcID()
  local guid = UnitGUID and UnitGUID("npc")
  if not guid then return nil end
  local kind, _, _, _, _, id = strsplit("-", guid)
  if kind == "Creature" or kind == "Vehicle" then return tonumber(id) end
end
local visitAt
local function RecordStock()
  local npc = MerchantNpcID()
  if not npc then return end
  ns.db.vendorStock = ns.db.vendorStock or {}
  local st = ns.db.vendorStock[npc] or { items = {} }
  st.visited = visitAt or time()
  for i = 1, GetMerchantNumItems() or 0 do
    local itemID = GetMerchantItemID(i)
    if itemID then
      local _, _, available = MerchantItem(i)
      local e = st.items[itemID] or {}
      e.avail, e.seen = available, st.visited
      if available and available > 0 then e.inStock = st.visited end -- last time you saw it with stock
      st.items[itemID] = e
    end
  end
  ns.db.vendorStock[npc] = st
end

-- what you know about a pattern at a vendor, from your own visits:
-- nil (never visited), or { visited, present (at your last visit), avail, limited, lastInStock }
function V.Stock(npcID, itemID)
  local st = npcID and ns.db and ns.db.vendorStock and ns.db.vendorStock[npcID]
  if not (st and st.visited) then return nil end
  local e = st.items[itemID]
  local r = { visited = st.visited, present = e ~= nil and e.seen == st.visited }
  if e then r.avail, r.limited, r.lastInStock = e.avail, (e.avail or -1) >= 0, e.inStock end
  return r
end

-- what the trading camps charge in Merchant's Favor, read off the vendor: ns.db.favorSeen[itemID] = amount
local function RecordFavor()
  if not (GetMerchantItemCostInfo and GetMerchantItemCostItem) then return end
  for i = 1, GetMerchantNumItems() or 0 do
    local itemID = GetMerchantItemID(i)
    local n = itemID and GetMerchantItemCostInfo(i) or 0
    for k = 1, n do
      local _, value, link, name = GetMerchantItemCostItem(i, k)
      local isFavor = (type(link) == "string" and link:find("currency:" .. (ns.FAVOR_CURRENCY or 3402), 1, true))
        or (type(name) == "string" and name:find("Merchant's Favor", 1, true))
      if isFavor and value and value > 0 then
        ns.db.favorSeen = ns.db.favorSeen or {}
        ns.db.favorSeen[itemID] = value
      end
    end
  end
end

local function ScanMerchant()
  local title = NpcTitle()
  local db = ns.db.vendor
  pcall(RecordStock)
  pcall(RecordFavor)
  for i = 1, GetMerchantNumItems() or 0 do
    local itemID = GetMerchantItemID(i)
    local price, stack, available, extended = MerchantItem(i)
    -- only unlimited, gold-priced stock counts as "a vendor item"
    if itemID and price and price > 0 and not extended and available == -1 then
      local rec = db[itemID] or { types = {} }
      rec.price = math.floor(price / math.max(1, stack or 1) + 0.5)
      if title then rec.types[title] = true end
      rec.seen = time()
      db[itemID] = rec
    end
  end
end

-- what you pay a merchant, however you buy (our button or a click on the merchant's own window): counted once the
-- items are in your bags, so a purchase the game refused costs nothing
local buying = {}
local function OnMerchantBuy(index, quantity)
  local itemID = GetMerchantItemID(index)
  local price, stack, _, extended = MerchantItem(index)
  if not (ns.char and itemID and price and price > 0) or extended or not ns.Sales.IsMat(itemID) then return end
  stack = math.max(1, stack or 1)
  local b = buying[itemID]
  if not b then
    b = { qty = 0, total = 0, have = ns.Inventory.Have(itemID) }
    buying[itemID] = b
    C_Timer.After(1.5, function()
      buying[itemID] = nil
      local got = math.min(b.qty, ns.Inventory.Have(itemID) - b.have)
      if got > 0 then ns.Inventory.Purchase(itemID, got, b.total * got / b.qty, nil, b.have) end
    end)
  end
  local n = quantity or stack
  b.qty, b.total = b.qty + n, b.total + price * n / stack
end
ns.On("Init", function()
  if hooksecurefunc and BuyMerchantItem then
    hooksecurefunc("BuyMerchantItem", function(index, quantity) pcall(OnMerchantBuy, index, quantity) end)
  end
end)

-- buy `qty` of an item from the open merchant (one click buys it all, a stack at a time)
function V.Buy(itemID, qty)
  local index = V.MerchantIndex(itemID)
  if not index or qty <= 0 then return false end
  local _, stack = MerchantItem(index)
  stack = math.max(1, stack or 1)
  local most = math.max(1, GetMerchantItemMaxStack(index) or qty)
  local left = qty
  while left > 0 do
    local count = math.min(left, most)
    BuyMerchantItem(index, count)
    left = left - count
  end
  return true
end

ns.On("Init", function() ns.db.vendor = ns.db.vendor or {} end)
ns.RegisterEvent("MERCHANT_SHOW", function()
  V.open = true
  visitAt = time()
  pcall(ScanMerchant)
  ns.Fire("DataChanged", "merchant")
end)
ns.RegisterEvent("MERCHANT_UPDATE", function() if V.open then pcall(ScanMerchant) end end)
ns.RegisterEvent("MERCHANT_CLOSED", function()
  V.open = false
  ns.Fire("DataChanged", "merchant")
end)
