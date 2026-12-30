-- Moe Money Crafts — sale toasts: "Sold X: +38s profit (after 5% AH cut)".
local _, ns = ...
local Toast = {}
ns.Toasts = Toast

local K
local active = {}
local MAX = 3

-- stacked just above the chat box (above its tabs), newest at the bottom
local function Place()
  local chat = _G.ChatFrame1
  local y = 0
  for _, f in ipairs(active) do
    f:ClearAllPoints()
    if chat then f:SetPoint("BOTTOMLEFT", chat, "TOPLEFT", -4, 34 + y)
    else f:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", 20, 260 + y) end
    y = y + f:GetHeight() + 4
  end
end

function Toast.Show(icon, line1, line2)
  K = K or ns.UI.Kit
  local f = CreateFrame("Frame", nil, UIParent, "BackdropTemplate")
  f:SetSize(380, 44)
  f:SetScale(ns.Scale())
  f:SetFrameStrata("HIGH")
  K.Paint(f, { 0.07, 0.08, 0.09, 0.94 }, K.C.accent)
  local tex = f:CreateTexture(nil, "ARTWORK")
  tex:SetSize(28, 28); tex:SetPoint("TOPLEFT", 7, -8); tex:SetTexture(icon)
  tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  local a = K.Text(f, 12, K.C.text); a:SetPoint("TOPLEFT", tex, "TOPRIGHT", 8, 0); a:SetPoint("RIGHT", -8, 0); a:SetText(line1)
  local b = K.Text(f, 11, K.C.dim); b:SetPoint("TOPLEFT", a, "BOTTOMLEFT", 0, -3); b:SetPoint("RIGHT", -8, 0)
  b:SetWordWrap(true); b:SetText(line2) -- wraps instead of cutting off
  f:SetHeight(math.max(44, 14 + (a:GetStringHeight() or 12) + 3 + (b:GetStringHeight() or 12)))
  table.insert(active, 1, f)
  while #active > MAX do table.remove(active):Hide() end
  Place()
  C_Timer.After(7, function()
    for i, g in ipairs(active) do if g == f then table.remove(active, i) break end end
    f:Hide(); Place()
  end)
end

-- price you posted it at: Auctionator's posting history (Auctionator selling tab), if it has one
local function PostedPrice(itemID)
  local ok, price = pcall(function()
    local list = Auctionator.PostingHistory.db[tostring(itemID)]
    return list and list[#list] and list[#list].price
  end)
  if ok and type(price) == "number" and price > 0 then return price end
end

-- find a recipe that makes this item name — any of your characters' recipes first (account-wide:
-- an alt selling what your main crafted still gets the toast), then any recipe at all
local function RowForName(name)
  local function Match(spellID)
    local data = ns.RecipeData[spellID]
    local out = data and data.output and data.output.itemID
    return out and (ns.GetItemInfo(out) == name or ns.Engine.RecipeName({ spellID = spellID }) == name)
  end
  for _, ch in pairs(ns.db.characters or {}) do
    for line, set in pairs(ch.known or {}) do
      for spellID in pairs(set) do
        if Match(spellID) then return ns.Engine.Row(line, spellID, ns.Professions.Skill(line) or 0) end
      end
    end
  end
  for spellID, data in pairs(ns.RecipeData) do
    if ns.Thresholds[spellID] and Match(spellID) then return ns.Engine.Row(data.skillLine, spellID, ns.Professions.Skill(data.skillLine) or 0) end
  end
end

local recent = {}
local function OnSold(name)
  if not name or ns.db.toasts == false then return end
  name = name:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("^%[", ""):gsub("%]$", "")
  -- the same sale can arrive twice (notification + chat line): toast once
  if recent[name] and GetTime() - recent[name] < 3 then return end
  recent[name] = GetTime()
  local row = RowForName(name)
  if not row then return end -- not something you craft: no toast
  K = K or ns.UI.Kit
  local each = row.cost and row.cost / (row.yield or 1)
  local posted = PostedPrice(row.itemID)
  local profit, note
  if posted and each then
    profit, note = posted * ns.AH_CUT - each, "at your posted price, after 5% AH cut"
  elseif row.profit then
    profit, note = row.profit / (row.yield or 1), "estimated, after 5% AH cut"
  end
  local color = (profit or 0) >= 0 and "|cff66d17a" or "|cffeb6161"
  Toast.Show(ns.GetItemIcon(row.itemID), "Sold " .. name,
    profit and (color .. K.SignedMoney(profit) .. " profit|r  |cff8a8d94" .. note .. "|r") or "Sold")
end

-- The modern auction house announces sales with this event (the chat line is printed from it).
ns.RegisterEvent("AUCTION_HOUSE_SHOW_FORMATTED_NOTIFICATION", function(_, notification, text)
  local sold = Enum and Enum.AuctionHouseNotification and Enum.AuctionHouseNotification.AuctionSold
  if notification == sold then OnSold(text) end
end)

-- Older clients print "A buyer has been found for your auction of %s." as a system message.
local SOLD = ERR_AUCTION_SOLD_S and ("^" .. ERR_AUCTION_SOLD_S:gsub("%%s", "(.-)"):gsub("%.$", "%%.?") .. "$")
ns.RegisterEvent("CHAT_MSG_SYSTEM", function(_, msg)
  msg = ns.Readable(msg)
  local name = SOLD and msg and msg:match(SOLD)
  if name then OnSold(name) end
end)

ns.On("ToastToggle", function()
  ns.db.toasts = (ns.db.toasts == false)
  ns.Print("Sale toasts " .. (ns.db.toasts and "on" or "off") .. ".")
end)
