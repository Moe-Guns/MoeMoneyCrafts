-- Moe Money Crafts — what you have: this character (bags + bank) and your others (Syndicator).
local _, ns = ...
local I = {}
ns.Inventory = I

-- bags + bank (what you own); crafting itself only uses bags
function I.Have(itemID)
  return ns.GetItemCount(itemID, true) or 0
end

-- returns total on other characters and a list { {name, bags, bank, mail} }
function I.OnAlts(itemID)
  if not (Syndicator and Syndicator.API and Syndicator.API.GetInventoryInfoByItemID) then return 0, {} end
  local ok, info = pcall(Syndicator.API.GetInventoryInfoByItemID, itemID, true, true)
  if not ok or type(info) ~= "table" or type(info.characters) ~= "table" then return 0, {} end
  local me = ns.MyName()
  local total, list = 0, {}
  for _, c in ipairs(info.characters) do
    -- Syndicator names characters "Name-Realm": compare the name part, or this character counts twice
    -- (its own bags showed up again as "another character" — the crate bought 17 Silverleaf of 20)
    local name = type(c.character) == "string" and c.character:gsub("%-.*$", "") or c.character
    if name ~= me then
      local n = (c.bags or 0) + (c.bank or 0) + (c.mail or 0)
      if n > 0 then
        total = total + n
        list[#list + 1] = { name = name, bags = c.bags or 0, bank = c.bank or 0, mail = c.mail or 0, total = n }
      end
    end
  end
  table.sort(list, function(a, b) return a.total > b.total end)
  return total, list
end

ns.RegisterEvent("BAG_UPDATE_DELAYED", function()
  if ns.UI and ns.UI.IsShown and ns.UI.IsShown() then ns.Fire("DataChanged", "bags") end
end)

-- ---------------------------------------------------------------- waiting in the mailbox
-- Anything you buy on the auction house goes to your mailbox. Until you take it out, the mats show
-- "In mailbox" (not Buy again). Purchases add to it; opening the mailbox replaces it with what's really there.
local function Mail()
  ns.char.inMail = ns.char.inMail or {}
  return ns.char.inMail
end
function I.InMail(itemID)
  if not (ns.char and itemID) then return 0 end
  return Mail()[itemID] or 0
end
function I.AddToMail(itemID, qty, total)
  if not (ns.char and itemID and qty and qty > 0) then return end
  local m = Mail()
  m[itemID] = (m[itemID] or 0) + qty
  if total and total > 0 then I.RecordPaid(itemID, qty, total) end
  ns.Fire("DataChanged", "mail")
end

-- what you actually paid for mats you bought on the AH (last 24 hours): the Making box / recipe panel price
-- those units at this, not at the scan price — so buying doesn't "recalibrate" the profit to old numbers
I.PAID_HOURS = 24
function I.RecordPaid(itemID, qty, total)
  ns.char.paid = ns.char.paid or {}
  local p = ns.char.paid[itemID]
  if p and time() - (p.time or 0) > I.PAID_HOURS * 3600 then p = nil end
  p = p or { qty = 0, total = 0 }
  p.qty, p.total, p.time = p.qty + qty, p.total + total, time()
  ns.char.paid[itemID] = p
end
-- { qty, unit } of recent purchases of this item, or nil
function I.Paid(itemID)
  local p = ns.char and ns.char.paid and ns.char.paid[itemID]
  if not p or p.qty <= 0 or time() - (p.time or 0) > I.PAID_HOURS * 3600 then return nil end
  return p.qty, p.total / p.qty
end
I.mailOpen = false
local function ReadInbox()
  if not (GetInboxNumItems and GetInboxItem) then return end
  local n = GetInboxNumItems() or 0
  local counts = {}
  for i = 1, n do
    for a = 1, (ATTACHMENTS_MAX_RECEIVE or 16) do
      local _, itemID, _, count = GetInboxItem(i, a)
      if itemID then counts[itemID] = (counts[itemID] or 0) + (count or 1) end
    end
  end
  ns.char.inMail = counts
  ns.Fire("DataChanged", "mail")
end
I.ReadInbox = ReadInbox
ns.RegisterEvent("MAIL_SHOW", function() I.mailOpen = true; C_Timer.After(0.5, ReadInbox) end)
ns.RegisterEvent("MAIL_INBOX_UPDATE", function() if I.mailOpen then ReadInbox() end end)
ns.RegisterEvent("MAIL_CLOSED", function() if I.mailOpen then I.mailOpen = false; ReadInbox() end end)
-- the mailbox can close without MAIL_CLOSED (walking away, the newer interaction frames): the mail window hiding,
-- or the game's "interaction ended" event, also count — otherwise Take stayed lit with no mailbox open
local function MailGone()
  if I.mailOpen then I.mailOpen = false; ReadInbox() end
end
function I.CheckMailOpen()
  if I.mailOpen and _G.MailFrame and _G.MailFrame.IsShown and not _G.MailFrame:IsShown() then MailGone() end
  return I.mailOpen
end
ns.RegisterEvent("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", function(_, kind)
  local T = Enum and Enum.PlayerInteractionType
  if T and kind == T.MailInfo then MailGone() end
  if T and kind == T.Banker and I.bankOpen then I.bankOpen = false; ns.Fire("DataChanged", "bank") end
end)
ns.On("Init", function()
  if _G.MailFrame and _G.MailFrame.HookScript then _G.MailFrame:HookScript("OnHide", MailGone) end
end)

-- ---------------------------------------------------------------- taking mats out of the bank
I.bankOpen = false
ns.RegisterEvent("BANKFRAME_OPENED", function() I.bankOpen = true; ns.Fire("DataChanged", "bank") end)
ns.RegisterEvent("BANKFRAME_CLOSED", function() I.bankOpen = false; ns.Fire("DataChanged", "bank") end)

local CC = C_Container or {}
local function NumSlots(bag) return (CC.GetContainerNumSlots and CC.GetContainerNumSlots(bag)) or 0 end
local function SlotInfo(bag, slot)
  local info = CC.GetContainerItemInfo and CC.GetContainerItemInfo(bag, slot)
  if info then return info.itemID, info.stackCount or 0, info.isLocked end
end

-- the bank's containers. Forever (like retail) keeps the bank in character bank tabs (Enum.BagIndex.CharacterBankTab_1..9);
-- older clients use the main bank (-1) plus bank bags after your own bags. (The old list started at bag 5 — that's
-- your reagent bag on Forever — and missed the bank tabs, so Take from the bank found nothing.)
function I.BankBags()
  local B, list = Enum and Enum.BagIndex, {}
  if B and B.CharacterBankTab_1 then
    for i = 1, 9 do local v = B["CharacterBankTab_" .. i]; if v then list[#list + 1] = v end end
    return list
  end
  list[1] = (B and B.Bank) or BANK_CONTAINER or -1
  local first = (NUM_BAG_SLOTS or 4) + 1
  for bag = first, first + (NUM_BANKBAGSLOTS or 7) - 1 do list[#list + 1] = bag end
  return list
end
local BankBags = I.BankBags

-- a bag spot that can take `count` of itemID: a partial stack of it, else an empty slot
local function BagSpot(itemID, count)
  local maxStack = select(8, ns.GetItemInfo(itemID)) or 1
  local empty
  for bag = 0, NUM_BAG_SLOTS or 4 do
    for slot = 1, NumSlots(bag) do
      local id, n, locked = SlotInfo(bag, slot)
      if id == itemID and not locked and n + count <= maxStack then return bag, slot end
      if not id and not empty then empty = { bag, slot } end
    end
  end
  if empty then return empty[1], empty[2] end
end

-- move exactly `count` of an item from the bank to your bags (bank must be open). Returns how many moved.
function I.TakeFromBank(itemID, count)
  if not I.bankOpen or count <= 0 or InCombatLockdown() then return 0 end
  local left = count
  for _, bag in ipairs(BankBags()) do
    for slot = 1, NumSlots(bag) do
      if left <= 0 then return count end
      local id, n, locked = SlotInfo(bag, slot)
      if id == itemID and not locked and n > 0 then
        if n <= left then
          CC.UseContainerItem(bag, slot) -- whole stack to your bags
          left = left - n
        else
          local tb, ts = BagSpot(itemID, left)
          if not tb then ns.Print("Your bags are full."); return count - left end
          CC.SplitContainerItem(bag, slot, left) -- just what's needed
          CC.PickupContainerItem(tb, ts)
          if CursorHasItem and CursorHasItem() then ClearCursor() end
          left = 0
        end
      end
    end
  end
  return count - left
end
