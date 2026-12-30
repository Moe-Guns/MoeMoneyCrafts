-- Moe Money Crafts — the window: profession tabs, three lists, and the craft panel.
local _, ns = ...
local UI = {}
ns.UI = UI

-- ---------------------------------------------------------------- look
local C = {
  bg = { 0.07, 0.08, 0.09, 1 }, panel = { 0.11, 0.12, 0.14, 1 }, row = { 0.13, 0.14, 0.17, 1 },
  rowHover = { 0.17, 0.18, 0.22, 1 }, border = { 0.20, 0.21, 0.25, 1 },
  text = { 0.94, 0.94, 0.95 }, dim = { 0.71, 0.73, 0.77 }, accent = { 0.89, 0.71, 0.29 },
  good = { 0.40, 0.82, 0.48 }, bad = { 0.92, 0.38, 0.38 }, warn = { 0.96, 0.80, 0.33 },
}
local DIFF = {
  [0] = { 1.00, 0.50, 0.25 }, [1] = { 1.00, 1.00, 0.00 }, [2] = { 0.25, 0.75, 0.25 },
  [3] = { 0.55, 0.55, 0.55 }, [-1] = { 0.90, 0.20, 0.20 },
}
local DIFF_NAME = { [0] = "orange", [1] = "yellow", [2] = "green", [3] = "grey", [-1] = "too high" }
local WHITE = "Interface\\Buttons\\WHITE8X8"
local FONT = STANDARD_TEXT_FONT

-- In combat the game won't let an add-on show, hide, move or resize a window that holds secure buttons
-- (Craft, Practise) — "ADDON BLOCKED". Anything like that waits here and runs when combat ends;
-- the same kind of request replaces an older one (e.g. dock then undock → just undock).
local afterCombat, afterOrder = {}, {}
function UI.AfterCombat(key, fn)
  if not afterCombat[key] then afterOrder[#afterOrder + 1] = key end
  afterCombat[key] = fn
end
local function Busy(key, fn)
  if not InCombatLockdown() then return false end
  UI.AfterCombat(key, fn)
  return true
end
UI.Busy = Busy
ns.RegisterEvent("PLAYER_REGEN_ENABLED", function()
  local q, order = afterCombat, afterOrder
  afterCombat, afterOrder = {}, {}
  for _, k in ipairs(order) do if q[k] then pcall(q[k]) end end
  -- a list that changed during combat: bring it up to date once
  if UI.IsShown and UI.IsShown() then pcall(UI.Refresh) end
end)

local W, H = 460, 640 -- same width as the craft panel so the two views swap cleanly
local CW = 460 -- craft panel width
local ROWS = ns.TOP_N
local MATROWS = 8

local function Paint(f, bg, border)
  if not f.SetBackdrop then Mixin(f, BackdropTemplateMixin) end
  f:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
  f:SetBackdropColor(unpack(bg or C.panel))
  f:SetBackdropBorderColor(unpack(border or C.border))
end

local function Text(parent, size, color, justify)
  local fs = parent:CreateFontString(nil, "OVERLAY")
  fs:SetFont(FONT, size or 12, "")
  fs:SetTextColor(unpack(color or C.text))
  fs:SetJustifyH(justify or "LEFT")
  fs:SetWordWrap(false)
  return fs
end

local function Button(parent, w, h, label, size)
  local b = CreateFrame("Button", nil, parent, "BackdropTemplate")
  b:SetSize(w, h)
  Paint(b, C.row, C.border)
  b.label = Text(b, size or 11, C.text, "CENTER")
  b.label:SetPoint("CENTER")
  b.label:SetText(label or "")
  b:SetScript("OnEnter", function(self) if self:IsEnabled() then self:SetBackdropBorderColor(unpack(C.accent)) end end)
  b:SetScript("OnLeave", function(self) self:SetBackdropBorderColor(unpack(self.borderColor or C.border)) end)
  function b:SetLabel(t) self.label:SetText(t) end
  function b:SetTint(color)
    self.borderColor = color
    self:SetBackdropBorderColor(unpack(color or C.border))
  end
  b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  return b
end

-- where the main window's tooltips open. Across the bottom of the screen (UI.bottom) there's no room below or beside:
-- there they stand on top of the box, over what you point at. Anywhere else: as asked (anchor)
function UI.Tip(owner, anchor)
  local win, p = UI.bottom and _G.MoeMoneyCraftsFrame, owner
  while win and p and p ~= win do p = p:GetParent() end
  local left = win and p and owner:GetLeft()
  if not left then GameTooltip:SetOwner(owner, anchor) return end
  GameTooltip:SetOwner(owner, "ANCHOR_NONE")
  GameTooltip:ClearAllPoints()
  local sc = GameTooltip:GetEffectiveScale() or 1
  GameTooltip:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", left * (owner:GetEffectiveScale() or 1) / sc, ((win:GetTop() or 0) * (win:GetEffectiveScale() or 1) + 4) / sc)
end

local function Money(c) return ns.FormatMoney(c) end
-- "needs Tanning Rack" — and, for a rack, what one rack holds and its share per craft
function UI.StationLines(tt, row)
  local st = row and row.station
  if not st then return end
  tt:AddLine("Needs " .. ns.A(st.name) .. " nearby to craft.", 0.96, 0.8, 0.33, true)
  if st.window and row.perStation then
    tt:AddLine("One rack lasts " .. math.floor(st.window / 60) .. " min: good for up to " .. row.perStation .. " of these"
      .. (row.stationGuess and " (cast time estimated)" or "") .. ". It's used up when placed; camp items share a "
      .. math.floor((st.cooldown or 3600) / 60) .. "-min cooldown.", 0.8, 0.8, 0.8, true)
    if row.stationEach then
      tt:AddDoubleLine("  Rack share (included)", "-" .. ns.FormatMoney(row.stationEach) .. " each  |cff9a9da4(" .. ns.FormatMoney(row.stationCost, true) .. " ÷ " .. row.perStation .. ")|r", 0.8, 0.8, 0.8, 0.92, 0.38, 0.38)
    else
      tt:AddLine("  The rack's mats aren't priced yet — not counted in the profit.", 0.6, 0.6, 0.6, true)
    end
  end
end

local function SignedMoney(c)
  if c == nil then return "—" end
  return (c >= 0 and "+" or "") .. ns.FormatMoney(c)
end

local function ItemName(itemID)
  local name = ns.GetItemInfo(itemID)
  if not name then UI.waitingForItems = true end
  return name or ("item " .. itemID)
end

-- one craft's time, short: "3s", "12s", "1m 5s" (nil if the game doesn't say)
function UI.CraftTime(spellID)
  local secs = ns.Tracker and ns.Tracker.CraftSecs and ns.Tracker.CraftSecs(spellID)
  if not secs then return nil end
  secs = math.floor(secs + 0.5)
  if secs < 60 then return math.max(1, secs) .. "s" end
  return math.floor(secs / 60) .. "m" .. (secs % 60 > 0 and (" " .. secs % 60 .. "s") or "")
end

-- "95% sold on AH" (S.Fate), green when making it pays right now and red when it doesn't, + a word on how it sells
-- (a recipe that costs more than it brings in is never told to "make 5 to test the market")
local function SaleBracket(row)
  local sale, loses = row.sale, (row.profit or 0) <= 0
  local f = ns.Sales.Fate(row.itemID, sale)
  local text = "|cff" .. (not f.pct and "a8acb4" or (loses and "eb6161" or "66d17a")) .. f.text .. "|r"
  if not sale then return text, loses and "no sales yet" or "no sales yet — make 5 to test the market" end
  return text,
    sale.status == "proven" and "sells" or (sale.status == "slow" and "slow seller" or (loses and "mixed" or "mixed — make a few to test the market"))
end

-- ---------------------------------------------------------------- gold on its way
-- "Incoming 267g · 235 auctions": what you get if everything you have listed sells (S.Incoming); hover for the
-- profit in it and your gold now. Same line at the top of the main window and of "Which profession pays now".
local function BigMoney(c) -- whole gold from 10g up: the silver only makes it longer
  return c and math.abs(c) >= 100000 and (math.floor(c / 10000 + 0.5) .. "g") or ns.FormatMoney(c, true)
end
function UI.HourText(row) return BigMoney(row.hourly.gold) end -- the card and its hover
local function Auctions(n) return ns.ShortNum(n) .. (n == 1 and " auction" or " auctions") end
local function IncomingLine(parent)
  local b = CreateFrame("Button", nil, parent)
  b:SetHeight(18)
  b.short = false -- (the bottom box: no auction count, the hover has it)
  b.text = Text(b, 13, C.text)
  b.text:SetPoint("LEFT")
  function b:Update()
    local ok, inc = pcall(ns.Sales.Incoming)
    if not ok then ns.Report("incoming", inc, true); self:Hide() return end
    if inc.net > 0 then
      self.text:SetText("Incoming |cffe2b54a" .. BigMoney(inc.net) .. "|r" .. (inc.auctions and not self.short and ("  |cff9a9da4· " .. Auctions(inc.auctions) .. "|r") or ""))
    else
      self.text:SetText(self.short and "|cff9a9da4Nothing listed|r" or "|cff9a9da4Nothing listed on the AH|r")
    end
    self:SetWidth(math.max(60, self.text:GetStringWidth() or 0))
    self:Show()
  end
  b:SetScript("OnEnter", function(self)
    UI.Tip(self, "ANCHOR_BOTTOM")
    local ok, inc = pcall(ns.Sales.Incoming, true)
    if not ok then ns.Report("incoming", inc, true) return end
    local Y = { 0.89, 0.71, 0.29 }
    GameTooltip:AddLine("If everything listed sells", Y[1], Y[2], Y[3])
    GameTooltip:AddDoubleLine("You get, after the 5% cut", BigMoney(inc.net), 1, 1, 1, Y[1], Y[2], Y[3])
    if inc.profit then
      local up = inc.profit >= 0
      GameTooltip:AddDoubleLine("Profit in that, after mats", "about " .. (up and "+" or "") .. BigMoney(inc.profit), 1, 1, 1, up and 0.4 or 0.92, up and 0.82 or 0.38, up and 0.48 or 0.38)
      if inc.unpriced > 0 then GameTooltip:AddLine("  " .. ns.ShortNum(inc.unpriced) .. " of them left out: their mats aren't all priced", 0.6, 0.6, 0.6) end
    end
    GameTooltip:AddLine(" ")
    GameTooltip:AddDoubleLine("Gold you have now, all characters", BigMoney(inc.have), 1, 1, 1, 1, 1, 1)
    GameTooltip:AddDoubleLine("With everything sold", BigMoney(inc.have + inc.net), 1, 1, 1, Y[1], Y[2], Y[3])
    if #inc.chars > 0 then GameTooltip:AddLine(" ") end
    for _, c in ipairs(inc.chars) do
      GameTooltip:AddDoubleLine((c.name or "?") .. "  |cff9a9da4" .. (c.auctions and (Auctions(c.auctions) .. " · ") or "") .. "seen " .. ns.FormatAgo(c.at and time() - c.at) .. "|r",
        BigMoney(c.net), 1, 1, 1, 1, 1, 1)
    end
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("At the prices you listed them for; undercut and reposted lower, it's less. Each character is as it was when it last opened the auction house. Profit is for what you craft, with mats at today's prices. Gold waiting in the mailbox isn't in it.", 0.6, 0.6, 0.6, true)
    GameTooltip:Show()
  end)
  b:SetScript("OnLeave", function() GameTooltip:Hide() end)
  return b
end

-- ---------------------------------------------------------------- state
local state = { line = nil, tab = "skillups", row = nil, qty = ns.DEFAULT_BATCH }
local main, craft

local function SaveWindow()
  local w = ns.db.window or {}
  -- the position only counts while the window floats on its own (not docked to the book or a trainer)
  if not UI.docked and not UI.atTrainer then
    local point, _, relPoint, x, y = main:GetPoint()
    w.point, w.relPoint, w.x, w.y = point, relPoint, x, y
  end
  if not UI.atTrainer then w.line, w.tab = state.line, state.tab end
  ns.db.window = w
end

-- item tooltip inside our own windows, without the add-on's own tooltip block (already on screen)
-- best = add just the one big line: sell on the AH, vendor, disenchant or craft it
function UI.SetItemQuiet(itemID, best)
  if ns.Tooltip then ns.Tooltip.suppress = true end
  GameTooltip:SetItemByID(itemID)
  if ns.Tooltip then ns.Tooltip.suppress = false; ns.Tooltip.waiting = nil end
  if best and ns.Tooltip and ns.db.tooltip ~= false then
    ns.Tooltip.Await(GameTooltip, itemID, true)
    local spellID, line = ns.Tooltip.PickRecipe(itemID)
    local ok, err = pcall(function()
      local row = spellID and ns.Engine.Row(line, spellID, ns.Professions.Skill(line) or 0)
      if row and not ns.Tooltip.AsItem(row) then ns.Tooltip.BestMade(GameTooltip, row)
      else ns.Tooltip.BestUse(GameTooltip, itemID, ns.Sales.Disenchant(itemID), nil, false, nil, true) end
    end)
    if not ok then ns.Report("tooltip", err, true) end
  end
end

-- ---------------------------------------------------------------- shift-click: paste a name / link
-- Like shift-clicking an item anywhere else in the game: into the box you're typing in (AH search,
-- Auctionator search, chat), else the AH search bar, else chat.
-- put an item in the auction house search and run it (deals rows)
function UI.SearchAH(itemID)
  local bar = AuctionHouseFrame and AuctionHouseFrame:IsShown() and AuctionHouseFrame.SearchBar
  local name = ns.GetItemInfo(itemID)
  if bar and bar.SearchBox and name then
    if AuctionHouseFrame.SetDisplayMode and AuctionHouseFrameDisplayMode then pcall(AuctionHouseFrame.SetDisplayMode, AuctionHouseFrame, AuctionHouseFrameDisplayMode.Buy) end
    bar.SearchBox:SetText(name)
    if bar.StartSearch then pcall(bar.StartSearch, bar) end
    return true
  end
  return UI.ShiftLink(itemID)
end

function UI.ShiftLink(itemID, spellID)
  local name, link
  if itemID then name, link = ns.GetItemInfo(itemID)
  elseif spellID then
    link = GetSpellLink and GetSpellLink(spellID)
    name = GetSpellInfo and GetSpellInfo(spellID)
  end
  if not (name or link) then return false end
  local focus = GetCurrentKeyBoardFocus and GetCurrentKeyBoardFocus()
  if focus and not (craft and focus == craft.qtyBox) then
    local fname = focus.GetName and focus:GetName() or ""
    if fname:find("^ChatFrame%d+EditBox") then focus:Insert(link or name)
    else focus:SetText(name or ""); if focus.SetCursorPosition then focus:SetCursorPosition(#(name or "")) end end
    return true
  end
  local bar = AuctionHouseFrame and AuctionHouseFrame:IsShown() and AuctionHouseFrame.SearchBar
  if bar and bar.SearchBox and name then
    bar.SearchBox:SetText(name)
    return true
  end
  if link then
    if ChatFrameUtil and ChatFrameUtil.InsertLink then return ChatFrameUtil.InsertLink(link) end
    if ChatEdit_InsertLink then return ChatEdit_InsertLink(link) end
  end
  return false
end

-- what a row pastes: the pattern for a recipe you don't know yet, else the item (or the enchant)
-- where a recipe comes from, as a colored tag + details ("Vendor 9s 50c (Tirisfal Glades)")
local SOURCE = {
  trainer = { "Trainer", "66d17a" }, vendor = { "Vendor", "8cbfff" }, drop = { "World drop", "c08cff" },
  quest = { "Quest", "f5cc55" }, ah = { "Auction House", "e2b54a" }, pattern = { "Pattern", "9a9da4" },
  unknown = { "Source unknown", "9a9da4" },
}
-- limited supply / stock at a pattern vendor, from your own visits. Returns short text, long text, color.
function UI.VendorStockText(learn)
  if not (learn and learn.source == "vendor" and learn.vendors and learn.vendors[1] and learn.itemID) then return nil end
  local v = learn.vendors[1]
  local s = ns.Vendor.Stock(v.npcID, learn.itemID)
  local ago = function(t) return ns.FormatAgo(time() - t) end
  if not s then
    return "limited?", "Possibly limited supply: in Classic, pattern vendors often stock 1 at a time and restock after a while — not confirmed for Forever yet. Visit once and this turns into what you actually saw.", C.dim
  end
  if s.present and s.limited and (s.avail or 0) > 0 then
    return "limited · had " .. s.avail, "Limited supply: " .. v.name .. " had " .. s.avail .. " when you visited " .. ago(s.visited) .. ". It restocks after a while once bought.", C.warn
  elseif s.present and s.limited then
    return "sold out", "Sold out when you visited " .. ago(s.visited) .. " (limited supply — it restocks after a while)." .. (s.lastInStock and (" Last seen in stock " .. ago(s.lastInStock) .. ".") or ""), C.bad
  elseif s.present then
    return "always in stock", v.name .. " always has it (unlimited).", C.good
  else
    return "not there", "Not on " .. v.name .. " when you visited " .. ago(s.visited) .. " — limited supply someone bought, so it restocks after a while; check back." .. (s.lastInStock and (" Last seen in stock " .. ago(s.lastInStock) .. ".") or ""), C.bad
  end
end

function UI.SourceText(learn)
  local tag = SOURCE[learn.source or "pattern"] or SOURCE.pattern
  local text = "|cff" .. tag[2] .. tag[1] .. "|r"
  local detail = learn.where or ""
  if learn.source == "trainer" and learn.price then detail = ns.FormatMoney(learn.price, true) end
  if learn.favor then detail = "|cffe2b54a" .. learn.favor .. " Favor|r" .. (detail ~= "" and (" " .. detail) or "") end
  if detail ~= "" then text = text .. " " .. detail end
  return text
end

local function Spot(zone, x, y)
  if not zone then return "" end
  return zone .. (x and string.format(" (%.1f, %.1f)", x, y) or "")
end

-- { {left, right, r, g, b}, ... } describing where a recipe comes from
-- where the "how to get it" info comes from, so you know how sure it is
local PROVENANCE = {
  forever = "Source: Wowhead Forever data (via Naowh) — Forever-specific, community-confirmed",
  visit = "Source: your own trainer visit — confirmed",
  game = "Source: Forever game data (the pattern exists); where it drops or sells isn't listed yet",
}
function UI.HowToGet(learn, maxEach)
  maxEach = maxEach or 3
  local L = {}
  local function Add(left, right, color) L[#L + 1] = { left, right, color } end
  local function Provenance() if learn.provenance and PROVENANCE[learn.provenance] then Add(PROVENANCE[learn.provenance], nil, C.dim) end end
  local src, prof = learn.source, nil
  if src == "trainer" then
    Add("Learn it from your profession trainer" .. (learn.price and (" — " .. ns.FormatMoney(learn.price)) or "") .. ".")
  elseif src == "vendor" then
    Add("Sold by a vendor" .. (learn.favor and (" — " .. learn.favor .. " Merchant's Favor")
      or learn.vendorPrice and (" — " .. ns.FormatMoney(learn.vendorPrice)) or "") .. ":")
    for i, v in ipairs(learn.vendors or {}) do
      if i > maxEach then Add("  …and " .. (#learn.vendors - maxEach) .. " more") break end
      Add("  " .. v.name, Spot(v.zone, v.x, v.y))
    end
    if #(learn.vendors or {}) == 0 then Add("  only your other faction's vendors sell it", nil, C.dim) end
    local _, stockLong, stockColor = UI.VendorStockText(learn)
    if stockLong then Add("  " .. stockLong, nil, stockColor) end
    if learn.rep then Add("  Needs reputation: " .. learn.rep, nil, C.warn) end
    if learn.favor then
      local camp = ns.FAVOR_CAMP and ns.FAVOR_CAMP[UnitFactionGroup("player") or ""] or "the trading camp"
      if (learn.favorRep or 0) > 0 then Add("  Needs " .. (learn.favorRep == 2 and "Honored" or "Friendly") .. " with " .. camp, nil, C.warn) end
      local have = ns.Engine.FavorHave()
      if have then
        local short = learn.favor - have
        Add("  You have " .. have .. " Merchant's Favor" .. (short > 0 and (" — " .. short .. " more to go") or " — enough"), nil, short > 0 and C.warn or C.good)
      end
      if not learn.favorSeen then Add("  Favor price from wow-professions.com — confirmed once you open that vendor.", nil, C.dim) end
    end
    if learn.ahPrice then
      Add("Also on the auction house — " .. ns.FormatMoney(learn.ahPrice) .. (learn.vendorCheaper and "  (vendor is cheaper)" or ""), nil, learn.vendorCheaper and C.good or nil)
    end
  elseif src == "quest" then
    if #(learn.quests or {}) == 0 then Add("A quest reward (only for your other faction).", nil, C.dim) end
    for i, q in ipairs(learn.quests or {}) do
      if i > maxEach then break end
      Add("Quest: " .. q.name .. (q.level and (" (level " .. q.level .. ")") or ""))
      if q.giver then Add("  from " .. q.giver, Spot(q.zone, q.x, q.y)) end
    end
  elseif src == "drop" then
    Add("Drops in the world" .. (learn.dropLevel and (" from mobs around level " .. learn.dropLevel) or "") .. ".")
    for _, b in ipairs(learn.bosses or {}) do Add("  " .. b.name, b.zone or "") end
    for _, m in ipairs(learn.mobs or {}) do Add("  " .. m.name, (m.zone or "") .. (m.chance and string.format("  %.1f%%", m.chance) or "")) end
    Add(learn.ahPrice and ("Buy it on the auction house — " .. ns.FormatMoney(learn.ahPrice)) or "Buy it on the auction house (not seen in your last scan).", nil, C.accent)
  elseif src == "ah" then
    Add("On the auction house — " .. ns.FormatMoney(learn.ahPrice or 0) .. ".")
  else
    Add("Where it comes from isn't recorded yet — try the auction house.", nil, C.dim)
  end
  Provenance()
  return L
end

-- first place with map coordinates (vendor or quest giver) for the waypoint button
function UI.WaypointFor(learn)
  for _, v in ipairs(learn.vendors or {}) do if v.mapID and v.x then return v.name, v.mapID, v.x, v.y, v.zone end end
  for _, q in ipairs(learn.quests or {}) do if q.mapID and q.x then return q.giver or q.name, q.mapID, q.x, q.y, q.zone end end
end

function UI.ZoneName(mapID)
  local ok, info = pcall(C_Map.GetMapInfo, mapID)
  return ok and info and info.name or nil
end

-- the nearest trainer for a profession: map pin + arrow (or a chat line saying none is known yet)
function UI.TrainerWaypoint(line)
  local t = ns.Professions.NearestTrainer(line)
  if not t then
    ns.Print("No " .. ns.Professions.Name(line) .. " trainer location known yet. Talk to one once and MMC remembers where it stands.")
    return false
  end
  return UI.SetWaypoint(t.name .. (t.title and (" (" .. t.title .. ")") or ""), t.mapID, t.x, t.y, UI.ZoneName(t.mapID))
end

function UI.SetWaypoint(title, mapID, x, y, zone)
  if TomTom and TomTom.AddWaypoint then
    pcall(TomTom.AddWaypoint, TomTom, mapID, x / 100, y / 100, { title = title })
  elseif C_Map.CanSetUserWaypointOnMap and C_Map.CanSetUserWaypointOnMap(mapID) and UiMapPoint then
    C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(mapID, x / 100, y / 100))
    if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then C_SuperTrack.SetSuperTrackedUserWaypoint(true) end
  else
    ns.Print("Can't pin that map — head to " .. title .. ", " .. Spot(zone, x, y) .. ".")
    return false
  end
  ns.Print("Waypoint set: " .. title .. " — " .. Spot(zone, x, y) .. ".")
  return true
end

local function RowLinkTarget(row)
  if not row.known and row.learn and row.learn.itemID then return row.learn.itemID end
  return row.itemID, (not row.itemID) and row.spellID or nil
end

-- ---------------------------------------------------------------- main window
local function BuildMain()
  main = CreateFrame("Frame", "MoeMoneyCraftsFrame", UIParent, "BackdropTemplate")
  main:SetSize(W, H)
  main:SetScale(ns.Scale())
  main:SetFrameStrata("HIGH")
  main:SetClampedToScreen(true)
  main:SetMovable(true)
  main:EnableMouse(true)
  main:RegisterForDrag("LeftButton")
  main:SetScript("OnDragStart", function(self) if not UI.docked and not UI.atTrainer and not InCombatLockdown() then self:StartMoving() end end)
  main:SetScript("OnDragStop", function(self) self:StopMovingOrSizing(); if not UI.docked then SaveWindow() end end)
  Paint(main, C.bg, C.border)
  local pos = ns.db.window
  if pos and pos.point then main:SetPoint(pos.point, UIParent, pos.relPoint, pos.x, pos.y)
  else main:SetPoint("CENTER", UIParent, "CENTER", -200, 40) end
  tinsert(UISpecialFrames, "MoeMoneyCraftsFrame")
  main:Hide()
  main:SetScript("OnHide", function()
    if craft then craft:Hide() end
    if not UI.shrinking and UI.ForgetShrink then UI.ForgetShrink() end
  end)

  -- header
  local title = Text(main, 17, C.accent)
  title:SetPoint("TOPLEFT", 16, -14)
  title:SetText("Moe Money Crafts")
  main.scan = Text(main, 12, C.dim)
  main.scan:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -3)
  local close = Button(main, 26, 26, "×", 16)
  close:SetPoint("TOPRIGHT", -10, -10)
  close:SetScript("OnClick", function()
    if Busy("close", function() main:Hide() end) then ns.Print("The window closes as soon as combat ends.") return end
    main:Hide()
  end)
  main.title, main.close = title, close
  -- Menu: Suit Up, Cooldowns, Batches, text size, where the recipes sit (UI.RefreshMenu fills it in)
  UI.BuildMenu(main, close)
  -- gold tally: "Week +12g 30s" (up or down on the AH, from Journalator); click = Journalator's full report
  local gold = Button(main, 150, 26, "Gold", 13)
  gold:SetPoint("RIGHT", main.menuBtn, "LEFT", -6, 0)
  gold:SetScript("OnClick", function()
    if SlashCmdList and SlashCmdList.Journalator then SlashCmdList.Journalator("")
    else ns.Print("The gold report comes from Journalator — install it to see gold by day, month and item.") end
  end)
  gold:SetScript("OnEnter", function(self)
    UI.Tip(self, "ANCHOR_BOTTOM")
    GameTooltip:AddLine("Crafting profit")
    GameTooltip:AddLine("All your characters on this realm: what you crafted and sold (AH after the 5% cut, and vendors), plus enchanting customers, minus crafting mats you bought (AH and vendors), minus deposits lost on crafted items.", 1, 1, 1, true)
    for _, p in ipairs({ { 1, "Last 24 hours" }, { 7, "Last 7 days" }, { 30, "Last 30 days" } }) do
      local t, reading = ns.Sales.Tally(p[1])
      if reading then
        if p[1] == 1 then GameTooltip:AddLine(" "); GameTooltip:AddLine("Still reading your sales. This takes a few seconds after you log in.", 0.96, 0.8, 0.33, true) end
      elseif t then
        GameTooltip:AddLine(" ")
        local c = t.net >= 0 and { 0.4, 0.82, 0.48 } or { 0.92, 0.38, 0.38 }
        GameTooltip:AddDoubleLine(p[2], SignedMoney(t.net), 0.89, 0.71, 0.29, c[1], c[2], c[3])
        GameTooltip:AddDoubleLine("  Crafted, sold on the AH (" .. t.craftedSold .. ", after cut)", Money(t.crafted), 1, 1, 1, 1, 1, 1)
        if t.vendorCrafted > 0 then GameTooltip:AddDoubleLine("  Crafted, sold to vendors (" .. t.vendorSold .. ")", Money(t.vendorCrafted), 1, 1, 1, 1, 1, 1) end
        if t.enchant > 0 then GameTooltip:AddDoubleLine("  Enchanting customers (" .. t.enchants .. ")", Money(t.enchant), 1, 1, 1, 1, 1, 1) end
        GameTooltip:AddDoubleLine("  Crafting mats bought", "-" .. Money(t.mats), 1, 1, 1, 1, 1, 1)
        GameTooltip:AddDoubleLine("  Lost deposits", "-" .. Money(t.lostDeposits), 1, 1, 1, 1, 1, 1)
        if t.otherSales > 0 or t.otherBought > 0 then
          GameTooltip:AddLine("  Not counted: other AH sales " .. Money(t.otherSales) .. " (loot, gathering) · other buys " .. Money(t.otherBought) .. " (gear, bags…)", 0.6, 0.6, 0.6, true)
        end
      end
    end
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("A sale counts once you collect its gold from the mailbox. Crafted = what Moe Money Crafts saw you make (from when it started logging); before that, items a recipe you know makes. Click for Journalator's full report.", 0.6, 0.6, 0.6, true)
    GameTooltip:Show()
  end)
  gold:SetScript("OnLeave", function() GameTooltip:Hide() end)
  main.goldButton = gold
  -- what you've crafted and still have, and what to make more of (Stock.lua)
  local stock = Button(main, 64, 22, "Stock", 12)
  stock:SetScript("OnClick", function() GameTooltip:Hide(); ns.StockWindow.Toggle() end)
  stock:SetScript("OnEnter", function(self) ns.StockWindow.ButtonTip(self) end)
  stock:SetScript("OnLeave", function() GameTooltip:Hide() end)
  stock:SetPoint("TOPRIGHT", -182, -42)
  main.stockButton = stock
  -- gold on its way, under the buttons and right of the profession icons
  main.incoming = IncomingLine(main)
  main.incoming:SetPoint("TOPRIGHT", -16, -70)

  -- profession icons
  main.profButtons = {}
  for i = 1, 5 do
    local b = CreateFrame("Button", nil, main, "BackdropTemplate")
    b:SetSize(34, 34)
    Paint(b, C.panel, C.border)
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetPoint("TOPLEFT", 2, -2); b.icon:SetPoint("BOTTOMRIGHT", -2, 2)
    b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    b:SetPoint("TOPLEFT", 16 + (i - 1) * 40, -56)
    b:SetScript("OnClick", function(self) state.line = self.line; state.row = nil; UI.Refresh(); SaveWindow() end)
    b:SetScript("OnEnter", function(self)
      UI.Tip(self, "ANCHOR_BOTTOM")
      GameTooltip:AddLine(self.prof.name)
      GameTooltip:AddLine(string.format("Skill %d / %d", self.prof.skill, self.prof.max), 1, 1, 1)
      GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    b:Hide()
    main.profButtons[i] = b
  end
  -- (no skill number or bar here: the crafting window beside it shows it, and so does hovering the icon — Moe, 2026-12-28)
  -- the next milestone: train the next rank / choose a specialization
  -- on the row under the buttons: the profession icons take the row below, and a chip there sat on top of them
  -- (the bottom box has no room for it: there it's a line in the menu)
  local chip = Button(main, 160, 22, "", 11)
  chip:SetPoint("TOPRIGHT", -16, -42)
  chip:SetScript("OnClick", function(self) UI.MilestoneClicked(self) end)
  chip:SetScript("OnEnter", function(self) self:SetBackdropBorderColor(unpack(C.accent)); UI.MilestoneTooltip(self) end)
  chip:SetScript("OnLeave", function(self) self:SetBackdropBorderColor(unpack(self.borderColor or C.border)); GameTooltip:Hide() end)
  chip:Hide()
  main.milestone = chip

  -- tabs
  local tabs = { { "skillups", "Skill-ups" }, { "maxprofit", "Profit" }, { "toget", "Recipes to get" }, { "browse", "Browse" }, { "slow", "Slow sellers" }, { "shop", "Shop" }, { "levelup", "Level up" } }
  main.tabs = {}
  local x = 14
  for _, t in ipairs(tabs) do
    local b = CreateFrame("Button", nil, main)
    b.key = t[1]
    b.label = Text(b, 14, C.dim, "CENTER")
    b.label:SetText(t[2])
    b.label:SetPoint("CENTER")
    local w = b.label:GetStringWidth() + 14
    b:SetSize(w, 28)
    b.w = w
    b:SetPoint("TOPLEFT", x, -100)
    x = x + w + 4
    b.line = b:CreateTexture(nil, "ARTWORK")
    b.line:SetColorTexture(unpack(C.accent))
    b.line:SetPoint("BOTTOMLEFT", 6, 0); b.line:SetPoint("BOTTOMRIGHT", -6, 0); b.line:SetHeight(2)
    b:SetScript("OnClick", function(self) state.tab = self.key; UI.Refresh(); SaveWindow() end)
    b:SetScript("OnEnter", function(self) if self.key == state.tab then UI.NoteTip(self, self.label:GetText()) end end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    main.tabs[#main.tabs + 1] = b
  end
  main.note = false -- the gray line about this list (the bottom box shows it on hover: UI.NoteTip)
  local sep = main:CreateTexture(nil, "ARTWORK")
  main.sep = sep
  sep:SetColorTexture(unpack(C.border))
  sep:SetPoint("TOPLEFT", 14, -129); sep:SetPoint("TOPRIGHT", -14, -129); sep:SetHeight(1)

  -- setup banner: impossible to miss when a profession window hasn't been read yet
  main.banner = CreateFrame("Frame", nil, main, "BackdropTemplate")
  main.banner:SetPoint("TOPLEFT", 14, -138)
  main.banner:SetPoint("TOPRIGHT", -14, -124)
  main.banner:SetHeight(46)
  Paint(main.banner, { 0.25, 0.20, 0.08, 1 }, C.accent)
  main.banner.icon = main.banner:CreateTexture(nil, "ARTWORK")
  main.banner.icon:SetSize(22, 22)
  main.banner.icon:SetPoint("LEFT", 9, 0)
  main.banner.icon:SetTexture("Interface\\Icons\\INV_Misc_Book_09")
  main.banner.text = Text(main.banner, 13, { 1, 0.86, 0.45 })
  main.banner.text:SetPoint("LEFT", main.banner.icon, "RIGHT", 8, 0)
  main.banner.text:SetPoint("RIGHT", -8, 0)
  main.banner.text:SetWordWrap(true)
  main.banner:Hide()
  -- smaller tip line (e.g. visit your trainer)
  -- "Undercut on 3 of your auctions" — hover lists them, click opens your auctions
  main.undercut = CreateFrame("Button", nil, main)
  main.undercut:SetHeight(18)
  main.undercut.text = Text(main.undercut, 12, C.bad)
  main.undercut.text:SetPoint("LEFT")
  main.undercut:SetScript("OnEnter", function(self)
    UI.Tip(self, "ANCHOR_BOTTOM")
    GameTooltip:AddLine("Undercut — someone's cheaper than you (all your characters)")
    for _, u in ipairs(self.list or {}) do
      GameTooltip:AddDoubleLine(ItemName(u.itemID) .. (u.qty > 1 and (" ×" .. u.qty) or "") .. "  |cff9a9da4" .. table.concat(u.who or {}, ", ") .. "|r",
        "yours " .. ns.FormatMoney(u.unit, true) .. " · lowest " .. ns.FormatMoney(u.lowest, true), 1, 1, 1, 0.92, 0.38, 0.38)
    end
    GameTooltip:AddLine("From today's auction house prices. Click to open your auctions.", 0.6, 0.6, 0.6, true)
    GameTooltip:Show()
  end)
  main.undercut:SetScript("OnLeave", function() GameTooltip:Hide() end)
  main.undercut:SetScript("OnClick", function()
    if AuctionHouseFrame and AuctionHouseFrame:IsShown() and AuctionHouseFrame.SetDisplayMode and AuctionHouseFrameDisplayMode then
      pcall(AuctionHouseFrame.SetDisplayMode, AuctionHouseFrame, AuctionHouseFrameDisplayMode.Auctions)
    end
  end)
  main.undercut:Hide()

  main.hint = Text(main, 12, C.warn)
  main.hint:SetPoint("TOPLEFT", 14, -138)
  main.hint:SetPoint("TOPRIGHT", -14, -124)
  main.hint:SetWordWrap(true)

  -- order switch (Skill-ups: surest / most profit · Profit: top movers / highest profit / gold per hour) + a one-line note
  main.switch = CreateFrame("Frame", nil, main)
  main.switch:SetSize(W - 28, 28)
  main.switch.buttons = {}
  for i, opt in ipairs({ { "surest", "Surest skill-up" }, { "profit", "Most profit" }, { "hour", "Gold per hour" } }) do
    local b = Button(main.switch, (W - 28) / 2, 28, opt[2], 13) -- (Refresh sizes them: two or three side by side)
    b:SetPoint("LEFT", (i - 1) * (W - 28) / 2, 0)
    b.key = opt[1]
    b:SetScript("OnClick", function(self)
      if state.tab == "maxprofit" then ns.db.profitSort = self.key
      elseif state.tab == "browse" then ns.db.browseSort = self.key
      elseif state.tab == "toget" then ns.db.trainerSort = self.key
      else ns.db.skillSort = self.key end
      UI.Refresh()
    end)
    b:HookScript("OnEnter", function(self)
      if self.key ~= "hour" then UI.NoteTip(self, self.label:GetText()) return end
      UI.Tip(self, "ANCHOR_BOTTOM")
      GameTooltip:AddLine("Gold per hour", 0.89, 0.71, 0.29)
      GameTooltip:AddLine("If you crafted it nonstop for an hour and it all sold. Making its parts counts; buying mats and posting doesn't.", 1, 1, 1, true)
      GameTooltip:AddLine("Left out: crafts with a cooldown, or no known craft time.", 0.7, 0.7, 0.7, true)
      GameTooltip:Show()
    end)
    b:HookScript("OnLeave", function() GameTooltip:Hide() end)
    main.switch.buttons[i] = b
  end
  main.switchNote = Text(main, 12, C.dim)
  main.switchNote:SetWordWrap(true)

  -- Browse filters: Learn now / All · which source
  main.browse = CreateFrame("Frame", nil, main)
  main.browse:SetSize(W - 28, 24)
  main.browse.buttons = {}
  local bx = 0
  for _, opt in ipairs({ { "mode", "now", "Learn now", 72 }, { "mode", "all", "All", 40 },
      { "src", "any", "Any source", 76 }, { "src", "trainer", "Trainer", 56 }, { "src", "vendor", "Vendor", 54 },
      { "src", "drop", "Drop", 44 }, { "src", "quest", "Quest", 48 } }) do
    if opt[2] == "any" then bx = bx + 12 end -- a gap between the two groups
    local b = Button(main.browse, opt[4], 24, opt[3], 11)
    b:SetPoint("LEFT", bx, 0)
    bx = bx + opt[4] + 2
    b.group, b.key = opt[1], opt[2]
    b:SetScript("OnClick", function(self)
      if self.group == "mode" then ns.db.browseMode = self.key else ns.db.browseSrc = self.key end
      UI.Refresh()
    end)
    main.browse.buttons[#main.browse.buttons + 1] = b
  end
  main.browse:Hide()

  -- Enchanting › Shop: Suggest · Open shop · work fees by enchant level · the ad as it will post
  main.shop = CreateFrame("Frame", nil, main)
  main.shop:SetSize(W - 28, 112)
  main.shop:SetPoint("TOPLEFT", 14, -138)
  main.shop.suggest = Button(main.shop, 140, 26, "Suggest", 12)
  main.shop.suggest:SetPoint("TOPLEFT", 0, 0)
  main.shop.suggest:SetScript("OnClick", function() ns.Enchant.Suggest() end)
  main.shop.suggest:HookScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:AddLine("Suggest modes")
    GameTooltip:AddLine("Sets each enchant to Free while it still gives you a skill-up, Paid when it doesn't, Off if its mats can't be priced — and stars your best ones for the ad, as many as fit. Change anything after.", 1, 1, 1, true)
    GameTooltip:Show()
  end)
  main.shop.suggest:HookScript("OnLeave", function() GameTooltip:Hide() end)
  main.shop.open = Button(main.shop, 140, 26, "Open shop", 12)
  main.shop.open:SetPoint("LEFT", main.shop.suggest, "RIGHT", 8, 0)
  main.shop.open:SetScript("OnClick", function() if ns.Enchant.open then ns.Enchant.Close() else ns.Enchant.Open() end end)
  main.shop.state = Text(main.shop, 12, C.dim, "RIGHT")
  main.shop.state:SetPoint("TOPRIGHT", 0, -6)
  main.shop.feeLabel = Text(main.shop, 12, C.dim)
  main.shop.feeLabel:SetPoint("TOPLEFT", 0, -38)
  main.shop.feeLabel:SetText("Work fee:")
  main.shop.fees = {}
  local fx = 62
  for i, b in ipairs(ns.Enchant.BRACKETS) do
    local fb = Button(main.shop, 88, 22, "", 11)
    fb:SetPoint("TOPLEFT", fx, -34)
    fx = fx + 92
    fb.bracket = i
    fb:SetScript("OnClick", function(self) UI.EditFee(self.bracket) end)
    fb:HookScript("OnEnter", function(self)
      local br = ns.Enchant.BRACKETS[self.bracket]
      GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
      GameTooltip:AddLine(string.format("Enchants learned at %d–%s", br[1], br[2] >= 300 and "300" or tostring(br[2])))
      GameTooltip:AddLine("Your fee for doing the enchant. With their mats it's the whole price; with yours it's added to the mats (AH price + 10%).", 1, 1, 1, true)
      local rate = ns.Enchant.GoingRate(self.bracket)
      if rate then GameTooltip:AddLine("People actually pay you about " .. Money(rate) .. " here.", 0.4, 0.82, 0.48, true) end
      GameTooltip:AddLine("Click to change.", 0.6, 0.6, 0.6)
      GameTooltip:Show()
    end)
    fb:HookScript("OnLeave", function() GameTooltip:Hide() end)
    main.shop.fees[i] = fb
  end
  main.shop.ad = Text(main.shop, 11, C.dim)
  main.shop.ad:SetPoint("TOPLEFT", 0, -64); main.shop.ad:SetPoint("TOPRIGHT", 0, -64)
  main.shop.ad:SetWordWrap(true)
  main.shop:Hide()

  -- Enchanting › Level up: route summary · practice items · the practise button · notes
  main.lvl = CreateFrame("Frame", nil, main)
  main.lvl:SetSize(W - 28, 90)
  main.lvl.summary = Text(main.lvl, 13, C.text)
  main.lvl.summary:SetPoint("TOPLEFT", 0, 0); main.lvl.summary:SetPoint("TOPRIGHT", 0, 0)
  main.lvl.summary:SetWordWrap(true)
  main.lvl.summary2 = Text(main.lvl, 11, C.dim)
  main.lvl.summary2:SetPoint("TOPLEFT", main.lvl.summary, "BOTTOMLEFT", 0, -3); main.lvl.summary2:SetPoint("RIGHT", main.lvl, "RIGHT", 0, 0)
  main.lvl.summary2:SetWordWrap(true)
  -- secure, so that while the game asks "replace the enchant?" the next press can say Yes
  local go = CreateFrame("Button", nil, main.lvl, "SecureActionButtonTemplate, BackdropTemplate")
  go:SetSize(W - 28, 30)
  Paint(go, C.row, C.accent)
  go.label = Text(go, 13, C.text, "CENTER")
  go.label:SetPoint("LEFT", 10, 0); go.label:SetPoint("RIGHT", -10, 0); go.label:SetWordWrap(true)
  go.SetLabel = function(self, t) self.label:SetText(t) end
  go:RegisterForClicks("AnyUp")
  main.lvl.go = go
  main.lvl.go:SetPoint("TOPLEFT", 0, -22)
  main.lvl.status = Text(main.lvl, 11, C.dim)
  main.lvl.status:SetWordWrap(true)
  main.lvl.go:SetScript("PostClick", function(self)
    if ns.Enchant.WasYesPress(self) then return end
    if ns.Enchant.Picking() then ns.Enchant.CancelPick() return end
    if rawget(self, "learnStep") then UI.TrainerWaypoint(ns.Enchant.LINE) return end
    local bankStep = rawget(self, "bankStep")
    if bankStep then -- "take it out of the bank": with the bank open, one click does it
      if ns.Inventory.bankOpen then ns.Enchant.TakeStepFromBank(bankStep) else ns.Print("Open your bank, then click again — it takes exactly what this step needs.") end
      return
    end
    local st = self.step
    if st and st.enchant and not ns.Enchant.PracticeLocation(st.slot) then ns.Enchant.ChooseItem(st.slot) else ns.Enchant.PracticeNext() end
  end)
  ns.Enchant.RegisterSecure(go)
  main.lvl.go:HookScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:AddLine("Practise the next enchant")
    GameTooltip:AddLine("Casts the cheapest next step onto your practice item for that slot. The game needs one press per cast — bind a key: Options › Key Bindings › Moe Money Crafts. When the game asks to replace the enchant, press once more for Yes.", 1, 1, 1, true)
    GameTooltip:Show()
  end)
  main.lvl.go:HookScript("OnLeave", function() GameTooltip:Hide() end)
  main.lvl.items = Text(main.lvl, 11, C.dim)
  main.lvl.items:SetWordWrap(true)
  main.lvl.pick = Button(main.lvl, 90, 20, "Change item", 11)

  main.lvl.pick:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  main.lvl.pick:SetScript("OnClick", function(_, mouse)
    -- any slot: click a bracer, a 2H weapon, boots … it's saved as the practice item for its own slot.
    -- While picking, a click (or right-click) cancels.
    if ns.Enchant.Picking() or mouse == "RightButton" then ns.Enchant.CancelPick() return end
    ns.Enchant.ChooseItem(nil)
  end)
  main.lvl.notes = Text(main.lvl, 11, C.warn)
  main.lvl.notes:SetWordWrap(true)
  main.lvl:Hide()

  -- rows scroll (up to 20)
  main.scroll = CreateFrame("ScrollFrame", nil, main)
  main.scroll:SetPoint("BOTTOMRIGHT", -14, 30)
  main.content = CreateFrame("Frame", nil, main.scroll)
  main.content:SetSize(W - 28, ROWS * 50)
  main.scroll:SetScrollChild(main.content)
  main.scroll:EnableMouseWheel(true)
  main.scroll:SetScript("OnMouseWheel", function(self, delta)
    local max = math.max(0, main.content:GetHeight() - self:GetHeight())
    -- (the bottom box shows three lines of cards: one line per notch)
    self:SetVerticalScroll(ns.Clamp(self:GetVerticalScroll() - delta * (UI.bottom and 66 or 100), 0, max))
    UI.UpdateThumb()
  end)
  main.thumb = main:CreateTexture(nil, "OVERLAY")
  main.thumb:SetColorTexture(unpack(C.accent))
  main.thumb:SetWidth(2)
  main.thumb:Hide()
  main.rows = {}
  local function MakeRow(i)
    local r = CreateFrame("Button", nil, main.content, "BackdropTemplate")
    r:SetSize(W - 28, 46)
    r:SetPoint("TOPLEFT", 0, -(i - 1) * 50)
    r:SetPoint("TOPRIGHT", 0, -(i - 1) * 50)
    r.index = i
    Paint(r, C.row, C.row)
    r.icon = r:CreateTexture(nil, "ARTWORK")
    r.icon:SetSize(32, 32); r.icon:SetPoint("LEFT", 7, 0)
    r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    r.name = Text(r, 15, C.text)
    r.name:SetPoint("TOPLEFT", r.icon, "TOPRIGHT", 10, 1)
    r.sub = Text(r, 12, C.dim)
    r.sub:SetPoint("BOTTOMLEFT", r.icon, "BOTTOMRIGHT", 10, -1)
    r.sub:SetPoint("RIGHT", r, "RIGHT", -104, 0)
    r.profit = Text(r, 15, C.good, "RIGHT")
    r.profit:SetPoint("TOPRIGHT", -10, -7)
    -- (AH) / (vendor): where the profit assumes you sell
    r.tag = Text(r, 11, C.dim, "RIGHT")
    r.tag:SetPoint("RIGHT", r.profit, "LEFT", -4, 0)
    r.name:SetPoint("RIGHT", r.tag, "LEFT", -6, 0)
    r.bracket = Text(r, 12, C.dim, "RIGHT")
    r.bracket:SetPoint("BOTTOMRIGHT", -10, 7)
    -- at a trainer: "Learn 20s" buys the recipe
    r.learnBtn = Button(r, 92, 28, "Learn", 12)
    r.learnBtn:SetPoint("RIGHT", -9, 0)
    r.learnBtn:SetScript("OnClick", function()
      local d = r.data
      if d and d.trainSpell and ns.Professions.Learn(d.trainSpell) then
        r.learnBtn:SetLabel("…"); r.learnBtn:Disable()
      end
    end)
    r.learnBtn:Hide()
    -- Deals at the auction house: buy it, but only at the deal price or less
    r.dealBtn = Button(r, 92, 28, "Buy", 12)
    r.dealBtn:SetPoint("RIGHT", -9, 0)
    r.dealBtn:SetScript("OnClick", function(_, mouse)
      if mouse == "RightButton" then if ns.AH.purchase then ns.AH.Cancel() end return end
      UI.DealBuyClicked(r.data)
    end)
    r.dealBtn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    r.dealBtn:HookScript("OnEnter", function(self)
      local d = r.data
      if not d then return end
      GameTooltip:SetOwner(self, "ANCHOR_LEFT")
      GameTooltip:AddLine("Buy at " .. Money(d.buy) .. " or less — never more")
      if self.n and self.n > 0 then GameTooltip:AddLine(self.n .. " listed at that price or less: " .. Money(self.cost) .. " in all.", 1, 1, 1, true) end
      GameTooltip:AddLine("Click for a quote, click again to confirm. Right-click cancels.", 0.6, 0.6, 0.6, true)
      GameTooltip:Show()
    end)
    r.dealBtn:HookScript("OnLeave", function() GameTooltip:Hide() end)
    r.dealBtn:Hide()
    -- Enchanting › Shop: Free / Your mats / Paid / Off, and a star to pin it into the ad's highlights
    r.modeBtn = Button(r, 84, 26, "", 12)
    r.modeBtn:SetPoint("RIGHT", -9, 0)
    r.modeBtn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    r.modeBtn:SetScript("OnClick", function(_, mouse)
      local o = r.data
      if not (o and o.shop) then return end
      if mouse == "RightButton" then UI.EditFee(nil, o) else ns.Enchant.CycleMode(o.spellID, o.mode) end
    end)
    r.modeBtn:HookScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_LEFT")
      GameTooltip:AddLine("Click: Free › Your mats › Paid › Off")
      GameTooltip:AddLine("Free = free with your mats (only while you have them) · Your mats = free when they bring mats · Paid = your mats + fee, or their mats + fee.", 1, 1, 1, true)
      GameTooltip:AddLine("Right-click: set this enchant's own fee.", 0.6, 0.6, 0.6)
      GameTooltip:Show()
    end)
    r.modeBtn:HookScript("OnLeave", function() GameTooltip:Hide() end)
    r.modeBtn:Hide()
    r.starBtn = CreateFrame("Button", nil, r)
    r.starBtn:SetSize(20, 20)
    r.starBtn:SetPoint("RIGHT", r.modeBtn, "LEFT", -6, 0)
    r.starBtn.tex = r.starBtn:CreateTexture(nil, "ARTWORK")
    r.starBtn.tex:SetAllPoints()
    r.starBtn.tex:SetTexture("Interface\\TargetingFrame\\UI-RaidTargetingIcon_1")
    r.starBtn:SetScript("OnClick", function() if r.data and r.data.shop then ns.Enchant.ToggleStar(r.data.spellID) end end)
    r.starBtn:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_LEFT")
      GameTooltip:AddLine("Put it in the ad")
      GameTooltip:AddLine("Only starred enchants go in your Trade/General ad. Everything that isn't Off is still in your whisper list.", 1, 1, 1, true)
      GameTooltip:Show()
    end)
    r.starBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
    r.starBtn:Hide()
    -- Enchanting › Level up: Buy the missing mats / find the cheapest green
    r.line3 = Text(r, 11, C.dim)
    r.line3:SetWordWrap(true)
    r.line3:Hide()
    r.lvlBtn = Button(r, 108, 26, "", 12)
    r.lvlBtn:SetPoint("RIGHT", -9, 0)
    r.lvlBtn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    r.lvlBtn:SetScript("OnClick", function(_, mouse)
      if mouse == "RightButton" then if ns.AH.purchase then ns.AH.Cancel() end return end
      UI.LevelRowClicked(r.data)
    end)
    r.lvlBtn:Hide()
    -- + Batch / In batch: add a recipe you know straight from the list
    r.batchBtn = Button(r, 66, 24, "+ Batch", 11)
    r.batchBtn:SetPoint("RIGHT", -8, 0)
    r.batchBtn:SetScript("OnClick", function()
      local d = r.data
      if not (d and ns.Tracker.CanBatch(d)) then return end
      local q = ns.DEFAULT_BATCH
      ns.Tracker.ToggleBatch(d.line, d.spellID, q)
      UI.Refresh()
    end)
    r.batchBtn:SetScript("OnEnter", function(self)
      local d = r.data
      if not d then return end
      GameTooltip:SetOwner(self, "ANCHOR_LEFT")
      if ns.Tracker.InBatch(d.spellID) then
        GameTooltip:AddLine("In the batch")
        GameTooltip:AddLine("Click to take it out — nothing else changes.", 1, 1, 1, true)
      else
        local _, active = ns.Tracker.Batch()
        GameTooltip:AddLine("Add to the batch")
        GameTooltip:AddLine(active and "Adds it to what you're making now — its mats join the one shopping list."
          or "Pick a few, then Start batch: one box, one shopping list, buy everything at once. Change counts in the box.", 1, 1, 1, true)
      end
      GameTooltip:Show()
    end)
    r.batchBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
    r.batchBtn:Hide()
    r:SetScript("OnEnter", function(self)
      self:SetBackdropColor(unpack(C.rowHover))
      if self.data and self.data.header then UI.HeaderTooltip(self, self.data)
      elseif self.data and self.data.shop then UI.ShopTooltip(self, self.data)
      elseif self.data and self.data.kind == "tool" then UI.ToolTooltip(self, self.data)
      elseif self.data and (self.data.kind == "src" or self.data.casts) then UI.LevelTooltip(self, self.data)
      elseif self.data and not self.data.kind then UI.RowTooltip(self, self.data) end
    end)
    r:SetScript("OnLeave", function(self) self:SetBackdropColor(unpack(C.row)); GameTooltip:Hide() end)
    r:SetScript("OnClick", function(self)
      if not self.data then return end
      if self.data.header then
        local sec = self.data.section
        if sec.fold then
          ns.db.browseFold = ns.db.browseFold or {}
          ns.db.browseFold[sec.fold] = not ns.db.browseFold[sec.fold] or nil
          UI.Refresh()
        elseif sec.key == "grey" then ns.db.togetGreyOpen = not ns.db.togetGreyOpen; UI.Refresh()
        elseif sec.key == "spec" then
          ns.db.togetSpecOpen = ns.db.togetSpecOpen or {}
          ns.db.togetSpecOpen[sec.spec.spell] = not ns.db.togetSpecOpen[sec.spec.spell] or nil
          UI.Refresh()
        end
        return
      end
      if self.data.kind == "src" then UI.LevelRowClicked(self.data) return end
      if self.data.casts then -- enchants are practised from this page; a crafted item (wand) opens its recipe
        if not self.data.enchant then UI.LevelRowClicked(self.data) end
        return
      end
      if self.data.kind == "tool" then local a = UI.ToolAction(self.data); if a.run then a.run() end return end
      if self.data.shop then
        -- an enchant in the Shop: open its recipe panel (mats, ×N on hand, Buy at the AH)
        local row = ns.Engine.Row(ns.Enchant.LINE, self.data.spellID, ns.Professions.Skill(ns.Enchant.LINE) or 0)
        if row.known then UI.JumpToRecipe(row) end
        state.row, state.qty = row, 1
        UI.ShowCraft()
        return
      end
      if self.data.kind then UI.SearchAH(self.data.itemID) return end -- deals: search it on the AH
      if IsShiftKeyDown() then UI.ShiftLink(RowLinkTarget(self.data)) return end
      if self.data.known then UI.JumpToRecipe(self.data) end
      state.row = self.data
      state.qty = ns.DEFAULT_BATCH
      UI.ShowCraft()
    end)
    r:Hide()
    main.rows[i] = r
    return r
  end
  for i = 1, ROWS do MakeRow(i) end
  -- Browse can list hundreds of recipes: more rows are made when a list needs them
  function UI.EnsureRows(n) for i = #main.rows + 1, n do MakeRow(i) end end

  main.empty = Text(main, 13, C.dim, "CENTER")
  main.empty:SetPoint("TOP", 0, -200)
  main.empty:SetWidth(W - 60)
  main.empty:SetWordWrap(true)

  main.footer = Text(main, 11, C.dim)
  main.footer:SetPoint("BOTTOMLEFT", 14, 10)
  main.footer:SetPoint("BOTTOMRIGHT", -14, 10)

  -- batch bar: what you've picked with + Batch, Clear, and Start (or back to the box you're making)
  local bar = CreateFrame("Frame", nil, main, "BackdropTemplate")
  bar:SetPoint("BOTTOMLEFT", 14, 30); bar:SetPoint("BOTTOMRIGHT", -14, 30)
  bar:SetHeight(34)
  Paint(bar, { 0.17, 0.15, 0.08, 1 }, { 0.42, 0.35, 0.14, 1 })
  bar.start = Button(bar, 108, 26, "Start »", 13)
  bar.start:SetTint(C.accent)
  bar.start:SetPoint("RIGHT", -4, 0)
  bar.clear = Button(bar, 56, 26, "Clear", 12)
  bar.clear:SetPoint("RIGHT", bar.start, "LEFT", -6, 0)
  bar.textBtn = CreateFrame("Button", nil, bar)
  bar.textBtn:SetPoint("LEFT", 8, 0); bar.textBtn:SetPoint("RIGHT", bar.clear, "LEFT", -8, 0); bar.textBtn:SetHeight(30)
  bar.text = Text(bar.textBtn, 13, C.warn)
  bar.text:SetPoint("LEFT"); bar.text:SetPoint("RIGHT")
  bar.start:SetScript("OnClick", function()
    local _, active = ns.Tracker.Batch()
    if bar.mode == "last" then ns.UI.HideAll(); ns.Tracker.Resume()
    elseif active then ns.UI.HideAll(); ns.char.trackerMin = nil; ns.Tracker.Show() else ns.Tracker.Start() end
  end)
  bar.clear:SetScript("OnClick", function()
    if bar.mode == "last" then ns.char.lastJob = nil else ns.Tracker.ClearBatch() end
    UI.Refresh()
  end)
  bar.textBtn:SetScript("OnEnter", function(self)
    local list, active = ns.Tracker.Batch()
    if bar.mode == "last" then list = ns.char.lastJob.list end
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine(bar.mode == "last" and "Closed before it was finished" or (active and "Making now" or "Your batch"))
    for _, e in ipairs(list) do
      local r = ns.Engine.Row(e.line, e.spellID, ns.Professions.Skill(e.line) or 0)
      GameTooltip:AddLine((e.qty > 0 and (e.qty .. "× ") or "done  ") .. (ns.Engine.RecipeName(r) or "?"), 1, 1, 1)
    end
    GameTooltip:AddLine(active and "+ Batch on a recipe adds it here." or "Start opens one box with every recipe and one shopping list.", 0.6, 0.6, 0.6, true)
    GameTooltip:Show()
  end)
  bar.textBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
  bar:Hide()
  main.batchBar = bar
  UI.bottom = false -- (built in its side shape; UI.SetShape changes it)
end

-- ---------------------------------------------------------------- the menu
-- One button for what you use now and then, so the header stays clean (Moe, 2026-12-28)
function UI.BuildMenu(win, close)
  local btn = Button(win, 66, 26, "Menu", 13)
  btn:SetPoint("RIGHT", close, "LEFT", -6, 0)
  btn:SetScript("OnClick", function() UI.ToggleMenu() end)
  win.menuBtn = btn
  local menu = CreateFrame("Frame", nil, win, "BackdropTemplate")
  menu:SetFrameStrata("DIALOG")
  menu:SetClampedToScreen(true)
  menu:EnableMouse(true)
  menu:SetWidth(200)
  Paint(menu, C.bg, C.accent)
  menu:Hide()
  win.menu = menu
  menu.rows = {}
  -- keep: it stays open after a click (text size: click until it looks right)
  local function Row(label, run, tip, keep)
    local b = Button(menu, 188, 26, label, 13)
    b.label:ClearAllPoints(); b.label:SetPoint("LEFT", 10, 0); b.label:SetPoint("RIGHT", -8, 0); b.label:SetJustifyH("LEFT")
    b:SetScript("OnClick", function(self)
      if not keep then menu:Hide(); GameTooltip:Hide() end
      run(self)
      if keep then UI.RefreshMenu() end
    end)
    b:HookScript("OnEnter", function(self) tip(self) end)
    b:HookScript("OnLeave", function() GameTooltip:Hide() end)
    menu.rows[#menu.rows + 1] = b
    return b
  end
  local function Tip(self, title, text)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:AddLine(title)
    GameTooltip:AddLine(text, 1, 1, 1, true)
    GameTooltip:Show()
  end
  -- the next rank / specialization: only in the bottom box (beside the crafting window it has its own button)
  win.nextButton = Row("", function() UI.MilestoneClicked(win.milestone) end, function(self) UI.MilestoneTooltip(win.milestone, self) end)
  win.suitButton = Row("Suit Up", function() UI.ToggleSuit() end, function(self)
    Tip(self, "Suit Up", "The best armor your characters can craft for a friend: type their level, pick their class and what they want most.")
  end)
  win.cdButton = Row("Cooldowns", function() if ns.Cooldowns then ns.Cooldowns.Toggle() end end, function(self)
    Tip(self, "Cooldowns", "Transmutes, Mooncloth and the Salt Shaker on all your characters: when each is ready again, and what one use makes. Also /mmc cd.")
  end)
  -- the record of your last batches (and the way back to one closed early)
  win.histBtn = Row("Batches", function() if ns.History then ns.History.Toggle() end end, function(self)
    Tip(self, "Batches", "Your last batches, and the way back to one you closed before it was finished.")
  end)
  win.sizeButton = Row("Text size", function() ns.SetSize() end, function(self)
    Tip(self, "Text size", "Click for Normal › Large › Extra large.")
  end, true)
  win.boxButton = Row("Recipes", function() UI.ToggleBox() end, function(self)
    Tip(self, "Where the recipes sit", "While your crafting window is open: in a box at the bottom of the screen, or beside the crafting window. Click to switch.")
  end)
  win.moveButton = Row("Move this box", function() UI.MoveBox(true) end, function(self)
    Tip(self, "Move this box", "Drag it where you want it. It stays there until you move it again.")
  end)
  win:HookScript("OnHide", function() menu:Hide() end)
end

function UI.RefreshMenu()
  local menu = main and main.menu
  if not menu then return end
  local chip = main.milestone
  local nextUp = UI.bottom and (chip.offer or chip.rank) and chip.label:GetText()
  main.nextButton:SetLabel(nextUp or "")
  main.sizeButton:SetLabel("Text size: " .. ns.SIZE_NAMES[ns.db.size or "normal"])
  main.boxButton:SetLabel("Recipes: " .. (ns.db.box == false and "beside" or "bottom"))
  local y = -6
  for _, b in ipairs(menu.rows) do
    local on = true
    if b == main.nextButton then on = nextUp and true or false
    elseif b == main.moveButton then on = UI.bottom end
    b:SetShown(on)
    if on then b:ClearAllPoints(); b:SetPoint("TOPLEFT", 6, y); y = y - 28 end
  end
  menu:SetHeight(4 - y)
  menu:ClearAllPoints()
  if UI.bottom then menu:SetPoint("BOTTOMRIGHT", main.menuBtn, "TOPRIGHT", 0, 4)
  else menu:SetPoint("TOPRIGHT", main.menuBtn, "BOTTOMRIGHT", 0, -4) end
end
function UI.ToggleMenu()
  local menu = main and main.menu
  if not menu then return end
  if menu:IsShown() then menu:Hide() return end
  UI.RefreshMenu()
  menu:Show()
end

-- the gray line about this list, on hover (only in the bottom box; the side window prints it)
function UI.NoteTip(owner, title)
  if not (UI.bottom and main.note) then return end
  UI.Tip(owner, "ANCHOR_BOTTOM")
  GameTooltip:AddLine(title or "", 0.89, 0.71, 0.29)
  GameTooltip:AddLine(main.note, 1, 1, 1, true)
  GameTooltip:Show()
end

-- ---------------------------------------------------------------- two shapes, one window
-- While the crafting window is open the same window is a box across the bottom of the screen (Moe, 2026-12-28), or
-- (menu › Recipes: beside) the tall list beside it. Same buttons, same cards, same numbers: only their places change.
-- Enchanting's Shop and Level up need the height, so they always use the tall one.
-- Three lines of cards, two side by side (Moe, 2026-12-29).
local BOX = { W = 1124, H = 238, X = 182, CARD = 464, GAP = 6, TOP = -36 }
UI.BOX = BOX
function UI.WantBottom()
  return UI.docked and ns.db.box ~= false and state.tab ~= "shop" and state.tab ~= "levelup"
end
local function ScreenSize()
  local w, h = UIParent:GetWidth() or 0, UIParent:GetHeight() or 0
  return w >= 800 and w or 1365, h >= 400 and h or 768
end
-- the box is wide: bigger text never makes it wider than the screen
function UI.WindowScale()
  if not UI.bottom then return ns.Scale() end
  return math.min(ns.Scale(), (ScreenSize() - 16) / BOX.W)
end

function UI.SetShape()
  local b = UI.WantBottom() and true or false
  if UI.bottom == b then return end
  UI.bottom = b
  UI.dockKey = nil
  main.menu:Hide()
  UI.MoveBox(false)
  main:SetScale(UI.WindowScale())
  -- in front of everything on screen, like the batch across the top (Moe, 2026-12-28)
  if b then UI.sideLevel = main:GetFrameLevel() end
  main:SetFrameLevel(b and ns.Tracker.TOP_LEVEL or UI.sideLevel or 1)
  main.menu:SetFrameStrata("DIALOG")
  local function At(f, ...) f:ClearAllPoints(); f:SetPoint(...) end

  main.title:SetFont(FONT, b and 14 or 17, "")
  At(main.title, "TOPLEFT", b and 8 or 16, b and -7 or -14)
  main.scan:SetFont(FONT, b and 11 or 12, "")
  main.scan:SetWidth(b and BOX.X - 14 or 0)
  main.close:SetSize(b and 22 or 26, b and 22 or 26)
  At(main.close, "TOPRIGHT", b and -6 or -10, b and -6 or -10)
  main.menuBtn:SetSize(b and 58 or 66, b and 24 or 26)
  main.goldButton:SetSize(b and BOX.X - 12 or 150, b and 24 or 26)
  if b then
    At(main.goldButton, "TOPLEFT", 8, -72)
    At(main.menuBtn, "RIGHT", main.close, "LEFT", -6, 0) -- (next to the ×, like the tall list: Moe, 2026-12-29)
    At(main.incoming, "RIGHT", main.menuBtn, "LEFT", -10, 0)
  else
    At(main.menuBtn, "RIGHT", main.close, "LEFT", -6, 0)
    At(main.goldButton, "RIGHT", main.menuBtn, "LEFT", -6, 0)
    At(main.incoming, "TOPRIGHT", -16, -70)
  end
  main.stockButton:SetSize(b and BOX.X - 12 or 64, b and 24 or 22)
  if b then At(main.stockButton, "TOPLEFT", 8, -100) else At(main.stockButton, "TOPRIGHT", -182, -42) end
  main.incoming.short = b
  for i, p in ipairs(main.profButtons) do
    p:SetSize(b and 26 or 34, b and 26 or 34)
    At(p, "TOPLEFT", b and 8 + (i - 1) * 32 or 16 + (i - 1) * 40, b and -41 or -56)
  end
  main.sep:SetShown(not b)
  main.footer:SetShown(not b)
  main.content:SetWidth(b and BOX.CARD * 2 + BOX.GAP or W - 28)

  -- the picked batch: a bar under the list, or in the left column (what's in it above, the buttons below)
  local bar = main.batchBar
  bar:ClearAllPoints(); bar.start:ClearAllPoints(); bar.clear:ClearAllPoints(); bar.textBtn:ClearAllPoints()
  if b then
    bar:SetPoint("TOPLEFT", 8, -128); bar:SetSize(BOX.X - 12, 48)
    bar.start:SetSize(108, 24); bar.start:SetPoint("BOTTOMLEFT", 3, 3)
    bar.clear:SetSize(52, 24); bar.clear:SetPoint("BOTTOMRIGHT", -3, 3)
    bar.textBtn:SetPoint("TOPLEFT", 6, -2); bar.textBtn:SetPoint("TOPRIGHT", -6, -2); bar.textBtn:SetHeight(18)
  else
    bar:SetPoint("BOTTOMLEFT", 14, 30); bar:SetPoint("BOTTOMRIGHT", -14, 30); bar:SetHeight(34)
    bar.start:SetSize(108, 26); bar.start:SetPoint("RIGHT", -4, 0)
    bar.clear:SetSize(56, 26); bar.clear:SetPoint("RIGHT", bar.start, "LEFT", -6, 0)
    bar.textBtn:SetPoint("LEFT", 8, 0); bar.textBtn:SetPoint("RIGHT", bar.clear, "LEFT", -8, 0); bar.textBtn:SetHeight(30)
  end
  bar.text:SetFont(FONT, b and 12 or 13, "")
  if UI.docked then
    UI.PlaceDocked()
    if craft then UI.PlaceCraft() end
  else
    main:SetSize(W, H)
  end
end

-- the box's cards: two side by side; a heading takes a line of its own. Returns the height of it all
function UI.PlaceCards(list)
  local y, col = 0, 0
  for i, row in ipairs(list) do
    local r = main.rows[i]
    if r then
      r.custom = true
      r:ClearAllPoints()
      if row.header then
        if col == 1 then y, col = y + 66, 0 end
        r:SetHeight(26)
        r:SetPoint("TOPLEFT", 0, -y); r:SetPoint("TOPRIGHT", 0, -y)
        y = y + 28
      else
        r:SetWidth(BOX.CARD)
        r:SetPoint("TOPLEFT", col * (BOX.CARD + BOX.GAP), -y)
        if col == 1 then y, col = y + 66, 0 else col = 1 end
      end
    end
  end
  return y + (col == 1 and 66 or 0)
end

function UI.ToggleBox()
  if Busy("box", UI.ToggleBox) then ns.Print("The recipes move as soon as combat ends.") return end
  ns.db.box = (ns.db.box == false)
  if not UI.docked then
    ns.Print("Next time you open a crafting window, the recipes open " .. (ns.db.box and "in a box at the bottom." or "beside it."))
  end
  UI.Refresh()
end

-- Move this box: a cover you can grab anywhere (a card would catch the mouse); it locks when you let go
function UI.MoveBox(on)
  local m = rawget(main, "mover")
  if not on then if m then m:Hide() end return end
  if not UI.bottom or InCombatLockdown() then ns.Print("Can't move it in combat — try again after.") return end
  if not m then
    m = CreateFrame("Button", nil, main, "BackdropTemplate")
    m:SetAllPoints(main)
    Paint(m, { 0.12, 0.10, 0.04, 0.88 }, C.accent)
    m.text = Text(m, 16, C.accent, "CENTER")
    m.text:SetPoint("CENTER")
    m.text:SetText("Drag me where you want me. Click to leave me here.")
    m:RegisterForDrag("LeftButton")
    m:SetScript("OnDragStart", function() if not InCombatLockdown() then UI.moving = true; main:StartMoving() end end)
    m:SetScript("OnDragStop", function()
      if not UI.moving then return end
      main:StopMovingOrSizing()
      UI.moving = nil
      local k = (main:GetEffectiveScale() or 1) / (UIParent:GetEffectiveScale() or 1)
      ns.db.boxPos = { x = ((main:GetLeft() or 0) + BOX.W / 2) * k, y = (main:GetBottom() or 0) * k }
      UI.dockKey = nil
      UI.MoveBox(false)
      UI.PlaceDocked()
    end)
    m:SetScript("OnClick", function() UI.MoveBox(false) end)
    m:SetScript("OnHide", function() -- (you ran off or closed it halfway through a drag)
      if UI.moving then main:StopMovingOrSizing(); UI.moving, UI.dockKey = nil, nil end
    end)
    main.mover = m
  end
  m:SetFrameLevel(main:GetFrameLevel() + 50)
  m:Show()
end

-- ---------------------------------------------------------------- tell the guild
-- Not selling: "here's what I can make, some I'll do free, some with your mats — whisper me".
-- Every crafting profession on your characters on this realm (alts named), and the top two things
-- each one can make (the highest-skill recipes you know). Two guild lines at most, 255 characters each.
UI.GUILD_COOLDOWN = 600
local GUILD_LINES = { 164, 165, 197, 202, 171, 333 } -- Blacksmithing, Leatherworking, Tailoring, Engineering, Alchemy, Enchanting
function UI.GuildMessages()
  local realm = GetRealmName()
  local profs, tops = {}, {}
  for guid, ch in pairs(ns.db.characters or {}) do
    if not ch.realm or ch.realm == realm then
      for _, line in ipairs(GUILD_LINES) do
        local known = ch.known and ch.known[line]
        if known and next(known) and not UI.GuildSkipped(guid, line) then
          local skill = ch.scannedAt and ch.scannedAt[line]
          local name = ns.Professions.Name(line)
          local who = (guid ~= ns.playerGUID) and "alt" or ""
          -- the game's profession link (click it to see every recipe), saved when that window was open
          local link = (ch.tradeLinks and ch.tradeLinks[line]) or (line == 333 and ch.enchLink) or nil
          local entry = { line = line, text = name .. (skill and (" " .. skill) or ""), mine = who == "", skill = skill or 0, tops = {}, link = link }
          profs[#profs + 1] = entry
          -- the two best things it can make: highest-skill recipes it knows
          local best = {}
          for spellID in pairs(known) do
            if ns.RecipeData[spellID] then best[#best + 1] = { spellID = spellID, skill = ns.Engine.RecipeMinSkill(line, spellID) } end
          end
          table.sort(best, function(a, b) return a.skill > b.skill end)
          for i = 1, math.min(2, #best) do
            local d = ns.RecipeData[best[i].spellID]
            local n = ns.Engine.RecipeName({ spellID = best[i].spellID, itemID = d.output and d.output.itemID or nil })
            if n then entry.tops[#entry.tops + 1] = n end
          end
        end
      end
    end
  end
  if #profs == 0 then return {} end
  table.sort(profs, function(a, b) if a.mine ~= b.mine then return a.mine end return a.skill > b.skill end)
  -- your character's professions, then the rest grouped: "…, and on my other characters: Alchemy 150"
  -- (all your characters share a first name, so naming them doesn't help anyone)
  local own, alts, links = {}, {}, {}
  for _, p in ipairs(profs) do
    if p.mine then own[#own + 1] = p.text else alts[#alts + 1] = p.text end
    if p.link then links[#links + 1] = p.link end
    for _, n in ipairs(p.tops) do tops[#tops + 1] = n end -- your own professions' best things first
  end
  local enchanter = false
  for _, p in ipairs(profs) do if p.line == 333 and p.mine then enchanter = true end end
  local out = {}
  for _, tpl in ipairs(UI.GuildTemplates(enchanter)) do
    local professions = table.concat(own, " · ")
    if #alts > 0 then
      professions = (#own > 0 and (professions .. ", and on my other characters: ") or "on my characters: ") .. table.concat(alts, " · ")
    end
    local m = UI.ExpandGuild(tpl, professions, tops, links)
    if m then out[#out + 1] = m end
  end
  return out
end

-- left out of the guild message (unticked in Edit): ns.db.guildSkip["guid:line"] = true
function UI.GuildSkipped(guid, line) return ns.db.guildSkip ~= nil and ns.db.guildSkip[guid .. ":" .. line] == true end
function UI.SetGuildSkipped(guid, line, skip)
  ns.db.guildSkip = ns.db.guildSkip or {}
  ns.db.guildSkip[guid .. ":" .. line] = skip and true or nil
  if not next(ns.db.guildSkip) then ns.db.guildSkip = nil end
end
-- every profession on your characters on this realm, for the Include ticks (this character first)
function UI.GuildChoices()
  local realm, out = GetRealmName(), {}
  for guid, ch in pairs(ns.db.characters or {}) do
    if not ch.realm or ch.realm == realm then
      for _, line in ipairs(GUILD_LINES) do
        local known = ch.known and ch.known[line]
        if known and next(known) then
          local skill = ch.scannedAt and ch.scannedAt[line]
          out[#out + 1] = { guid = guid, line = line, mine = guid == ns.playerGUID, skill = skill or 0,
            text = ns.Professions.Name(line) .. (skill and (" " .. skill) or "") .. (guid ~= ns.playerGUID and (" |cff9a9da4(" .. (ch.name or "alt") .. ")|r") or "") }
        end
      end
    end
  end
  table.sort(out, function(a, b) if a.mine ~= b.mine then return a.mine end return a.skill > b.skill end)
  return out
end

-- your own wording (Edit next to Tell guild), or the default. {professions} and {best} get filled in.
function UI.GuildDefaults(enchanter)
  return {
    "Hey guild! I can craft" .. (enchanter and " and enchant" or "") .. " for you: {professions}. Need something made? Whisper me — some I can do free, others just bring your mats.",
    "Click to see my recipes: {links}",
  }
end
function UI.GuildTemplates(enchanter)
  local mine = ns.db.guildMsg
  if type(mine) == "table" and ((mine[1] or "") ~= "" or (mine[2] or "") ~= "") then return { mine[1] or "", mine[2] or "" } end
  return UI.GuildDefaults(enchanter)
end
-- cut to n bytes without splitting a letter (· — are 2–3 bytes)
local function Cut(str, n)
  if #str <= n then return str end
  local i = n - 3
  while i > 0 and str:byte(i + 1) and str:byte(i + 1) >= 128 and str:byte(i + 1) < 192 do i = i - 1 end
  return str:sub(1, i) .. "..."
end
-- one line: {professions} filled in, {best} gets as many things as still fit in 255; empty = not posted
-- {list} fillers: as many as fit in the room left (nil if none fit / nothing to show)
local function Fill(items, sep, room)
  local out, n = "", 0
  for _, t in ipairs(items or {}) do
    local add = (n > 0 and sep or "") .. t
    if #out + #add > room then break end
    out, n = out .. add, n + 1
  end
  return n > 0 and out or nil
end
function UI.ExpandGuild(tpl, professions, tops, links)
  tpl = (tpl or ""):gsub("[\r\n]+", " "):gsub("^%s+", ""):gsub("%s+$", "") -- chat lines can't hold line breaks
  if tpl == "" then return nil end
  local line = tpl:gsub("{professions}", function() return professions end)
  -- profession links first (a cut link would break the message), then {best} in what's left
  if line:find("{links}", 1, true) then
    if ns.db and ns.db.guildNoLinks then return nil end -- links turned off in Edit: that line isn't posted
    local rest = line:gsub("{links}", ""):gsub("{best}", "")
    local l = Fill(links, " ", 255 - #rest)
    if not l then return nil end
    line = line:gsub("{links}", function() return l end)
  end
  if line:find("{best}", 1, true) then
    local b = Fill(tops, ", ", 255 - (#line - #"{best}"))
    if not b then return nil end
    line = line:gsub("{best}", function() return b end)
  end
  if line:find("|H", 1, true) and #line > 255 then return nil end
  return Cut(line, 255)
end

-- the editor: two lines you can rewrite, a live preview, Save / Default / Cancel
local guildEdit
function UI.EditGuild()
  if not guildEdit then
    local f = CreateFrame("Frame", "MoeMoneyCraftsGuildEdit", UIParent, "BackdropTemplate")
    f:SetSize(460, 470)
    f:SetPoint("CENTER", 0, 80)
    f:SetFrameStrata("DIALOG")
    f:EnableMouse(true); f:SetMovable(true); f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving); f:SetScript("OnDragStop", f.StopMovingOrSizing)
    f:SetClampedToScreen(true)
    Paint(f, { 0.09, 0.10, 0.12, 0.99 }, C.accent)
    tinsert(UISpecialFrames, "MoeMoneyCraftsGuildEdit")
    local t = Text(f, 15, C.accent); t:SetPoint("TOPLEFT", 14, -12); t:SetText("Guild message")
    local help = Text(f, 11, C.dim)
    help:SetPoint("TOPLEFT", 14, -34); help:SetPoint("TOPRIGHT", -14, -34); help:SetWordWrap(true)
    help:SetText("Write it your way. |cffffffff{professions}|r = your professions and skill, then \"and on my other characters: …\". |cffffffff{links}|r = clickable profession links (they open your recipe list). |cffffffff{best}|r = the best things you can make, as many as fit. Each line is one guild message (255 letters max). Leave line 2 empty to post one line.")
    f.boxes = {}
    for i = 1, 2 do
      local lab = Text(f, 11, C.text)
      lab:SetPoint("TOPLEFT", 14, -76 - (i - 1) * 92); lab:SetText("Line " .. i)
      local bg = CreateFrame("Frame", nil, f, "BackdropTemplate")
      bg:SetPoint("TOPLEFT", 14, -92 - (i - 1) * 92); bg:SetPoint("TOPRIGHT", -14, -92 - (i - 1) * 92); bg:SetHeight(70)
      Paint(bg, C.panel, C.border)
      local box = CreateFrame("EditBox", nil, bg)
      box:SetPoint("TOPLEFT", 6, -6); box:SetPoint("BOTTOMRIGHT", -6, 6)
      box:SetMultiLine(true); box:SetAutoFocus(false); box:SetMaxLetters(255)
      box:SetFont(FONT, 12, "")
      box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
      box:SetScript("OnTextChanged", function() UI.GuildEditPreview() end)
      bg:EnableMouse(true); bg:SetScript("OnMouseDown", function() box:SetFocus() end)
      f.boxes[i] = box
    end
    f.preview = Text(f, 11, C.dim)
    -- which professions to mention: tick / untick (saved right away)
    local inc = Text(f, 11, C.text)
    inc:SetPoint("TOPLEFT", 14, -262); inc:SetText("Include  |cff9a9da4(click to leave one out)|r")
    -- profession links on / off (WoW Forever has a bug where others can't open them for some players)
    local lk = Button(f, 130, 20, "", 11)
    lk:SetPoint("TOPRIGHT", -14, -258)
    lk:SetScript("OnClick", function() ns.db.guildNoLinks = not ns.db.guildNoLinks or nil; UI.GuildEditTicks(); UI.GuildEditPreview() end)
    lk:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_TOP")
      GameTooltip:AddLine("Profession links")
      GameTooltip:AddLine("On: {links} posts clickable links to your recipe lists. Off: the line with {links} isn't posted. (On WoW Forever some players' links can't be opened by others — a known game bug.)", 1, 1, 1, true)
      GameTooltip:Show()
    end)
    lk:SetScript("OnLeave", function() GameTooltip:Hide() end)
    f.linksToggle = lk
    f.ticks = {}
    for k = 1, 9 do
      local b = Button(f, 140, 20, "", 11)
      b:SetPoint("TOPLEFT", 14 + ((k - 1) % 3) * 144, -278 - math.floor((k - 1) / 3) * 23)
      b.label:ClearAllPoints(); b.label:SetPoint("LEFT", 4, 0); b.label:SetPoint("RIGHT", -4, 0); b.label:SetJustifyH("LEFT")
      b:SetScript("OnClick", function(self)
        local c = self.choice
        if not c then return end
        UI.SetGuildSkipped(c.guid, c.line, not UI.GuildSkipped(c.guid, c.line))
        UI.GuildEditTicks(); UI.GuildEditPreview()
      end)
      b:Hide()
      f.ticks[k] = b
    end
    f.preview:SetPoint("TOPLEFT", 14, -352); f.preview:SetPoint("TOPRIGHT", -14, -352); f.preview:SetWordWrap(true)
    local save = Button(f, 90, 26, "Save", 12); save:SetTint(C.accent)
    save:SetPoint("BOTTOMRIGHT", -14, 12)
    local cancel = Button(f, 80, 26, "Cancel", 12); cancel:SetPoint("RIGHT", save, "LEFT", -6, 0)
    local def = Button(f, 80, 26, "Default", 12); def:SetPoint("BOTTOMLEFT", 14, 12)
    save:SetScript("OnClick", function()
      ns.db.guildMsg = { f.boxes[1]:GetText() or "", f.boxes[2]:GetText() or "" }
      if ns.db.guildMsg[1] == "" and ns.db.guildMsg[2] == "" then ns.db.guildMsg = nil end
      f:Hide(); ns.Print("Guild message saved.")
    end)
    cancel:SetScript("OnClick", function() f:Hide() end)
    def:SetScript("OnClick", function()
      local d = UI.GuildDefaults(UI.GuildEnchanter())
      f.boxes[1]:SetText(d[1]); f.boxes[2]:SetText(d[2]); UI.GuildEditPreview()
    end)
    def:SetScript("OnEnter", function(self) GameTooltip:SetOwner(self, "ANCHOR_TOP"); GameTooltip:AddLine("Put the original wording back (Save to keep it)"); GameTooltip:Show() end)
    def:SetScript("OnLeave", function() GameTooltip:Hide() end)
    f.save, f.cancel, f.default = save, cancel, def
    guildEdit = f
  end
  UI.GuildEditTicks()
  local cur = UI.GuildTemplates(UI.GuildEnchanter())
  guildEdit.boxes[1]:SetText(cur[1] or ""); guildEdit.boxes[2]:SetText(cur[2] or "")
  guildEdit:Show()
  UI.GuildEditPreview()
end
function UI.GuildEnchanter()
  local me = ns.db.characters and ns.playerGUID and ns.db.characters[ns.playerGUID]
  local k = me and me.known and me.known[333]
  return k ~= nil and next(k) ~= nil
end
function UI.GuildEditTicks()
  local f = guildEdit
  if not f then return end
  local on = not ns.db.guildNoLinks
  f.linksToggle:SetLabel((on and "|TInterface\\Buttons\\UI-CheckBox-Check:14|t " or "|TInterface\\Buttons\\UI-CheckBox-Up:14|t |cff6a6d74") .. "Profession links" .. (on and "" or "|r"))
  f.linksToggle:SetTint(on and C.accent or nil)
  local choices = UI.GuildChoices()
  for k, b in ipairs(f.ticks) do
    local c = choices[k]
    b.choice = c
    if c then
      local off = UI.GuildSkipped(c.guid, c.line)
      b:SetLabel((off and "|TInterface\\Buttons\\UI-CheckBox-Up:14|t |cff6a6d74" or "|TInterface\\Buttons\\UI-CheckBox-Check:14|t ") .. c.text .. (off and "|r" or ""))
      b:SetTint(off and nil or C.accent)
      b:Show()
    else
      b:Hide()
    end
  end
end

-- live preview of what will be posted, with your current professions filled in
function UI.GuildEditPreview()
  local f = guildEdit
  if not (f and f:IsShown()) then return end
  local saved = ns.db.guildMsg
  ns.db.guildMsg = { f.boxes[1]:GetText() or "", f.boxes[2]:GetText() or "" }
  local ok, msgs = pcall(UI.GuildMessages)
  ns.db.guildMsg = saved
  local lines = {}
  for i, m in ipairs(ok and msgs or {}) do lines[i] = "|cffffffff" .. m .. "|r  |cff6a6d74(" .. #m .. "/255)|r" end
  f.preview:SetText("Preview:\n" .. (#lines > 0 and table.concat(lines, "\n") or "|cffeb6161nothing to post|r"))
end
ns.On("GuildEdit", function() UI.EditGuild() end)
-- the game hands out a profession's link only while its window is open (your own, not someone's linked one)
ns.On("DataChanged", function(what)
  if not (what == "recipes" or what == "tradeskill") then return end
  local line = ns.Professions.openLine
  if not (line and ns.char and C_TradeSkillUI and C_TradeSkillUI.GetTradeSkillListLink) then return end
  if C_TradeSkillUI.IsTradeSkillLinked and C_TradeSkillUI.IsTradeSkillLinked() then return end
  local ok, link = pcall(C_TradeSkillUI.GetTradeSkillListLink)
  if ok and type(link) == "string" and link:find("|Htrade:", 1, true) then
    ns.char.tradeLinks = ns.char.tradeLinks or {}
    ns.char.tradeLinks[line] = link
  end
end)

function UI.GuildPost()
  if not (IsInGuild and IsInGuild()) then ns.Print("You're not in a guild on this character.") return false end
  local wait = (UI.guildPostedAt or 0) + UI.GUILD_COOLDOWN - time()
  if wait > 0 then ns.Print("You told the guild " .. ns.FormatAgo(time() - UI.guildPostedAt) .. " — wait " .. math.ceil(wait / 60) .. " min so it doesn't spam.") return false end
  local msgs = UI.GuildMessages()
  if #msgs == 0 then ns.Print("Open your profession windows once so I know what you can make.") return false end
  for _, m in ipairs(msgs) do SendChatMessage(m, "GUILD") end
  UI.guildPostedAt = time()
  return true
end
ns.On("GuildPost", function() UI.GuildPost() end)

-- shows the batch bar when there's a batch (picked, or being made); returns the space it takes
function UI.UpdateBatchBar()
  local bar = main and main.batchBar
  if not bar then return 0 end
  local list, active = ns.Tracker.Batch()
  bar.mode = nil
  -- nothing picked, nothing running, but a batch closed before it was finished: bring it back from here
  local last = ns.char and ns.char.lastJob
  if #list == 0 and not active and last and last.list and #last.list > 0 then
    local n = 0
    for _, e in ipairs(last.list) do n = n + math.max(0, e.qty) end
    bar.mode = "last"
    bar.text:SetText((UI.bottom and "Closed: |cffffffff" or "Batch closed: |cffffffff") .. #last.list .. (#last.list == 1 and " recipe" or " recipes") .. " · " .. n .. " left|r")
    bar.start:SetLabel("Bring back »"); bar.clear:SetLabel("Forget"); bar.clear:Show()
    bar:Show()
    return 40
  end
  if #list == 0 then bar:Hide() return 0 end
  local n = 0
  for _, e in ipairs(list) do n = n + math.max(0, e.qty) end
  if active then
    -- (the bottom box stays up while you craft: the count is on the batch itself, across the top)
    bar.text:SetText(UI.bottom and ("Making |cffffffff" .. #list .. (#list == 1 and " recipe|r" or " recipes|r"))
      or ("Making a batch: |cffffffff" .. #list .. (#list == 1 and " recipe" or " recipes") .. " · " .. n .. " to make|r"))
    bar.start:SetLabel("Show box »"); bar.clear:Hide()
  else
    bar.clear:SetLabel("Clear")
    bar.text:SetText((UI.bottom and "|cffffffff" or "Batch: |cffffffff") .. #list .. (#list == 1 and " recipe" or " recipes") .. " · " .. n .. " to make|r")
    bar.start:SetLabel("Start batch »"); bar.clear:Show()
  end
  bar:Show()
  return 40
end

local function RowName(row)
  local name, loaded = ns.Engine.RecipeName(row)
  if not loaded then UI.waitingForItems = true end
  return name or ("item " .. tostring(row.itemID))
end

-- a mat priced as "make": what it's made from, and what buying it would cost ("smelt from Copper Ore · 3s 32c to buy")
function UI.MakeNote(m)
  local d = m.src == "make" and m.makeSpell and ns.RecipeData[m.makeSpell]
  if not d then return nil end
  local from = {}
  for _, r in ipairs(d.reagents or {}) do from[#from + 1] = ItemName(r.itemID) end
  local note = (d.skillLine == 186 and "smelt" or "make") .. (#from > 0 and #from <= 2 and (" from " .. table.concat(from, " + ")) or " it yourself")
  if m.buyUnit then note = note .. "  ·  " .. Money(m.buyUnit * m.qty) .. " to buy" end
  return note
end

local function SetRecipeTooltip(row)
  if row.itemID then UI.SetItemQuiet(row.itemID)
  elseif GameTooltip.SetSpellByID then GameTooltip:SetSpellByID(row.spellID)
  else GameTooltip:AddLine(RowName(row)) end
end

-- the bottom of a recipe's hover, one fact per line: how many you have, what to do now, what a vendor pays (Moe,
-- 2026-12-29: no post price here, you see the real one at the auction house)
local HOW_AH = { ah = "sell on the AH", vendor = "sell to a vendor", de = "disenchant it" }
-- what to do now -> text, r, g, b (nil: nothing to say)
function UI.NextStepText(row, st, a)
  local function Good(t) return t, 0.4, 0.82, 0.48 end
  local function Bad(t) return t, 0.92, 0.38, 0.38 end
  local function Gray(t) return t, 0.75, 0.75, 0.75 end
  if st.total > 0 then
    if st.listed == st.total then return Gray("Wait, all listed") end
    if not a.best then return Gray("Scan the AH for prices") end
    local how = HOW_AH[a.best]
    if a.best == "de" then return Good("Disenchant (≈ " .. Money(a.de.value) .. ")") end
    return Good(how:sub(1, 1):upper() .. how:sub(2))
  end
  if not row.profit or not a.best then return Gray("Scan the AH for prices") end
  if row.profit < 0 then
    if row.known and (row.chance or 0) > 0 then return Bad("Craft it only for skill-ups") end
    return Bad("Don't craft it, it loses money")
  end
  if a.stopMaking then return Bad("Don't craft it now, prices are low") end
  if not row.known then return Gray("Learn it first") end
  return Good("Craft it, " .. HOW_AH[a.best])
end
-- into: the bag tooltip says CRAFT IT on top (Tip.CraftInto), so the next step is that
function UI.AddStockLines(tt, row, into)
  if not row or not row.itemID or row.noItem then return end
  local st, a = ns.Sales.Stock(row.itemID), ns.Sales.Advice(row)
  local r, g, b = 1, 0.82, 0
  tt:AddLine(" ")
  if st.total > 0 then tt:AddDoubleLine("In stock", st.total .. "  |cff9a9da4(" .. ns.Sales.StockDetail(st) .. ")|r", r, g, b, 1, 1, 1)
  else tt:AddDoubleLine("In stock", "0", r, g, b, 0.6, 0.6, 0.6) end
  if not a then return end
  local text, tr, tg, tb = UI.NextStepText(row, st, a)
  if into and not (st.total > 0 and st.listed == st.total) then text, tr, tg, tb = "Make " .. into.name .. " with it", 0.4, 0.82, 0.48 end
  if text then tt:AddDoubleLine("Next step", text, r, g, b, tr, tg, tb) end
  local vendor = ns.Prices.VendorSell(row.itemID)
  if vendor then tt:AddDoubleLine("Vendor price", vendor > 0 and Money(vendor) or "can't be sold to one", r, g, b, 1, 1, 1) end
  if st.total > 0 then
    if a.best == "ah" and a.warn then tt:AddLine(a.warn, 0.96, 0.8, 0.33, true) end
    if a.stopMaking and row.known and not into then tt:AddLine("No way of selling it covers the mats now — don't make more.", 0.92, 0.38, 0.38, true) end
  end
end

-- Enchanting rods: a tool you need one of. Runed rods bind on pickup — they can't be bought, only made
-- (the Silver Rod etc. that goes into them can be). So a needed rod is a normal craft: its recipe panel.
UI.RODS = { [6218] = true, [6339] = true, [11130] = true, [11145] = true, [16207] = true }
-- the Enchanting recipe that makes a rod, as a list row (cost, known, learn)
function UI.RodRow(itemID)
  for spellID, d in pairs(ns.RecipeData or {}) do
    if d.skillLine == 333 and type(d.output) == "table" and d.output.itemID == itemID then
      return ns.Engine.Row(333, spellID, ns.Professions.Skill(333) or 0)
    end
  end
end

-- a rod by name ("Runed Silver Rod") -> its item ID
function UI.RodByName(name)
  for id in pairs(UI.RODS) do if (GetItemInfo and GetItemInfo(id)) == name or ItemName(id) == name then return id end end
end

-- open a recipe in the recipe panel (mats with Buy / from-bank buttons, quantity, Start › the Making box)
function UI.OpenRecipe(row, qty)
  if not row then return end
  if Busy("open", function() UI.OpenRecipe(row, qty) end) then return end
  if row.known then UI.JumpToRecipe(row) end
  state.line = row.line or state.line
  state.row, state.qty = row, math.max(1, math.ceil(qty or 1))
  UI.ShowCraft()
end

-- which of your characters know a recipe, and which could learn it (from each character's last look at that
-- profession window). Lines: { text, r, g, b }. Characters without the profession aren't listed.
function UI.WhoKnows(line, spellID)
  local out, need = {}, ns.Engine.RecipeMinSkill(line, spellID) or 0
  local prof = ns.Professions.Name(line) or "the profession"
  local realm = GetRealmName()
  for guid, ch in pairs(ns.db.characters or {}) do
    local set = ch.known and ch.known[line]
    if set and next(set) and (not ch.realm or ch.realm == "" or ch.realm == realm) then
      local name = (ch.name or "?") .. (guid == ns.playerGUID and " (you)" or "")
      local sk = ch.scannedAt and ch.scannedAt[line]
      if set[spellID] ~= nil then out[#out + 1] = { name .. " knows it", 0.4, 0.82, 0.48 }
      elseif sk and sk >= need then out[#out + 1] = { name .. " can learn it (" .. prof .. " " .. sk .. ")", 0.55, 0.75, 1 }
      else out[#out + 1] = { name .. " — " .. prof .. " " .. (sk or "?") .. ", needs " .. need, 0.6, 0.6, 0.6 } end
    end
  end
  table.sort(out, function(a, b) return a[1] < b[1] end)
  if #out == 0 then out[1] = { "None of your characters have " .. prof .. " yet", 0.6, 0.6, 0.6 } end
  return out
end
function UI.AddWhoKnows(tt, line, spellID)
  if not (line and spellID) then return end
  tt:AddLine(" ")
  tt:AddLine("Your characters", 0.89, 0.71, 0.29)
  for _, l in ipairs(UI.WhoKnows(line, spellID)) do tt:AddLine("  " .. l[1], l[2], l[3], l[4], true) end
end

function UI.RowTooltip(owner, row)
  if not row then return end
  UI.Tip(owner, "ANCHOR_RIGHT")
  SetRecipeTooltip(row)
  GameTooltip:AddLine(" ")
  GameTooltip:AddLine("Moe Money Crafts", 0.89, 0.71, 0.29)
  if not row.noItem and row.profit then ns.Tooltip.Headline(GameTooltip, row.profit, true) end
  if row.known then ns.Tooltip.CraftOrSell(GameTooltip, row) end
  local s = row.sale

  -- at a glance: the numbers that decide "make it or not", bright; the details below are dimmer
  local GOLD = { 1, 0.82, 0 }
  if not row.noItem then
    ns.Tooltip.EarnedLine(GameTooltip, row) -- the same big line as the item tooltip
    local fate = ns.Sales.Fate(row.itemID, s)
    for _, l in ipairs(ns.Sales.FateLines(fate, s)) do GameTooltip:AddDoubleLine(l[1], l[2], GOLD[1], GOLD[2], GOLD[3], 1, 1, 1) end
    if s then
      if s.mean then GameTooltip:AddDoubleLine("Average sale", Money(s.mean), GOLD[1], GOLD[2], GOLD[3], 1, 1, 1) end
    elseif not fate.pct then
      GameTooltip:AddDoubleLine("Sold", (row.profit or 0) > 0 and "none yet — make 5 to test the market" or "none yet", GOLD[1], GOLD[2], GOLD[3], 0.6, 0.6, 0.6)
    end
  end
  GameTooltip:AddDoubleLine("Mats per craft", row.cost and Money(row.cost) or "not all priced", GOLD[1], GOLD[2], GOLD[3], 1, 1, 1)
  local SRC = { AH = "AH", vendor = "vendor", make = "make", owned = "owned" }
  for _, m in ipairs(row.mats or {}) do
    GameTooltip:AddDoubleLine("   " .. m.qty .. "× " .. ItemName(m.itemID),
      (m.unit and Money(m.unit * m.qty) or "?") .. (SRC[m.src] and ("  |cff9a9da4" .. SRC[m.src] .. "|r") or ""), 0.9, 0.9, 0.9, 1, 1, 1)
    local how = UI.MakeNote(m)
    if how then GameTooltip:AddLine("       " .. how, 0.6, 0.6, 0.6) end
  end

  -- details
  GameTooltip:AddLine(" ")
  local DIM = 0.72
  if row.noItem then GameTooltip:AddLine("Enchant — nothing to sell, it's a skill-up cost", 0.6, 0.6, 0.6) end
  if row.depositLoss and row.depositLoss * (row.yield or 1) >= 0.5 then
    local _, real = ns.Sales.Deposit(row.itemID)
    GameTooltip:AddDoubleLine("Lost deposits", "-" .. Money(row.depositLoss * (row.yield or 1)) .. string.format("  (%d expired, %d sold)", row.sale.failed, row.sale.sold)
      .. (real and "" or "  est."), DIM, DIM, DIM, 0.92, 0.38, 0.38)
  end
  UI.StationLines(GameTooltip, row)
  local h = row.hourly -- (Gold per hour list)
  if h then
    local parts = h.secs - h.own
    GameTooltip:AddDoubleLine("Gold per hour", UI.HourText(row) .. " (" .. (h.rack and ("one rack an hour: " .. h.rack .. " crafts")
      or (UI.CraftTime(row.spellID) .. " each" .. (parts >= 0.5 and (" + " .. math.floor(parts + 0.5) .. "s for its parts") or ""))) .. ")",
      DIM, DIM, DIM, 0.4, 0.82, 0.4)
  end
  if row.noItem then
    -- no market lines for enchants
  elseif row.price then
    GameTooltip:AddDoubleLine("Market", ns.Prices.MarketText(row.price), DIM, DIM, DIM, 0.8, 0.8, 0.8)
    if #row.price.flags > 0 then GameTooltip:AddLine("Price flags: " .. table.concat(row.price.flags, ", "), 0.96, 0.8, 0.33) end
  else
    GameTooltip:AddLine("Not seen on the auction house in your scans", 0.6, 0.6, 0.6)
  end
  if not row.noItem and row.itemID then
    -- the last sale on one line: price · when · how many this week
    local rec, last = ns.Sales.Recent(row.itemID), {}
    if s and s.last then last[1] = Money(s.last) end
    if rec and rec.lastSold then
      last[#last + 1] = ns.FormatAgo(time() - rec.lastSold)
      if rec.soldWeek > 0 then last[#last + 1] = rec.soldWeek .. " this week" end
    end
    if #last > 0 then GameTooltip:AddDoubleLine("Last sold", table.concat(last, " · "), DIM, DIM, DIM, 0.85, 0.85, 0.85) end
    local u = ns.Sales.Undercut(row.itemID)
    if u then GameTooltip:AddDoubleLine("Undercut", "yours " .. Money(u.unit) .. " · lowest " .. Money(u.lowest), DIM, DIM, DIM, 0.92, 0.38, 0.38) end
    -- the prices you tried: on Slow sellers only, the latest five
    local posts = state.tab == "slow" and ns.Sales.Posts(row.itemID)
    if posts then
      GameTooltip:AddLine(" ")
      GameTooltip:AddLine("What you posted" .. (#posts > 5 and " (latest 5 prices)" or ""), 0.89, 0.71, 0.29)
      for i = math.max(1, #posts - 4), #posts do
        local g = posts[i]
        GameTooltip:AddDoubleLine(Money(g.price) .. " each", g.qty .. " posted · " .. date("%b %d", g.time), DIM, DIM, DIM, 0.75, 0.75, 0.75)
      end
    end
  end
  UI.AddStockLines(GameTooltip, row)
  if row.learn then
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("How to get it", 0.89, 0.71, 0.29)
    for _, l in ipairs(UI.HowToGet(row.learn)) do
      local c = l[3] or C.text
      if l[2] and l[2] ~= "" then GameTooltip:AddDoubleLine(l[1], l[2], c[1], c[2], c[3], 0.75, 0.75, 0.75)
      else GameTooltip:AddLine(l[1], c[1], c[2], c[3], true) end
    end
    if row.learn.itemID then GameTooltip:AddLine("Shift-click to paste the pattern name.", 0.6, 0.6, 0.6) end
  end
  if not row.known then UI.AddWhoKnows(GameTooltip, row.line, row.spellID) end
  if row.fallback then GameTooltip:AddLine("Cheapest skill-up (no profitable one left)", 0.92, 0.38, 0.38) end
  GameTooltip:Show()
end

local function E_RecipeName(row) return ns.Engine.RecipeName(row) or "?" end

-- short money for tight spots: 38s, 1.2g, 45c
local function Compact(c)
  c = math.floor((c or 0) + 0.5)
  if c >= 10000 then return string.format(c >= 100000 and "%.0fg" or "%.1fg", c / 10000) end
  if c >= 100 then return math.floor(c / 100 + 0.5) .. "s" end
  return c .. "c"
end

function UI.DealState(d)
  local AH = ns.AH
  local p = AH.purchase
  if p and p.itemID == d.itemID then
    if p.stage == "confirm" then
      if p.total and p.expected and p.total > p.expected + 1 then return { label = "|cffeb6161Too high|r", enabled = true, n = p.qty, cost = p.total } end
      return { label = "OK " .. Compact(p.total), enabled = true, n = p.qty, cost = p.total }
    end
    return { label = "…", enabled = false }
  end
  -- a deal row stays as Find deals left it until you click its Buy: only then is that one item looked up
  if (d.kind == "de" or d.pattern) and not d.checked then return { label = "Buy", enabled = p == nil, fresh = true } end
  local ladder = AH.ladders[d.itemID]
  if not ladder or (time() - (ladder.time or 0)) > 60 then return { label = "Check", enabled = p == nil } end
  local n, cost = 0, 0
  local money = GetMoney and GetMoney() or math.huge
  local short = false
  for _, t in ipairs(ladder.tiers or {}) do
    if t.price <= d.buy then
      if ladder.kind == "item" then
        if t.price > money then short = true else n, cost = 1, t.price end
        break -- one item per click
      end
      -- only as many as your gold covers
      local can = math.min(t.qty, math.floor((money - cost) / t.price))
      if can < t.qty then short = true end
      if can > 0 then n, cost = n + can, cost + t.price * can end
    end
  end
  if n == 0 and short then return { label = "|cffeb6161Need gold|r", enabled = false, n = 0, cost = 0 } end
  if n == 0 then return { label = "|cff9a9da4Gone|r", enabled = false, n = 0, cost = 0 } end
  return { label = "Buy " .. n, enabled = p == nil, n = n, cost = cost }
end

function UI.DealBuyClicked(d)
  local AH = ns.AH
  if not (d and AH.IsOpen()) then return end
  local p = AH.purchase
  if p and p.itemID == d.itemID then
    if p.stage == "confirm" then
      -- the quote came back higher than the deal price: don't buy
      if p.total and p.expected and p.total > p.expected + 1 then
        ns.Print("Price went up since the search (" .. Money(p.total) .. ") — not buying. Click Check to look again.")
        AH.Cancel()
        AH.ladders[d.itemID] = nil
        ns.Engine.Invalidate() -- that listing's price no longer counts anywhere
      else
        AH.Confirm()
      end
    end
    return
  end
  if p then return end
  local st = UI.DealState(d)
  if st.fresh then d.checked = true; AH.Search({ d.itemID }, true); UI.RefreshDeals() return end
  if st.label == "Check" then AH.Search({ d.itemID }, true) return end
  if (st.n or 0) > 0 then AH.StartBuy(d.itemID, st.n, st.cost) end
end


-- Every recipe list: a taller card with a line of its own for each kind of thing, so nothing runs into
-- anything or gets cut off (Moe, 2026-12-28): name + profit / time, skill-up chance + sold on AH / earned, mats.
-- right: where line 3 ends (the Batch or Learn button)
local TALL, TALL_STEP = 62, 66
local function TallCard(r, right)
  r.custom, r.tall = true, true -- (ResetRow puts it back)
  local x = 59
  r:SetHeight(TALL)
  r:ClearAllPoints(); r:SetPoint("TOPLEFT", 0, -(r.index - 1) * TALL_STEP); r:SetPoint("TOPRIGHT", 0, -(r.index - 1) * TALL_STEP)
  r.icon:SetSize(42, 42)
  r.name:ClearAllPoints(); r.name:SetPoint("TOPLEFT", x, -7); r.name:SetPoint("RIGHT", r.tag, "LEFT", -6, 0)
  r.sub:ClearAllPoints(); r.sub:SetPoint("TOPLEFT", x, -26); r.sub:SetPoint("TOPRIGHT", r.bracket, "TOPLEFT", -8, 0)
  r.line3:SetFont(FONT, 12, ""); r.line3:SetWordWrap(false)
  r.line3:ClearAllPoints(); r.line3:SetPoint("TOPLEFT", x, -43); r.line3:SetPoint("TOPRIGHT", right or -82, -43)
  r.line3:Show()
end
-- "20% skill" in the recipe's own color; nil for a gray one
local function SkillText(row)
  local chance = math.floor((row.chance or 0) * 100 + 0.5)
  if chance <= 0 then return nil end
  local d = DIFF[row.color] or C.text
  return string.format("|cff%02x%02x%02x%d%% skill|r", d[1] * 255, d[2] * 255, d[3] * 255, chance)
end

-- a recipe the open trainer teaches: what it earns / costs per skill point, and a Learn button
local function FillTrainerRow(r, row)
  r.data = row
  r.icon:SetTexture(ns.Engine.RecipeIcon(row))
  r.name:SetText(RowName(row) .. (row.yield > 1 and (" x" .. row.yield) or ""))
  -- (everything ends before the Learn button)
  TallCard(r, -110)
  r.name:SetPoint("RIGHT", r, "TOPRIGHT", -110, -15); r.sub:SetPoint("TOPRIGHT", -110, -26)
  local bits, more = {}, {}
  local sort = ns.db.trainerSort or "profit"
  if row.notWorth then
    r.name:SetTextColor(unpack(C.dim))
    bits[#bits + 1] = (row.profit and ("loses " .. ns.FormatMoney(-row.profit, true)) or "mats not priced")
  else
    r.name:SetTextColor(unpack(DIFF[row.color] or C.text))
    if sort == "skill" and row.costPerPoint then more[1] = "≈ " .. ns.FormatMoney(row.costPerPoint, true) .. " per point" end
    if row.profit and row.profit > 0 then
      bits[#bits + 1] = "|cff66d17a" .. SignedMoney(row.profit) .. "|r each " .. ns.SrcTag(row.valueSrc)
      more[#more + 1] = row.payback == 1 and "pays back in 1 craft" or ("pays back in " .. row.payback .. " crafts")
    elseif row.profit then
      bits[#bits + 1] = "|cffeb6161loses " .. ns.FormatMoney(-row.profit, true) .. "|r"
    end
    bits[#bits + 1] = SkillText(row)
  end
  r.sub:SetText(table.concat(bits, " · "))
  r.line3:SetText(table.concat(more, " · "))
  r.profit:Hide(); r.bracket:Hide()
  local b = r.learnBtn
  local afford = not GetMoney or GetMoney() >= row.trainCost
  b:SetLabel((afford and "" or "|cffeb6161") .. "Learn " .. ns.FormatMoney(row.trainCost, true) .. (afford and "" or "|r"))
  if afford then b:Enable() else b:Disable() end
  b:Show()
  r:Show()
end

-- Recipes to get: a section header (Get next / a skill bracket / Profit only) — a short row
local function FillHeaderRow(r, h)
  local s = h.section
  r.data = h
  r.custom = true
  r.learnBtn:Hide(); r.dealBtn:Hide(); r.modeBtn:Hide(); r.starBtn:Hide(); r.lvlBtn:Hide()
  r.icon:Hide(); r.sub:SetText(""); r.tag:SetText(""); r.bracket:SetText(""); r.line3:Hide()
  r.name:ClearAllPoints(); r.name:SetPoint("LEFT", 8, 0); r.name:SetPoint("RIGHT", r, "RIGHT", -120, 0)
  r.profit:ClearAllPoints(); r.profit:SetPoint("RIGHT", -10, 0)
  r.name:SetTextColor(unpack(C.accent))
  r.profit:SetTextColor(unpack(C.dim))
  if s.key == "next" then
    r.name:SetText("Get next")
    r.profit:SetText("|cff9a9da4skill-ups + profit|r")
  elseif s.key == "band" then
    r.name:SetText("Skill " .. s.label .. (s.yours and "  |cff9a9da4· your bracket|r" or ""))
    r.profit:SetText(s.typical and ("|cff9a9da4typical|r " .. (s.typical >= 0 and "|cff66d17a" or "|cffeb6161") .. SignedMoney(s.typical) .. "|r") or "")
  elseif s.key == "rank" then
    local rk = s.rank
    r.name:SetText("Train " .. rk.name .. "  |cff9a9da4· max skill " .. rk.cap
      .. (rk.cost and (" · " .. ns.FormatMoney(rk.cost, true)) or "") .. "|r"
      .. (rk.needLevel and ("  |cffeb6161needs level " .. rk.level .. "|r") or ""))
    local w = rk.who and rk.who[1]
    r.profit:SetText(w and ("|cffe2b54a" .. (w.zone or w.name) .. "|r") or "")
  elseif s.key == "bband" then
    r.name:SetText((h.collapsed and "+  " or "–  ") .. s.label .. "  |cff9a9da4(" .. s.n .. ")|r" .. (s.yours and "  |cff66d17a· your skill|r" or ""))
    r.profit:SetText("")
  elseif s.key == "bgroup" then
    r.name:ClearAllPoints(); r.name:SetPoint("LEFT", 22, 0); r.name:SetPoint("RIGHT", r, "RIGHT", -120, 0)
    r.name:SetTextColor(unpack(C.text))
    r.name:SetText((h.collapsed and "+  " or "–  ") .. s.label .. "  |cff9a9da4(" .. s.n .. ")|r")
    r.profit:SetText(s.best and ("|cff9a9da4best|r " .. (s.best >= 0 and "|cff66d17a" or "|cffeb6161") .. SignedMoney(s.best) .. "|r") or "")
  elseif s.key == "spec" then
    local sp = s.spec
    r.name:SetText(sp.short .. " only  |cff9a9da4" .. UI.SpecNeeds(sp) .. "  (" .. #s.rows .. ")|r")
    r.profit:SetText("|cff8cbfff" .. (h.collapsed and "show »" or "hide «") .. "|r")
  else
    r.name:SetText("Profit only — no skill-ups for you  |cff9a9da4(" .. #s.rows .. ")|r")
    r.profit:SetText("|cff8cbfff" .. (h.collapsed and "show »" or "hide «") .. "|r")
  end
  r:Show()
end

-- "level 40 · Leatherworking 225 · quest" — what a specialisation takes
function UI.SpecNeeds(sp)
  if sp.requires then
    local need = ns.Engine.Spec(sp.requires)
    return "needs " .. (need and need.name or "the base spec") .. " first, then a quest"
  end
  local prof = ns.Professions.Name and ns.Professions.Name(sp.line) or nil
  return "needs level " .. sp.level .. " · " .. (prof or "skill") .. " " .. sp.skill .. " · a quest"
end
function UI.SpecStarters(sp)
  local me = (UnitFactionGroup("player") or ""):sub(1, 1)
  local list = sp.start and (sp.start[me] or sp.start.A or sp.start.H) or {}
  local out = {}
  for _, st in ipairs(list) do out[#out + 1] = st[1] .. " (" .. st[2] .. ")" end
  return out
end

function UI.HeaderTooltip(owner, h)
  local s = h.section
  UI.Tip(owner, "ANCHOR_RIGHT")
  if s.key == "next" then
    GameTooltip:AddLine("Get next")
    GameTooltip:AddLine("The most profitable recipe you can learn right now that still gives you skill-ups.", 1, 1, 1, true)
  elseif s.key == "bband" or s.key == "bgroup" then
    GameTooltip:AddLine(s.key == "bband" and "Recipes that start in this skill range" or (s.label .. " — what the item is for"), 1, 1, 1, true)
    GameTooltip:AddLine("Click to " .. (h.collapsed and "show" or "hide") .. " them.", 0.6, 0.6, 0.6, true)
  elseif s.key == "band" then
    GameTooltip:AddLine("Skill " .. s.label)
    GameTooltip:AddLine("Recipes that start in this skill range — the same ranges as Which profession pays now. Most profit first; the name's color is your skill-up chance (orange surest, yellow, green rarely).", 1, 1, 1, true)
    if s.typical then GameTooltip:AddLine("Typical = the number in that table's box for this range.", 0.6, 0.6, 0.6, true) end
  elseif s.key == "rank" then
    local rk = s.rank
    GameTooltip:AddLine("Next: train " .. rk.name)
    GameTooltip:AddLine("You're at your max skill (or close). Training this lets you keep going to " .. rk.cap .. " — no specialisation needed. Keep leveling with the recipes below.", 1, 1, 1, true)
    if rk.level then GameTooltip:AddLine("Needs level " .. rk.level .. (rk.needLevel and " — you're not there yet." or "."), rk.needLevel and 0.92 or 0.6, rk.needLevel and 0.38 or 0.6, rk.needLevel and 0.38 or 0.6, true) end
    if rk.cost then GameTooltip:AddLine("Costs " .. ns.FormatMoney(rk.cost, true), 0.6, 0.6, 0.6, true) end
    if rk.book then GameTooltip:AddLine("Comes from a book you buy, not a trainer.", 0.6, 0.6, 0.6, true) end
    if rk.quest then GameTooltip:AddLine("Comes from a quest" .. (rk.questName and (": " .. rk.questName) or "") .. ".", 0.6, 0.6, 0.6, true) end
    for i, w in ipairs(rk.who or {}) do
      if i > 4 then break end
      GameTooltip:AddLine(w.name .. (w.zone and (" — " .. w.zone) or ""), 0.89, 0.71, 0.29)
    end
  elseif s.key == "spec" then
    local sp = s.spec
    GameTooltip:AddLine(sp.name .. " recipes")
    GameTooltip:AddLine("Only " .. ns.A(sp.name) .. " can learn these. They're kept off the main path above until you have it.", 1, 1, 1, true)
    GameTooltip:AddLine("How to get it: " .. UI.SpecNeeds(sp) .. ".", 1, 1, 1, true)
    local starters = UI.SpecStarters(sp)
    if #starters > 0 then GameTooltip:AddLine("Quest from: " .. table.concat(starters, ", "), 0.89, 0.71, 0.29, true) end
    local others = {}
    for _, o in ipairs(ns.SpecData[sp.line] or {}) do if o.group == sp.group and o.spell ~= sp.spell then others[#others + 1] = o.short end end
    if #others > 0 then GameTooltip:AddLine("You can have only one: picking this rules out " .. table.concat(others, " and ") .. ".", 0.6, 0.6, 0.6, true) end
    GameTooltip:AddLine("Click to " .. (h.collapsed and "show" or "hide") .. " them.", 0.6, 0.6, 0.6, true)
  else
    GameTooltip:AddLine("Profit only")
    GameTooltip:AddLine("Grey for you: they still make money but won't give skill-ups. Click to " .. (h.collapsed and "show" or "hide") .. " them.", 1, 1, 1, true)
  end
  GameTooltip:Show()
end

-- Recipes to get, as shown: sections with a header each; Profit only stays folded until you open it
local function TogetDisplay(lists)
  local out = {}
  for _, sec in ipairs(lists.togetSections or {}) do
    if #sec.rows > 0 or sec.key == "rank" then
      local collapsed = (sec.key == "grey" and not ns.db.togetGreyOpen)
        or (sec.key == "spec" and not (ns.db.togetSpecOpen and ns.db.togetSpecOpen[sec.spec.spell]))
      out[#out + 1] = { header = true, section = sec, collapsed = collapsed }
      if not collapsed then for _, r in ipairs(sec.rows) do out[#out + 1] = r end end
    end
  end
  return out
end

-- Browse, by category: skill bands (folding), and inside each what the item is for (folding), lowest skill first
local function BrowseDisplay(list)
  local fold = ns.db.browseFold or {}
  local skill = ns.Professions.Skill(state.line) or 0
  local bands = {}
  for _, r in ipairs(list) do
    local bi, b = ns.Engine.BrowseBand(r.minSkill or 0)
    local band = bands[bi]
    if not band then band = { b = b, i = bi, groups = {}, order = {}, n = 0 }; bands[bi] = band end
    local g = ns.Engine.BrowseGroup(r.itemID)
    if not band.groups[g] then band.groups[g] = {}; band.order[#band.order + 1] = g end
    table.insert(band.groups[g], r)
    band.n = band.n + 1
  end
  local out = {}
  for bi = 1, #ns.Engine.BROWSE_BANDS do
    local band = bands[bi]
    if band then
      local bkey = "b" .. bi
      local yours = skill >= band.b[1] and skill <= band.b[2]
      local bclosed = fold[bkey] == true
      out[#out + 1] = { header = true, collapsed = bclosed, section = { key = "bband", fold = bkey, n = band.n, yours = yours,
        label = band.b[3] .. "  |cff9a9da4skill " .. band.b[1] .. (band.b[2] < 9999 and ("–" .. band.b[2]) or "+") .. "|r" } }
      if not bclosed then
        table.sort(band.order)
        for _, g in ipairs(band.order) do
          local gkey = bkey .. ":" .. g
          local gclosed = fold[gkey] == true
          local rows = band.groups[g]
          local best
          for _, r in ipairs(rows) do if r.profit and (not best or r.profit > best) then best = r.profit end end
          out[#out + 1] = { header = true, collapsed = gclosed, section = { key = "bgroup", fold = gkey, n = #rows, label = g, best = best } }
          if not gclosed then for _, r in ipairs(rows) do out[#out + 1] = r end end
        end
      end
    end
  end
  return out
end

local function BatchColumn(r, on)
  r.batchBtn:SetShown(on)
  r.profit:ClearAllPoints(); r.profit:SetPoint("TOPRIGHT", on and -82 or -10, -7)
  r.bracket:ClearAllPoints()
  if r.tall then r.bracket:SetPoint("TOPRIGHT", on and -82 or -10, -26) else r.bracket:SetPoint("BOTTOMRIGHT", on and -82 or -10, 7) end
end
UI.BatchColumn = BatchColumn

-- how many characters show, without the color codes
local function Plain(s) return #(s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end

local function FillRow(r, row, tab)
  BatchColumn(r, false)
  r.learnBtn:Hide(); r.dealBtn:Hide(); r.modeBtn:Hide(); r.starBtn:Hide(); r.lvlBtn:Hide(); r.profit:Show(); r.bracket:Show(); r.tag:SetText("")
  r.name:SetPoint("RIGHT", r.tag, "LEFT", -6, 0); r.sub:SetPoint("RIGHT", r, "RIGHT", -104, 0)
  if row.header then return FillHeaderRow(r, row) end
  if tab == "toget" and row.trainCost then return FillTrainerRow(r, row) end
  r.data = row
  r.icon:SetTexture(ns.Engine.RecipeIcon(row))
  r.name:SetText(RowName(row) .. (row.yield > 1 and (" x" .. row.yield) or ""))
  r.name:SetTextColor(unpack(DIFF[row.color] or C.text))
  if tab == "toget" or tab == "browse" then
    if tab == "browse" and not row.learnNow then r.name:SetTextColor(unpack(C.dim)) end
    local sk = row.minSkill or (row.learn and row.learn.skill)
    TallCard(r, -10)
    -- line 2: the skill it needs, your skill-up chance, and what else it takes; line 3: where to get it
    local bits = {}
    if row.spec then bits[1] = "|cffe2b54a" .. row.spec.short .. " only|r" end
    if sk then bits[#bits + 1] = "|cffffffffSkill " .. sk .. "|r" end
    bits[#bits + 1] = SkillText(row)
    if row.station then bits[#bits + 1] = "|cfff5cc55needs " .. row.station.name .. "|r" end
    r.sub:SetText(table.concat(bits, " · "))
    r.line3:SetText(UI.SourceText(row.learn))
  elseif tab == "slow" then
    TallCard(r)
    -- what you posted it at (latest 2 prices), then the verdict: what to do with the ones you have
    local posts = row.itemID and ns.Sales.Posts(row.itemID)
    local bits = {}
    if posts then
      for i = math.max(1, #posts - 1), #posts do bits[#bits + 1] = ns.FormatMoney(posts[i].price, true) .. " ×" .. posts[i].qty end
    end
    local sub = #bits > 0 and ("posted " .. table.concat(bits, ", ")) or "posted (prices not recorded)"
    local a = ns.Sales.Advice(row)
    r.line3:SetText("")
    if a then
      local verdict = ({ ah = a.text:gsub(" %(.*%)$", ""), vendor = "Vendor it", de = "Disenchant" })[a.best] or a.text
      r.line3:SetText("|cff66d17a» " .. verdict .. "|r")
    end
    r.sub:SetText(sub)
    local s = row.sale
    -- "success", not "sold": the other tabs' "95% sold on AH" is where the ones you made went (Moe, 2026-12-29)
    local pct, all = ns.Sales.SuccessRate(s)
    pct = pct or 0
    r.profit:SetText(pct .. "% success")
    r.profit:SetTextColor(unpack(pct < 25 and C.bad or (pct < 50 and C.warn or C.good)))
    local count = ns.ShortNum(s.sold) .. " of " .. ns.ShortNum(all) .. " posts"
    -- beside long prices there's no room for "sold" (about 42 characters in all)
    if Plain((sub:gsub("×", "x"))) + #count + 5 <= 42 then count = count .. " sold" end
    r.bracket:SetText(count)
    if row.known and ns.Tracker.CanBatch(row) then
      BatchColumn(r, true)
      local inIt = ns.Tracker.InBatch(row.spellID)
      r.batchBtn:SetLabel(inIt and "|cff66d17aIn batch|r" or "+ Batch")
      r.batchBtn:SetTint(inIt and C.good or nil)
    end
    r:Show()
    return
  else
    TallCard(r)
    local bits, more = {}, {}
    -- line 2: how long one takes (a slow craft can pay less per minute than a quick cheap one), how many you already have
    -- (bags, bank, mail, listed, other characters) and the skill-up chance in the recipe's own color, nothing for a gray one
    local t = UI.CraftTime(row.spellID)
    local st = row.itemID and not row.noItem and ns.Sales.Stock(row.itemID)
    local stock = st and st.total > 0 and ("stock " .. ns.ShortNum(st.total)) or nil
    local skill = SkillText(row)
    -- all three beside a long "100% sold on AH" only fit with the time in whole minutes
    if t and stock and skill and Plain(t .. stock .. skill .. (SaleBracket(row) or "")) > 36 then
      t = t:gsub("^(%d+m) %d+s$", "%1")
    end
    if t then bits[1] = "|cff8cbfff" .. t .. "|r" end
    if stock then bits[#bits + 1] = "|cffffffff" .. stock .. "|r" end
    bits[#bits + 1] = skill
    -- line 3: what it earned you (Top movers; the tooltip's EARNED SO FAR), its mats, and why it's here if it loses
    local earned = tab == "maxprofit" and (ns.db.profitSort or "movers") == "movers" and ns.Tooltip.Earned(row) or nil
    if earned then more[1] = (earned >= 0 and "|cff66d17a" or "|cffeb6161") .. "earned " .. ns.FormatMoney(earned, true) .. "|r" end
    -- Gold per hour: the number it's ranked by
    if tab == "maxprofit" and row.hourly then more[1] = "|cff66d17a" .. UI.HourText(row) .. " an hour|r" end
    -- shows a loss, but pays when the mats are ones you already have (nobody would think to hover over it)
    local worth
    if row.known and (row.profit or 0) <= 0 then
      local _, gain = ns.Engine.CraftOrSell(row)
      worth = gain and gain > 0
    end
    if not (earned and worth) then more[#more + 1] = "mats " .. ns.FormatMoney(row.cost, true) end
    if worth then more[#more + 1] = "|cff66d17aworth it with your mats|r"
    elseif row.fallback then more[#more + 1] = "cheapest skill-up" end
    r.sub:SetText(table.concat(bits, " · "))
    r.line3:SetText(table.concat(more, " · "))
  end
  r.profit:SetText(SignedMoney(row.profit))
  r.profit:SetTextColor(unpack((row.profit or 0) > 0 and C.good or C.bad))
  r.tag:SetText(tab ~= "slow" and row.profit and ns.SrcTag(row.valueSrc) or "")
  r.bracket:SetText(row.noItem and "|cff8a8d94enchant|r" or (SaleBracket(row)))
  if row.known and tab ~= "toget" and ns.Tracker.CanBatch(row) then
    BatchColumn(r, true)
    r.line3:SetPoint("TOPRIGHT", -82, -43)
    local inIt = ns.Tracker.InBatch(row.spellID)
    r.batchBtn:SetLabel(inIt and "|cff66d17aIn batch|r" or "+ Batch")
    r.batchBtn:SetTint(inIt and C.good or nil)
  end
  r:Show()
end

-- thin scroll indicator on the right edge when the list is longer than the window
function UI.UpdateThumb()
  local sc, content = main.scroll, main.content
  local view, total = sc:GetHeight() or 0, content:GetHeight() or 0
  if view <= 0 or total <= view + 1 then main.thumb:Hide() return end
  local h = math.max(20, view * view / total)
  local pos = (sc:GetVerticalScroll() or 0) / (total - view)
  main.thumb:ClearAllPoints()
  main.thumb:SetPoint("TOPRIGHT", sc, "TOPRIGHT", 6, -pos * (view - h))
  main.thumb:SetHeight(h)
  main.thumb:Show()
end

local lastLists
function UI.Refresh()
  if not main or not main:IsShown() then return end
  if InCombatLockdown() then return end -- brought up to date when combat ends
  UI.waitingForItems = false
  local profs = ns.Professions.List()
  -- pick a profession
  local valid = false
  for _, p in ipairs(profs) do if p.line == state.line then valid = true end end
  if not valid then state.line = profs[1] and profs[1].line end
  for i, b in ipairs(main.profButtons) do
    local p = profs[i]
    if p then
      b.line, b.prof = p.line, p
      b.icon:SetTexture(p.icon)
      b:SetBackdropBorderColor(unpack(p.line == state.line and C.accent or C.border))
      b:Show()
    else
      b:Hide()
    end
  end
  -- Enchanting gets a Shop tab instead of Slow sellers (enchants aren't sold on the AH)
  local ench = state.line == ns.Enchant.LINE
  if ench and state.tab == "slow" then state.tab = "shop" end
  if not ench and state.tab == "shop" then state.tab = "skillups" end
  if ench and state.tab == "skillups" then state.tab = "levelup" end -- (Profit stays: wands, oils, rods sell)
  if not ench and state.tab == "levelup" then state.tab = "skillups" end
  local order = ench and { "shop", "levelup", "maxprofit", "toget", "browse" } or { "skillups", "maxprofit", "toget", "browse", "slow" }
  local byKey = {}
  for _, t in ipairs(main.tabs) do byKey[t.key] = t; t:Hide() end
  UI.SetShape() -- (the tab decides it too)
  local box = UI.bottom
  local tx = box and BOX.X or 14
  for _, k in ipairs(order) do
    local t = byKey[k]
    t:ClearAllPoints(); t:SetPoint("TOPLEFT", tx, box and -4 or -100); t:Show()
    tx = tx + t.w + 4
  end
  for _, t in ipairs(main.tabs) do
    local on = t.key == state.tab
    t.label:SetTextColor(unpack(on and C.text or C.dim))
    t.line:SetShown(on)
  end
  main.shop:SetShown(state.tab == "shop")
  main.lvl:SetShown(state.tab == "levelup")

  -- gold tally on the header button
  local week, reading = ns.Sales.Tally(7)
  if reading then
    main.goldButton:SetLabel("Week  |cff9a9da4…|r") -- (your sales are still being read: it fills in by itself)
  elseif week then
    main.goldButton:SetLabel("Week  " .. (week.net >= 0 and "|cff66d17a+" or "|cffeb6161-") .. ns.FormatMoney(math.abs(week.net), true) .. "|r")
  else
    main.goldButton:SetLabel("Gold")
  end
  main.incoming:Update()
  main.stockButton:SetLabel((ns.StockWindow.ButtonLabel(not box)))

  -- scan status
  local scanAt = ns.Prices.LastScanTime()
  if not ns.Prices.HasAuctionator() then
    main.scan:SetText(box and "|cffeb6161No Auctionator, no prices|r" or "|cffeb6161Auctionator not loaded — no prices|r")
  elseif not scanAt then
    main.scan:SetText(box and "|cfff5cc55No Auctionator scan yet|r" or "|cfff5cc55No scan yet — run a full scan in Auctionator|r")
  else
    local age = time() - scanAt
    local col = age > ns.STALE_SCAN_SECONDS and "|cfff5cc55" or "|cff9a9da4"
    main.scan:SetText(col .. "Prices from scan: " .. ns.FormatAgo(age) .. "|r")
  end

  for _, r in ipairs(main.rows) do r:Hide(); r.data = nil; BatchColumn(r, false); if UI.ResetRow then UI.ResetRow(r) end end
  if main.batchBar then main.batchBar:Hide() end
  main.empty:SetText("")
  main.empty:ClearAllPoints(); main.empty:SetPoint("TOP", 0, -200)
  main.hint:SetText("")
  -- which professions still need their window opened once?
  local unscanned = {}
  for _, p in ipairs(profs) do if not ns.Professions.Scanned(p.line) then unscanned[#unscanned + 1] = p.name end end
  if #unscanned == 0 and ns.char.needsRescan then
    main.banner.text:SetText("You learned a new recipe — open that profession window once so I can update.")
    main.banner:Show()
  elseif #unscanned > 0 then
    local names = table.concat(unscanned, ", ")
    main.banner.text:SetText("Open your |cffffffff" .. names .. "|r profession window" .. (#unscanned > 1 and "s" or "") .. " once so I can record the recipes you know.")
    main.banner:Show()
  else
    main.banner:Hide()
  end
  if not state.line then
    UI.RefreshMilestone(nil)
    main.empty:SetText("No crafting profession on this character.")
    main.footer:SetText("")
    return
  end
  local prof = ns.Professions.Get(state.line)
  UI.RefreshMilestone(prof)
  UI.RefreshCooldownButton()
  if state.tab == "shop" then UI.RefreshShop() return end
  if state.tab == "levelup" then UI.RefreshLevelUp() return end

  local lists = ns.Engine.Lists(state.line)
  lastLists = lists
  local list = lists[state.tab] or {}
  local browseBy = (ns.db.browseSort == "profit") and "profit" or "group"
  local browseTotal, browseHidden = 0, 0
  if state.tab == "browse" then
    -- everything you don't know, any source; by category (folding) or one list by profit
    list = ns.Engine.Browse(state.line, "all", "any", browseBy == "profit" and "profit" or "skill")
    browseTotal, browseHidden = #list, list.hidden or 0
    if browseBy == "group" then list = BrowseDisplay(list) end
    UI.EnsureRows(#list)
  end
  local sectioned = (state.tab == "toget" and not lists.trainer and lists.togetSections ~= nil) or (state.tab == "browse" and browseBy == "group")
  if sectioned and state.tab == "toget" then list = TogetDisplay(lists); UI.EnsureRows(#list) end
  for i, row in ipairs(list) do if main.rows[i] then FillRow(main.rows[i], row, state.tab) end end
  -- sectioned: headers are short rows, so lay the rows out top to bottom
  local contentH = #list * TALL_STEP
  if sectioned then
    local cy = 0
    for i, row in ipairs(list) do
      local r = main.rows[i]
      if r then
        local h = row.header and 26 or TALL
        r.custom = true
        r:SetHeight(h)
        r:ClearAllPoints(); r:SetPoint("TOPLEFT", 0, -cy); r:SetPoint("TOPRIGHT", 0, -cy)
        cy = cy + h + (row.header and 2 or 4)
      end
    end
    contentH = cy
  end
  if box then contentH = UI.PlaceCards(list) end

  if lists.scanned and state.tab == "toget" and not lists.trainerSeen and #unscanned == 0 then -- only without Wowhead data
    main.hint:SetText("Tip: visit your " .. prof.name .. " trainer once to add trainer recipes here.")
  end

  -- stack the top area: banner, Skill-ups switch + note, tip line, then the scrolling list
  local y, x0, x1 = box and BOX.TOP or -138, box and BOX.X or 14, box and -8 or -14
  if main.banner:IsShown() then
    main.banner:ClearAllPoints()
    main.banner:SetPoint("TOPLEFT", x0, y); main.banner:SetPoint("TOPRIGHT", x1, y)
    y = y - (box and 50 or 54)
  end
  main.note = false
  local atTrainer = state.tab == "toget" and lists.trainer ~= nil
  main.browse:Hide()
  if state.tab == "skillups" or state.tab == "maxprofit" or atTrainer or state.tab == "browse" then
    local opts, mode, note
    if state.tab == "browse" then
      opts = { { "group", "By category" }, { "profit", "Most profit" } }
      mode = browseBy
      note = browseTotal .. (browseTotal == 1 and " recipe" or " recipes") .. " you don't know yet, from any source (grey = more skill or a specialisation first)"
        .. (browseHidden > 0 and ("  |cff9a9da4· " .. browseHidden .. " hidden (a specialisation you passed on, or other-faction only)|r") or "")
        .. (browseBy == "group" and "  ·  click a heading to fold it" or "") .. "  ·  hover for profit, mats and where to get it"
    elseif atTrainer then
      opts = { { "profit", "Most profit" }, { "skill", "Cheapest skill-ups" } }
      mode = ns.db.trainerSort or "profit"
      note = "At the " .. prof.name .. " trainer — click Learn to buy. Gray = loses money and no skill-up."
    elseif state.tab == "skillups" then
      opts = { { "surest", "Surest skill-up" }, { "profit", "Most profit" } }
      mode = ns.db.skillSort or "surest"
      note = mode == "profit" and "Most profit first — all can still give a skill-up."
        or "Best chance of a skill-up first — all still make a profit."
    else
      opts = { { "movers", "Top movers" }, { "highest", "Highest profit" }, { "hour", "Gold per hour" } }
      mode = ns.db.profitSort or "movers"
      -- (no note: the buttons say it, and the cards get the room)
    end
    -- in the box they share the tabs' line, up to the incoming gold
    local room = box and math.max(200, BOX.W - 102 - (main.incoming:GetWidth() or 100) - 12 - (tx + 6)) or W - 28
    main.note = note or false
    for i, b in ipairs(main.switch.buttons) do
      local o, w = opts[i], room / #opts
      b:SetShown(o ~= nil)
      b.key = o and o[1]
      if o then b:SetLabel(o[2]); b:SetWidth(w); b:ClearAllPoints(); b:SetPoint("LEFT", (i - 1) * w, 0) end
    end
    main.switch:SetWidth(room)
    main.switch:ClearAllPoints(); main.switch:SetPoint("TOPLEFT", box and tx + 6 or 14, box and -4 or y); main.switch:Show()
    for _, b in ipairs(main.switch.buttons) do
      local on = b.key == mode
      b:SetBackdropColor(unpack(on and C.rowHover or C.row))
      b:SetTint(on and C.accent or nil)
      b.label:SetTextColor(unpack(on and C.text or C.dim))
    end
    main.switchNote:ClearAllPoints()
    main.switchNote:SetPoint("TOPLEFT", 14, y - 34); main.switchNote:SetPoint("TOPRIGHT", -14, y - 34)
    main.switchNote:SetText(note or "")
    main.switchNote:SetShown(note ~= nil and not box)
    if not box then y = y - (note and 56 or 34) end
    if state.tab == "browse" and not box then
      y = y - math.max(0, (main.switchNote:GetStringHeight() or 14) - 14)
    end
  else
    main.switch:Hide()
    if state.tab == "slow" then
      main.switchNote:ClearAllPoints()
      main.switchNote:SetPoint("TOPLEFT", 14, y); main.switchNote:SetPoint("TOPRIGHT", -14, y)
      main.note = "Everything that expired on you, worst sell rate first — and the prices you tried."
      main.switchNote:SetText(main.note)
      main.switchNote:SetShown(not box)
      if not box then y = y - 24 end
    else
      main.switchNote:Hide()
    end
  end
  local under = ns.Sales.Undercuts()
  if #under > 0 then
    main.undercut.list = under
    main.undercut.text:SetText("Undercut on " .. #under .. (box and (#under == 1 and " auction" or " auctions") or " of your auctions — hover to see"))
    main.undercut:SetWidth(box and BOX.X - 14 or W - 28)
    main.undercut:ClearAllPoints(); main.undercut:SetPoint("TOPLEFT", box and 10 or 14, box and -179 or y)
    main.undercut:Show()
    if not box then y = y - 22 end
  else
    main.undercut:Hide()
  end
  if main.hint:GetText() and main.hint:GetText() ~= "" then
    main.hint:ClearAllPoints()
    main.hint:SetPoint("TOPLEFT", x0, y); main.hint:SetPoint("TOPRIGHT", x1, y)
    y = y - 22
  end
  main.scroll:ClearAllPoints()
  local barH = UI.UpdateBatchBar()
  main.scroll:SetPoint("TOPLEFT", x0, box and y or y - 2)
  main.scroll:SetPoint("BOTTOMRIGHT", x1, box and 6 or 30 + barH)
  -- "nothing here" text sits at the top of the list area, under the switch / undercut / tip lines
  main.empty:ClearAllPoints(); main.empty:SetPoint("TOP", main.scroll, "TOP", 0, -24)
  main.content:SetHeight(math.max(1, contentH))
  local listKey = (state.line or 0) .. state.tab .. tostring(ns.db.skillSort) .. tostring(ns.db.profitSort)
    .. tostring(ns.db.browseSort) .. tostring(ns.db.browseMode) .. tostring(ns.db.browseSrc)
  if UI.lastListKey ~= listKey then
    main.scroll:SetVerticalScroll(0) -- new list: back to the top
    UI.lastListKey = listKey
  end
  UI.UpdateThumb()
  if not lists.scanned and state.tab ~= "toget" then
    main.empty:SetText("Open your " .. prof.name .. " window once — this list fills in as soon as I can see your recipes.")
  elseif #list == 0 then
    if state.tab == "skillups" then main.empty:SetText("Nothing you know gives a skill-up with priced mats.\nCheck Recipes to get.")
    elseif state.tab == "maxprofit" and (ns.db.profitSort or "movers") == "movers" then
      main.empty:SetText("Nothing has proven itself yet — an item needs 20+ sales, or 3+ and at least half of what you posted.\nSee Highest profit.")
    elseif state.tab == "maxprofit" and ns.db.profitSort == "hour" and #lists.highest > 0 then
      main.empty:SetText("No craft time is known yet for the recipes that pay.\nCraft one a few times, or see Highest profit.")
    elseif state.tab == "maxprofit" then main.empty:SetText("Nothing you know is profitable at current prices.")
    elseif state.tab == "toget" and lists.trainer then
      main.empty:SetText("This trainer has nothing new for you right now.")
    elseif state.tab == "slow" then main.empty:SetText("Nothing has expired on you yet.\nAnything that comes back unsold shows up here.")
    elseif state.tab == "browse" then main.empty:SetText("You know every recipe there is to get here.")
    else main.empty:SetText("No better recipes found from confirmed sources.") end
  end
  local sales = ns.Sales.Available() and "Journalator sales on" or "|cfff5cc55Journalator not loaded — no sales data|r"
  main.footer:SetText(sales .. (ns.AH.IsOpen() and "   ·   |cff66d17aAuction house open|r" or ""))
  if craft and craft:IsShown() then UI.RefreshCraft() end
end

-- ---------------------------------------------------------------- craft panel
local function BuildCraft()
  craft = CreateFrame("Frame", "MoeMoneyCraftsCraft", main, "BackdropTemplate")
  craft:SetSize(CW, H) -- placed by UI.PlaceCraft() once built (see ShowCraft)
  Paint(craft, C.bg, C.border)
  -- docked, the panel lies on top of the list: it must catch the mouse, or hovering / clicking an empty
  -- spot of the panel reaches the list row underneath (showed another recipe's tooltip)
  craft:EnableMouse(true)
  if craft.EnableMouseWheel then craft:EnableMouseWheel(true) end
  craft:Hide()

  -- ---------------- header: icon, name (2 lines), Start / Back
  local iconBtn = CreateFrame("Button", nil, craft)
  iconBtn:SetSize(46, 46)
  iconBtn:SetPoint("TOPLEFT", 16, -16)
  iconBtn.tex = iconBtn:CreateTexture(nil, "ARTWORK")
  iconBtn.tex:SetAllPoints()
  iconBtn.tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  iconBtn:SetScript("OnEnter", function(self)
    if state.row then UI.Tip(self, "ANCHOR_LEFT"); SetRecipeTooltip(state.row); GameTooltip:Show() end
  end)
  iconBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
  iconBtn:SetScript("OnClick", function() if state.row and IsShiftKeyDown() then UI.ShiftLink(RowLinkTarget(state.row)) end end)
  craft.icon = iconBtn

  local close = Button(craft, 22, 24, "×", 15)
  craft.close = close
  close:SetPoint("TOPRIGHT", -14, -16)
  close:SetScript("OnClick", function()
    if Busy("closeCraft", function() craft:Hide() end) then return end
    craft:Hide()
  end)
  craft.start = Button(craft, 104, 26, "Start »", 13) -- lives in the yellow next-step box (placed below)
  craft.start:SetTint(C.accent)
  craft.start:SetScript("OnClick", function()
    -- already being made: just bring the box back (its counts stay as they are)
    if craft.start.showBox then ns.UI.HideAll(); ns.char.trackerMin = nil; ns.Tracker.Show() return end
    if state.row and state.row.known then ns.Tracker.Start(state.row.line, state.row.spellID, state.qty) end
  end)
  craft.start:SetScript("OnEnter", function(self)
    UI.Tip(self, "ANCHOR_BOTTOM")
    local list, active = ns.Tracker.Batch()
    if self.showBox then
      GameTooltip:AddLine("Show the batch box")
      GameTooltip:AddLine("This is in the batch you're making. The box walks you through each step.", 1, 1, 1, true)
    elseif not active and #list > 0 and state.row and ns.Tracker.CanBatch(state.row) then
      GameTooltip:AddLine("Start the batch")
      GameTooltip:AddLine("Makes this and the recipes you added with + Batch from one box: one shopping list, Buy buttons, and a Craft button for whichever you can make first.", 1, 1, 1, true)
    else
      GameTooltip:AddLine("Start making this")
      GameTooltip:AddLine("Closes this window and shows a small tracker with your mats and buy buttons. Click the tracker's title to come back here.", 1, 1, 1, true)
      if active and #list > 1 and state.row and not ns.Tracker.InBatch(state.row.spellID) then
        GameTooltip:AddLine("This replaces the batch you're making — use + Batch to add to it instead.", 0.96, 0.8, 0.33, true)
      end
    end
    GameTooltip:Show()
  end)
  craft.start:SetScript("OnLeave", function() GameTooltip:Hide() end)

  craft.name = Text(craft, 16, C.text)
  craft.name:SetPoint("TOPLEFT", iconBtn, "TOPRIGHT", 12, 0)
  craft.name:SetPoint("RIGHT", close, "LEFT", -10, 0)
  craft.name:SetWordWrap(true)
  craft.name:SetJustifyV("TOP")
  if craft.name.SetMaxLines then craft.name:SetMaxLines(2) end
  craft.sub = Text(craft, 12, C.dim)
  craft.sub:SetPoint("TOPLEFT", craft.name, "BOTTOMLEFT", 0, -6)
  craft.sub:SetPoint("RIGHT", close, "LEFT", -10, 0)
  craft.sub:SetWordWrap(true)
  craft.sub:SetJustifyV("TOP")
  craft.sub:SetSpacing(2)
  if craft.sub.SetMaxLines then craft.sub:SetMaxLines(3) end

  -- ---------------- where prices come from + the next step (yellow box)
  craft.scan = Text(craft, 12, C.dim)
  craft.scan:SetPoint("TOPLEFT", 16, -110)
  craft.scan:SetPoint("TOPRIGHT", -16, -110)
  local nextBox = CreateFrame("Frame", nil, craft, "BackdropTemplate")
  nextBox:SetPoint("TOPLEFT", 16, -128)
  nextBox:SetPoint("TOPRIGHT", -16, -128)
  nextBox:SetHeight(38)
  Paint(nextBox, { 0.17, 0.15, 0.08, 1 }, { 0.42, 0.35, 0.14, 1 })
  craft.start:SetParent(nextBox)
  craft.start:SetPoint("RIGHT", nextBox, "RIGHT", -6, 0)
  -- + Batch here too: add a one-off (a suit or kit for an alt) without going back to the lists
  craft.batchBtn = Button(nextBox, 74, 26, "+ Batch", 12)
  craft.batchBtn:SetPoint("RIGHT", nextBox, "RIGHT", -6, 0)
  craft.batchBtn:SetTint(C.accent)
  craft.batchBtn:SetScript("OnClick", function()
    local row = state.row
    if not (row and ns.Tracker.CanBatch(row)) then return end
    ns.Tracker.ToggleBatch(row.line, row.spellID, state.qty)
    UI.Refresh()
  end)
  craft.batchBtn:SetScript("OnEnter", function(self)
    local row = state.row
    if not row then return end
    UI.Tip(self, "ANCHOR_BOTTOM")
    if ns.Tracker.InBatch(row.spellID) then
      GameTooltip:AddLine("In the batch")
      GameTooltip:AddLine("Click to take it out — nothing else changes.", 1, 1, 1, true)
    else
      local _, active = ns.Tracker.Batch()
      GameTooltip:AddLine("Add to the batch")
      GameTooltip:AddLine(string.format("Adds %d of this (the count above) %s", state.qty or 1, active
        and "to what you're making now — its mats join the one shopping list."
        or "to the batch. Add more, then Start: one box, one shopping list."), 1, 1, 1, true)
    end
    GameTooltip:Show()
  end)
  craft.batchBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
  craft.batchBtn:Hide()
  craft.next = Text(nextBox, 13, C.warn)
  craft.next:SetPoint("LEFT", 10, 0)
  craft.next:SetPoint("RIGHT", craft.start, "LEFT", -8, 0)
  craft.nextBox = nextBox

  -- ---------------- PROFIT
  local profitHead = Text(craft, 11, C.accent)
  craft.profitHead = profitHead
  profitHead:SetPoint("TOPLEFT", 16, -178)
  profitHead:SetText("PROFIT  |cffb5b9c2after the 5% auction house cut|r")
  local pbox = CreateFrame("Frame", nil, craft, "BackdropTemplate")
  pbox:SetPoint("TOPLEFT", 16, -194)
  pbox:SetPoint("TOPRIGHT", -16, -194)
  pbox:SetHeight(32)
  Paint(pbox, C.panel, C.panel)
  craft.pbox = pbox
  craft.perCraft = Text(pbox, 14, C.text)
  craft.perCraft:SetPoint("LEFT", 12, 0)
  craft.batch = Text(pbox, 14, C.text, "RIGHT")
  craft.batch:SetPoint("RIGHT", -12, 0)

  -- ---------------- quantity
  local minus = Button(craft, 28, 26, "−", 15)
  minus:SetPoint("TOPLEFT", 16, -236)
  craft.minus = minus
  local box = CreateFrame("EditBox", nil, craft, "BackdropTemplate")
  box:SetSize(50, 26)
  box:SetPoint("LEFT", minus, "RIGHT", 5, 0)
  Paint(box, C.panel, C.border)
  box:SetFont(FONT, 14, "")
  box:SetJustifyH("CENTER")
  box:SetAutoFocus(false)
  box:SetNumeric(true)
  box:SetMaxLetters(3)
  local plus = Button(craft, 28, 26, "+", 15)
  plus:SetPoint("LEFT", box, "RIGHT", 5, 0)
  local function SetQty(n) state.qty = ns.Clamp(n or 1, 1, 999); UI.RefreshCraft() end
  minus:SetScript("OnClick", function() SetQty(state.qty - 1) end)
  plus:SetScript("OnClick", function() SetQty(state.qty + 1) end)
  box:SetScript("OnEnterPressed", function(self) SetQty(tonumber(self:GetText())); self:ClearFocus() end)
  box:SetScript("OnEditFocusLost", function(self) SetQty(tonumber(self:GetText())) end)
  box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  craft.qtyBox = box
  craft.canMake = Text(craft, 12, C.dim)
  craft.canMake:SetPoint("LEFT", plus, "RIGHT", 10, 0)
  local upTo = Button(craft, 150, 26, "", 12)
  upTo:SetPoint("TOPRIGHT", -16, -236)
  upTo:SetScript("OnClick", function(self) if self.n and self.n > 0 then SetQty(self.n) end end)
  upTo:SetScript("OnEnter", function(self)
    UI.Tip(self, "ANCHOR_TOP")
    GameTooltip:AddLine("Most crafts that each still make money")
    GameTooltip:AddLine(ns.AH.IsOpen() and "From the live listings." or "Open the auction house to read the real listings.", 1, 1, 1, true)
    GameTooltip:Show()
  end)
  upTo:SetScript("OnLeave", function() GameTooltip:Hide() end)
  craft.upTo = upTo

  -- ---------------- MATERIALS (scrolls if a recipe has many)
  local head = Text(craft, 11, C.accent)
  head:SetPoint("TOPLEFT", 16, -276)
  head:SetText("MATERIALS  |cffb5b9c2have / need|r")
  craft.matHead = head
  local ROWW = CW - 32
  -- right edges inside a row: have/need, price; buttons take the last 96 px
  local COL = { have = ROWW - 96 - 6 - 54 - 6, price = ROWW - 96 - 6 }
  craft.COL = COL
  craft.matScroll = CreateFrame("ScrollFrame", nil, craft)
  craft.matScroll:SetPoint("TOPLEFT", 16, -294)
  craft.matContent = CreateFrame("Frame", nil, craft.matScroll)
  craft.matContent:SetSize(ROWW, MATROWS * 50)
  craft.matScroll:SetScrollChild(craft.matContent)
  craft.matScroll:EnableMouseWheel(true)
  craft.matScroll:SetScript("OnMouseWheel", function(self, delta)
    local max = math.max(0, craft.matContent:GetHeight() - self:GetHeight())
    self:SetVerticalScroll(ns.Clamp(self:GetVerticalScroll() - delta * 50, 0, max))
  end)
  craft.mats = {}
  for i = 1, MATROWS do
    local m = CreateFrame("Frame", nil, craft.matContent, "BackdropTemplate")
    m:SetSize(ROWW, 46) -- height grows with the name / note (set in RefreshCraft)
    m:SetPoint("TOPLEFT", 0, -(i - 1) * 50)
    Paint(m, C.row, C.row)
    m.icon = m:CreateTexture(nil, "ARTWORK")
    m.icon:SetSize(30, 30); m.icon:SetPoint("TOPLEFT", 8, -8)
    m.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    m.name = Text(m, 14, C.text)
    m.name:SetPoint("TOPLEFT", m, "TOPLEFT", 47, -13)
    m.name:SetPoint("RIGHT", m, "LEFT", COL.have - 54 - 6, 0)
    m.name:SetWordWrap(true)
    m.name:SetJustifyV("TOP")
    if m.name.SetMaxLines then m.name:SetMaxLines(2) end
    -- second line: alts / bank / vendor / buy-or-make (only when it applies) — runs under the
    -- have/need and price columns too, so it never gets cut short
    m.note = Text(m, 12, C.dim)
    m.note:SetPoint("TOPLEFT", m.name, "BOTTOMLEFT", 0, -5)
    m.note:SetPoint("RIGHT", m, "LEFT", COL.price, 0)
    m.note:SetWordWrap(true)
    m.note:SetJustifyV("TOP")
    m.note:SetSpacing(2)
    if m.note.SetMaxLines then m.note:SetMaxLines(3) end
    m.note:Hide()
    -- icon + name: hover for the item, shift-click to paste it
    m.link = CreateFrame("Button", nil, m)
    m.link:SetPoint("TOPLEFT"); m.link:SetSize(COL.have - 60, 36)
    m.link:SetScript("OnEnter", function(self)
      if m.data then UI.Tip(self, "ANCHOR_LEFT"); UI.SetItemQuiet(m.data.itemID, true); GameTooltip:Show() end
    end)
    m.link:SetScript("OnLeave", function() GameTooltip:Hide() end)
    m.link:SetScript("OnClick", function() if m.data and IsShiftKeyDown() then UI.ShiftLink(m.data.itemID) end end)
    -- have / need (hover: bags, bank, other characters)
    m.haveBtn = CreateFrame("Button", nil, m)
    m.haveBtn:SetSize(54, 28); m.haveBtn:SetPoint("TOPRIGHT", m, "TOPLEFT", COL.have, -7)
    m.need = Text(m.haveBtn, 14, C.text, "RIGHT"); m.need:SetPoint("RIGHT"); m.need:SetWidth(54)
    m.have = m.need -- (one combined "have / need" number)
    m.haveBtn:SetScript("OnEnter", function(self)
      local mat = m.data
      if not mat then return end
      UI.Tip(self, "ANCHOR_TOP")
      GameTooltip:AddDoubleLine("In your bags", mat.bags, 1, 1, 1, 1, 1, 1)
      if mat.have > mat.bags then GameTooltip:AddDoubleLine("In your bank", mat.have - mat.bags, 1, 1, 1, 0.55, 0.75, 1) end
      GameTooltip:AddDoubleLine("Needed", mat.need, 1, 1, 1, 1, 1, 1)
      if mat.fromBank > 0 then GameTooltip:AddLine("Take " .. mat.fromBank .. " out of the bank — crafting only uses your bags.", 0.55, 0.75, 1, true) end
      if mat.alts > 0 then GameTooltip:AddLine(" "); GameTooltip:AddLine("Also on your other characters") end
      for _, c in ipairs(mat.altList) do
        local where = {}
        if c.bags > 0 then where[#where + 1] = c.bags .. " bags" end
        if c.bank > 0 then where[#where + 1] = c.bank .. " bank" end
        if c.mail > 0 then where[#where + 1] = c.mail .. " mail" end
        GameTooltip:AddDoubleLine(c.name, c.total .. " (" .. table.concat(where, ", ") .. ")", 1, 1, 1, 1, 1, 1)
      end
      GameTooltip:Show()
    end)
    m.haveBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
    m.short = Text(m, 11, C.text, "RIGHT"); m.short:Hide() -- (folded into have / need)
    m.priceBtn = CreateFrame("Button", nil, m)
    m.priceBtn:SetSize(54, 28); m.priceBtn:SetPoint("TOPRIGHT", m, "TOPLEFT", COL.price, -7)
    m.price = Text(m.priceBtn, 13, C.text, "RIGHT"); m.price:SetPoint("RIGHT"); m.price:SetWidth(54)
    m.tag = Text(m.priceBtn, 9, C.dim, "RIGHT"); m.tag:Hide()
    m.priceBtn:SetScript("OnEnter", function(self) UI.LadderTooltip(self, m.data) end)
    m.priceBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
    m.buy = Button(m, 88, 28, "Buy", 12)
    m.buy:SetPoint("TOPRIGHT", -6, -7)
    -- second button for mats you can buy OR make
    m.make2 = Button(m, 44, 28, "Make", 12)
    m.make2:SetPoint("TOPRIGHT", -6, -7)
    m.make2:SetScript("OnClick", function()
      local mat = m.data
      if not mat then return end
      ns.Engine.SetMatChoice(mat.itemID, "make")
      UI.OpenMakeRecipe(mat)
    end)
    m.make2:SetScript("OnEnter", function(self) UI.LadderTooltip(self, m.data) end)
    m.make2:SetScript("OnLeave", function() GameTooltip:Hide() end)
    m.make2:Hide()
    m.buy:SetScript("OnClick", function(self, mouse) UI.BuyClicked(m.data, mouse) end)
    if m.buy.SetMotionScriptsWhileDisabled then m.buy:SetMotionScriptsWhileDisabled(true) end
    m.buy:HookScript("OnEnter", function(self)
      local mat = m.data
      if mat and mat.vendor and mat.short > 0 then UI.LadderTooltip(self, mat)
      elseif mat and mat.alt and mat.short > 0 then
        UI.Tip(self, "ANCHOR_TOP")
        GameTooltip:AddLine("The cheaper way")
        GameTooltip:AddLine(UI.MatSourceText(mat.alt, mat.itemID), 1, 1, 1, true)
        if mat.alt.kind == "de" then
          GameTooltip:AddLine(UI.OddsText(mat.alt.odds), 0.8, 0.8, 0.8, true)
          GameTooltip:AddLine("A roll: this is the average. One green per click (quote, then confirm), then disenchant it. Only the mat you want counts — the rest is a bonus.", 0.6, 0.6, 0.6, true)
        else
          GameTooltip:AddLine("Right-click them in your bags to " .. mat.alt.verb .. " (3 Lesser = 1 Greater).", 0.6, 0.6, 0.6, true)
        end
        GameTooltip:Show()
      elseif mat and mat.short > 0 and not ns.AH.IsOpen() and not mat.make then
        UI.Tip(self, "ANCHOR_TOP")
        GameTooltip:AddLine("Buy at the auction house")
        GameTooltip:AddLine("Open the auction house and this button buys " .. mat.short .. " at the live price (quote first, then confirm).", 1, 1, 1, true)
        GameTooltip:Show()
      elseif mat and mat.short <= 0 and mat.fromBank == 0 then
        UI.Tip(self, "ANCHOR_TOP"); GameTooltip:AddLine("You have enough"); GameTooltip:Show()
      end
    end)
    m.buy:HookScript("OnLeave", function() GameTooltip:Hide() end)
    m:Hide()
    craft.mats[i] = m
  end

  -- ---------------- bottom: status · to buy + main button · craft / pattern row · how to get it
  craft.status = Text(craft, 12, C.dim)
  craft.status:SetPoint("BOTTOMLEFT", 16, 14)
  craft.status:SetPoint("BOTTOMRIGHT", -16, 14)
  craft.status:SetWordWrap(true)
  craft.status:SetSpacing(3)
  craft.fill = Button(craft, 196, 32, "Fill from AH", 13)
  craft.fill:SetPoint("BOTTOMRIGHT", -16, 62)
  craft.fillCost = Text(craft, 14, C.text)
  craft.fillCost:SetPoint("BOTTOMLEFT", craft.fill, "LEFT", -(CW - 32 - 196), 1)
  craft.fillCost:SetPoint("RIGHT", craft.fill, "LEFT", -10, 0)
  craft.fillSub = Text(craft, 12, C.dim)
  craft.fillSub:SetPoint("TOPLEFT", craft.fillCost, "BOTTOMLEFT", 0, -3)
  craft.fillSub:SetPoint("RIGHT", craft.fill, "LEFT", -10, 0)
  craft.fill:SetScript("OnClick", function(_, mouse) UI.FillClicked(mouse) end)

  -- craft buttons: secure so they can open the profession window and drop a druid's form
  local function SecureButton(w, h, label)
    local b = CreateFrame("Button", nil, craft, "SecureActionButtonTemplate, BackdropTemplate")
    b:SetSize(w, h)
    Paint(b, C.row, C.accent)
    b.label = Text(b, 13, C.text, "CENTER")
    b.label:SetPoint("CENTER")
    b.label:SetText(label)
    b:RegisterForClicks("LeftButtonUp", "LeftButtonDown")
    b:SetAttribute("useOnKeyDown", false)
    b:SetScript("OnEnter", function(self) self:SetBackdropColor(unpack(C.rowHover)) end)
    b:SetScript("OnLeave", function(self) self:SetBackdropColor(unpack(C.row)) end)
    b:SetScript("PostClick", function(self, _, down)
      if down or self.mode ~= "craft" or not self.count or self.count < 1 then return end
      UI.DoCraft(self.count)
    end)
    return b
  end
  craft.craftOne = SecureButton(100, 32, "Craft")
  craft.craftAll = SecureButton(160, 32, "Craft all")
  craft.craftDock = { { craft.craftOne, "BOTTOMLEFT", 16, 104 }, { craft.craftAll, "BOTTOMLEFT", 122, 104 } }
  for _, d in ipairs(craft.craftDock) do d[1]:SetPoint(d[2], craft, d[2], d[3], d[4]) end
  craft.stop = Button(craft, 76, 32, "Stop", 13)
  craft.stop:SetPoint("BOTTOMLEFT", 288, 104)
  craft.stop:SetScript("OnClick", function()
    if C_TradeSkillUI.StopRecipeRepeat then C_TradeSkillUI.StopRecipeRepeat() end
    UI.crafting = nil
    UI.RefreshCraft()
  end)
  craft.stop:Hide()
  craft.buyPattern = Button(craft, 262, 32, "", 13)
  craft.buyPattern:SetPoint("BOTTOMLEFT", 16, 104)
  craft.buyPattern:SetTint(C.accent)
  craft.buyPattern:SetScript("OnClick", function() UI.BuyPatternClicked() end)
  craft.buyPattern:Hide()
  craft.waypoint = Button(craft, 150, 32, "Set waypoint", 13)
  craft.waypoint:SetPoint("BOTTOMRIGHT", -16, 104)
  craft.waypoint:SetScript("OnClick", function(self) if self.target then UI.SetWaypoint(unpack(self.target)) end end)
  craft.waypoint:Hide()
  craft.bookHint = Text(craft, 12, C.dim)
  craft.bookHint:SetPoint("BOTTOMLEFT", 16, 112)
  craft.bookHint:SetText("Craft it in the profession window »  (it's open on that recipe)")
  craft.bookHint:Hide()
  craft.combat = Text(craft, 12, C.dim)
  craft.combat:SetPoint("BOTTOMLEFT", 16, 112)
  craft.combat:SetText("Crafting buttons come back after combat.")
  craft.combat:Hide()
  craft.howto = Text(craft, 12, C.text)
  craft.howto:SetPoint("BOTTOMLEFT", 16, 146)
  craft.howto:SetPoint("BOTTOMRIGHT", -16, 146)
  craft.howto:SetWordWrap(true)
  craft.howto:SetJustifyV("BOTTOM")
  craft.howto:SetSpacing(3)
  craft.howtoHead = Text(craft, 11, C.accent)
  craft.howtoHead:SetPoint("BOTTOMLEFT", craft.howto, "TOPLEFT", 0, 6)
  craft.howtoHead:SetText("HOW TO GET IT")
  craft.howtoHead:Hide()

  -- the materials list ends where the bottom area begins
  craft.matScroll:SetPoint("BOTTOMRIGHT", -16, 146)
  -- in the bottom box a long status or "How to get it" may be cut: hover for all of it
  local function Whole(fs)
    local b = CreateFrame("Button", nil, craft)
    b:SetAllPoints(fs)
    b:SetScript("OnEnter", function(self)
      local t = fs:GetText()
      if not t or t == "" then return end
      UI.Tip(self, "ANCHOR_TOP")
      for line in t:gmatch("[^\n]+") do GameTooltip:AddLine(line, 1, 1, 1, true) end
      GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    b:Hide()
    return b
  end
  craft.statusHover, craft.howtoHover = Whole(craft.status), Whole(craft.howto)
  UI.craftBox = false -- (built in its tall shape; UI.CraftShape changes it)
end

-- ---------------------------------------------------------------- the recipe panel inside the bottom box
-- The same panel in three columns (Moe, 2026-12-28): the recipe, next step and count | profit and what's left to buy |
-- the materials. A recipe you don't know yet has How to get it in the middle, and its profit under the name.
local BA, BB, BC = { x = 10, w = 350 }, { x = 372, w = 288 }, { x = 676 }
function UI.CraftShape(b)
  if UI.craftBox == b then return end
  UI.craftBox = b
  local c = craft
  local function At(f, ...) f:ClearAllPoints(); f:SetPoint(...) end
  local function Wide(f, x, y, side) At(f, "TOPLEFT", x, y); f:SetPoint("TOPRIGHT", -side, y) end
  c.icon:SetSize(b and 42 or 46, b and 42 or 46)
  At(c.icon, "TOPLEFT", b and BA.x or 16, b and -8 or -16)
  At(c.close, "TOPRIGHT", b and -8 or -14, b and -6 or -16)
  c.name:SetFont(FONT, b and 15 or 16, "")
  if c.name.SetMaxLines then c.name:SetMaxLines(b and 1 or 2) end
  c.name:SetWidth(b and BA.w - 50 or 0); c.sub:SetWidth(b and BA.w - 50 or 0)
  At(c.name, "TOPLEFT", c.icon, "TOPRIGHT", b and 8 or 12, 0)
  At(c.sub, "TOPLEFT", c.name, "BOTTOMLEFT", 0, b and -3 or -6)
  if not b then c.name:SetPoint("RIGHT", c.close, "LEFT", -10, 0); c.sub:SetPoint("RIGHT", c.close, "LEFT", -10, 0) end
  c.sub:SetSpacing(b and 1 or 2)
  c.next:SetFont(FONT, b and 12 or 13, ""); c.next:SetWordWrap(b)
  if c.next.SetMaxLines then c.next:SetMaxLines(b and 2 or 1) end
  c.scan:SetFont(FONT, b and 11 or 12, "")
  c.status:SetFont(FONT, b and 11 or 12, ""); c.status:SetSpacing(b and 0 or 3)
  if c.status.SetMaxLines then c.status:SetMaxLines(b and 4 or 0) end
  c.howto:SetFont(FONT, b and 11 or 12, ""); c.howto:SetSpacing(b and 2 or 3); c.howto:SetJustifyV(b and "TOP" or "BOTTOM")
  if c.howto.SetMaxLines then c.howto:SetMaxLines(b and 9 or 0) end
  c.combat:SetAlpha(b and 0 or 1) -- (beside the crafting window the craft buttons are in that one)
  c.statusHover:SetShown(b); c.howtoHover:SetShown(b)
  if b then
    At(c.minus, "TOPLEFT", BA.x, -136)
    At(c.matHead, "TOPLEFT", BC.x, -11)
    At(c.matScroll, "TOPLEFT", BC.x, -30); c.matScroll:SetPoint("BOTTOMRIGHT", -20, 8)
    return
  end
  -- the tall panel: as BuildCraft made it (UI.LayoutCraftBottom stacks the bottom part)
  Wide(c.scan, 16, -110, 16)
  Wide(c.nextBox, 16, -128, 16); c.nextBox:SetHeight(38)
  c.profitHead:SetWidth(0); At(c.profitHead, "TOPLEFT", 16, -178)
  Wide(c.pbox, 16, -194, 16); c.pbox:SetHeight(32)
  At(c.perCraft, "LEFT", 12, 0); At(c.batch, "RIGHT", -12, 0)
  At(c.minus, "TOPLEFT", 16, -236)
  c.upTo:SetSize(150, 26); At(c.upTo, "TOPRIGHT", -16, -236)
  At(c.matHead, "TOPLEFT", 16, -276); c.matHead:SetText("MATERIALS  |cffb5b9c2have / need|r")
  At(c.matScroll, "TOPLEFT", 16, -294)
  c.fill:SetSize(196, 32)
  At(c.fillSub, "TOPLEFT", c.fillCost, "BOTTOMLEFT", 0, -3); c.fillSub:SetPoint("RIGHT", c.fill, "LEFT", -10, 0)
  c.stop:SetSize(76, 32)
  c.buyPattern:SetSize(262, 32); c.waypoint:SetSize(150, 32)
  c.status:SetWidth(0)
  At(c.status, "BOTTOMLEFT", 16, 14); c.status:SetPoint("BOTTOMRIGHT", -16, 14)
  c.howto:SetWidth(0)
  At(c.howtoHead, "BOTTOMLEFT", c.howto, "TOPLEFT", 0, 6)
  for _, f in ipairs({ c.scan, c.nextBox, c.profitHead, c.upTo, c.fill, c.fillCost, c.fillSub }) do f:Show() end
end

-- what changes with the recipe (after UI.RefreshCraft filled everything in)
function UI.LayoutCraftBox(row, matH)
  local c, known = craft, row.known and true or false
  local function At(f, x, y, w, h) f:ClearAllPoints(); f:SetPoint("TOPLEFT", x, y); if w then f:SetWidth(w) end if h then f:SetHeight(h) end end
  for _, f in ipairs({ c.scan, c.nextBox, c.profitHead, c.upTo, c.fill, c.fillCost, c.fillSub }) do f:SetShown(known) end
  c.bookHint:Hide()
  c.perCraft:ClearAllPoints(); c.batch:ClearAllPoints()
  if known then
    At(c.nextBox, BA.x, -86, BA.w, 38)
    c.profitHead:SetText(row.valueSrc == "vendor" and "PROFIT  |cffe2b54a(vendor)|r |cffb5b9c2pays more than the AH|r"
      or ("PROFIT  |cff9a9da4(AH)|r |cffb5b9c2after 5% cut" .. ((row.depositLoss or 0) >= 0.5 and (" and |r|cffeb6161" .. Money(row.depositLoss) .. " deposits|r") or "|r")))
    At(c.profitHead, BB.x, -8, BB.w)
    At(c.pbox, BB.x, -24, BB.w, 46)
    c.perCraft:SetPoint("TOPLEFT", 8, -6); c.batch:SetPoint("TOPLEFT", 8, -26)
    At(c.upTo, BB.x, -80, BB.w, 26)
    At(c.scan, BB.x, -116, BB.w)
    At(c.fillCost, BB.x, -148, BB.w); At(c.fillSub, BB.x, -168, BB.w)
    At(c.fill, BB.x, -194, BB.w, 32)
  else
    At(c.pbox, BA.x, -86, BA.w, 38)
    c.perCraft:SetPoint("LEFT", 8, 0); c.batch:SetPoint("RIGHT", -8, 0)
    At(c.howtoHead, BB.x, -8)
    At(c.howto, BB.x, -22, BB.w)
    At(c.waypoint, BB.x, -170, BB.w, 26)
    At(c.buyPattern, BB.x, -200, BB.w, 26)
  end
  At(c.status, BA.x, -172, BA.w)
  At(c.stop, BA.x + BA.w - 60, -136, 60, 26)
  -- four materials show at once: say so when there's more
  local more = matH - 3 > BOX.H - 38
  c.matHead:SetText("MATERIALS  |cffb5b9c2have / need" .. (more and "  ·  scroll for more" or "") .. "|r")
end

function UI.LadderTooltip(owner, mat)
  if not mat then return end
  UI.Tip(owner, "ANCHOR_TOP")
  GameTooltip:AddLine(ItemName(mat.itemID))
  local ladder = ns.AH.ladders[mat.itemID]
  if mat.makeUnit and (mat.buyUnit or mat.vendor) then
    local buy = mat.buyUnit or mat.avg
    local data = ns.RecipeData[mat.makeSpell]
    local parts = {}
    for _, r in ipairs(data and data.reagents or {}) do parts[#parts + 1] = r.quantity .. " " .. ItemName(r.itemID) end
    GameTooltip:AddDoubleLine("Buy", Money(buy) .. " each", 1, 1, 1, mat.make and 0.8 or 0.4, mat.make and 0.8 or 0.82, mat.make and 0.8 or 0.48)
    GameTooltip:AddDoubleLine("Make", Money(mat.makeUnit) .. " each", 1, 1, 1, mat.make and 0.4 or 0.8, mat.make and 0.82 or 0.8, mat.make and 0.48 or 0.8)
    GameTooltip:AddLine("  (" .. table.concat(parts, " + ") .. ")", 0.6, 0.6, 0.6, true)
    if mat.makeCrafts and mat.makeCrafts > 0 then
      GameTooltip:AddLine(string.format("This batch: %d crafts%s", mat.makeCrafts,
        mat.makeSecs and string.format(", about %d min %02d sec", math.floor(mat.makeSecs / 60), math.floor(mat.makeSecs % 60)) or ""), 0.8, 0.8, 0.8)
    end
    GameTooltip:AddLine((mat.makeUnit < (buy or 0)) and "Making it is cheaper — your call: Buy or Make."
      or "Buying it is cheaper — your call: Buy or Make.", 0.4, 0.82, 0.48, true)
    if mat.make then GameTooltip:Show() return end
  end
  if mat.vendor then
    GameTooltip:AddLine("Buy from a vendor — not the auction house", 0.55, 0.75, 1)
    GameTooltip:AddDoubleLine(mat.typesSeen and "Sold by (your visits)" or "Usually sold by", table.concat(mat.types or {}, ", "), 1, 1, 1, 1, 1, 1)
    GameTooltip:AddDoubleLine("Price each", Money(mat.avg) .. (mat.vendorConfirmed and "" or " (estimate)"), 1, 1, 1, 1, 1, 1)
    if mat.short > 0 then
      GameTooltip:AddLine(mat.atMerchant and "This merchant has it — click Buy." or "Open a vendor that sells it, then click Buy.", 0.6, 0.6, 0.6, true)
    end
  elseif ladder and #ladder.tiers > 0 then
    GameTooltip:AddLine("Live listings (cheapest first)", 0.89, 0.71, 0.29)
    local left = mat.short
    for i, t in ipairs(ladder.tiers) do
      if i > 8 then GameTooltip:AddLine("…", 0.6, 0.6, 0.6) break end
      local take = math.max(0, math.min(left, t.qty))
      left = left - take
      local r, g, b = 0.8, 0.8, 0.8
      if take > 0 then r, g, b = 1, 1, 1 end
      GameTooltip:AddDoubleLine(Money(t.price), t.qty .. " listed" .. (take > 0 and ("  › buy " .. take) or ""), r, g, b, r, g, b)
    end
    if mat.avg then GameTooltip:AddDoubleLine("Your " .. mat.short .. " average", Money(mat.avg), 1, 1, 1, 1, 1, 1) end
    if mat.notEnough then GameTooltip:AddLine("Not enough listed for this many", 0.92, 0.38, 0.38) end
  else
    local src = ({ AH = "your last scan", vendor = "a merchant", make = "crafting it yourself" })[mat.src]
    GameTooltip:AddLine(src and ("Estimate from " .. src) or "No price for it yet — scan the AH", 1, 1, 1)
    if mat.src == "AH" then GameTooltip:AddLine("Open the auction house for the real listings.", 0.6, 0.6, 0.6, true) end
  end
  GameTooltip:Show()
end

local currentPlan
function UI.RefreshCraft()
  if not craft or not craft:IsShown() or not state.row then return end
  if Busy("refreshCraft", UI.RefreshCraft) then return end
  -- re-price the row with fresh data
  local skill = ns.Professions.Skill(state.row.line) or 0
  local row = ns.Engine.Row(state.row.line, state.row.spellID, skill)
  row.learn = state.row.learn
  -- opened straight from a recipe (the profession book, Naowh's list, a link), not from Recipes to get /
  -- Browse: work out where to learn it here, so "How to get it" is never blank
  if not row.known and not row.learn then
    local ok, learn = pcall(ns.Engine.LearnInfo, row.line, row.spellID, skill)
    row.learn = ok and learn or nil
  end
  state.row = row
  local ladders = ns.AH.ladders
  local plan = ns.Engine.Plan(row, state.qty, ladders)
  currentPlan = plan

  craft.icon.tex:SetTexture(ns.Engine.RecipeIcon(row))
  craft.name:SetText(RowName(row) .. (row.yield > 1 and (" x" .. row.yield) or ""))
  craft.name:SetTextColor(unpack(DIFF[row.color] or C.text))
  local bracket, word = SaleBracket(row)
  local srcText = ({ sold = "your avg sale", AH = "AH", vendor = "merchant" })[row.valueSrc] or "?"
  local sub = string.format("%d%% skill-up · sells for %s (%s)\n%s — %s", math.floor(row.chance * 100 + 0.5), Money(row.unitValue), srcText, bracket, word)
  local st = row.itemID and ns.Sales.Stock(row.itemID)
  if st and st.total > 0 then sub = sub .. " · |cff8cbfff" .. st.total .. " in stock|r" end
  if row.noItem then
    sub = string.format("%d%% skill-up · enchant", math.floor(row.chance * 100 + 0.5))
    if row.line == ns.Enchant.LINE then
      for _, o in ipairs(ns.Enchant.Offers()) do
        if o.spellID == row.spellID then
          sub = sub .. " · " .. (o.have > 0 and ("|cff66d17a×" .. o.have .. " on hand|r") or "|cffeb6161none on hand|r") .. " (bags + bank)"
        end
      end
    end
  end
  -- how long it takes: one craft, and the batch you've set
  local t = UI.CraftTime(row.spellID)
  if t then
    local secs = ns.Tracker.CraftSecs(row.spellID)
    sub = sub .. "  ·  |cff8cbfff" .. t .. " each|r" .. ((state.qty or 1) > 1 and (" · " .. state.qty .. " take " .. ns.Tracker.TimeText(secs * state.qty)) or "")
  end
  if row.learn then sub = "|cffe2b54aLearn first:|r " .. UI.SourceText(row.learn) .. " · " .. sub end
  craft.sub:SetText(sub)

  if row.valueSrc == "vendor" then
    craft.profitHead:SetText("PROFIT  |cffe2b54a(vendor)|r |cffb5b9c2sell to a vendor — pays more than the AH|r")
  else
    craft.profitHead:SetText("PROFIT  |cff9a9da4(AH)|r |cffb5b9c2after the 5% cut" .. ((row.depositLoss or 0) >= 0.5
      and (" and |r|cffeb6161" .. Money(row.depositLoss) .. " lost deposits each|r") or "|r"))
  end
  local per = plan.perCraft
  craft.perCraft:SetText("Each  " .. (per and ((per >= 0 and "|cff66d17a" or "|cffeb6161") .. SignedMoney(per) .. "|r") or "—"))
  craft.batch:SetText(string.format("Batch of %d  %s", state.qty, plan.profit and ((plan.profit >= 0 and "|cff66d17a" or "|cffeb6161") .. SignedMoney(plan.profit) .. "|r") or "—")
    .. (plan.estimated and " |cff9a9da4est.|r" or "")
    .. (plan.stations and ("  |cfff5cc55" .. plan.stations .. (plan.stations == 1 and " rack" or " racks") .. "|r") or ""))
  craft.qtyBox:SetText(tostring(state.qty))
  if ns.AH.IsOpen() then
    craft.scan:SetText("|cff66d17aLive auction house prices|r")
  else
    local at = ns.Prices.LastScanTime()
    craft.scan:SetText("Prices: estimates from your AH scan " .. (at and ns.FormatAgo(time() - at) or "(no scan yet)"))
  end
  -- the next step, highlighted. A recipe you can batch shows one button: + Batch, then (once it's in) Start batch
  local canBatch = row.known and ns.Tracker.CanBatch(row) and true or false
  local batchList, batchOn = ns.Tracker.Batch()
  local _, inEntry = ns.Tracker.InBatch(row.spellID)
  local finished = batchOn and inEntry and inEntry.qty <= 0
  local nextStep
  if not row.known then nextStep = "Learn this recipe first — see How to get it below."
  elseif not canBatch then nextStep = "Next: click Start. It walks you through it."
  elseif finished then nextStep = "Made. Click Start to make more."
  elseif inEntry and batchOn then nextStep = "In your batch. Click Show box to keep going."
  elseif inEntry then nextStep = "Added! Add more recipes, or click Start batch."
  elseif batchOn or #batchList > 0 then nextStep = "Next: click + Batch to add it to your batch."
  else nextStep = "Next: click + Batch to add this." end
  if row.station and row.known then
    local met = ns.Engine.StationMet(row.spellID, row.station)
    nextStep = nextStep .. (met == true and ("  |cff66d17a" .. row.station.name .. " nearby|r")
      or met == false and ("  |cffeb6161No " .. row.station.name .. " nearby|r")
      or ("  |cfff5cc55Needs " .. ns.A(row.station.name) .. " nearby|r"))
  end
  craft.next:SetText(nextStep)
  craft.next:ClearAllPoints()
  craft.next:SetPoint("LEFT", 10, 0)
  craft.start.showBox = canBatch and inEntry ~= nil and batchOn and not finished
  craft.start:SetLabel(craft.start.showBox and "Show box »" or (canBatch and inEntry and not batchOn) and "Start batch »" or "Start »")
  local showAdd = canBatch and not inEntry
  craft.batchBtn:SetShown(showAdd)
  if showAdd then craft.next:SetPoint("RIGHT", craft.batchBtn, "LEFT", -8, 0)
  elseif row.known then craft.next:SetPoint("RIGHT", craft.start, "LEFT", -8, 0)
  else craft.next:SetPoint("RIGHT", craft.nextBox, "RIGHT", -10, 0) end

  -- how many can you make right now (crafting only uses what's in your bags)
  local canMake
  for _, m in ipairs(row.mats) do
    local n = math.floor((ns.GetItemCount(m.itemID) or 0) / m.qty)
    canMake = canMake and math.min(canMake, n) or n
  end
  craft.canMake:SetText("can make now: " .. (canMake or 0))

  local upTo = ns.Engine.ProfitableUpTo(row, ladders)
  craft.upTo.n = upTo
  if upTo == nil then craft.upTo:SetLabel("Profitable: no limit est.")
  elseif upTo == 0 then craft.upTo:SetLabel("|cffeb6161Not profitable|r")
  else craft.upTo:SetLabel("Profitable up to " .. upTo) end

  UI.UpdateCraftButtons(row, canMake or 0)
  UI.UpdatePatternButton(row)
  craft.start:SetShown(row.known and not showAdd and true or false)

  local p = ns.AH.purchase
  -- buying the recipe itself belongs to the pattern button only (it showed "Confirm" twice)
  if p and row.learn and row.learn.itemID == p.itemID then p = nil end
  local matY = 0
  for i, m in ipairs(craft.mats) do
    local mat = plan.mats[i]
    if mat then
      m.data = mat
      m.icon:SetTexture(ns.GetItemIcon(mat.itemID))
      m.name:SetText(ItemName(mat.itemID))
      -- have / need: bags only (crafting can't use the bank); green when you have enough
      local enough = mat.bags >= mat.need
      m.need:SetText((enough and "|cff66d17a" or "") .. mat.bags .. " / " .. mat.need .. (enough and "|r" or ""))
      local priceText = mat.avg and Money(mat.avg) or (mat.unit and Money(mat.unit) or "?")
      m.price:SetText(priceText)
      -- estimates (last scan) in grey, live listings in white
      m.price:SetTextColor(unpack((mat.live and not mat.estLive) and C.text or C.dim))
      if mat.vendor then m.price:SetTextColor(0.55, 0.75, 1) end
      -- second line: only what applies
      local bits = {}
      if mat.have > mat.bags then bits[#bits + 1] = "|cff8cbfff+" .. (mat.have - mat.bags) .. " in your bank|r" end
      if mat.alts > 0 then bits[#bits + 1] = "|cffe2b54a+" .. mat.alts .. " on other characters|r" end
      if mat.vendor and mat.short > 0 then bits[#bits + 1] = "|cff8cbfffVendor" .. ((mat.types and mat.types[1]) and (" · " .. mat.types[1]) or "") .. "|r" end
      -- cheaper another way? (the other essence split/combined, or disenchanting greens)
      mat.alt = nil
      if mat.short > 0 and not mat.vendor and not mat.make then
        local src = ns.Enchant.BestSource(mat.itemID, mat.short)
        local best = src.best
        if best and best.kind ~= "buy" then
          local direct
          for _, o in ipairs(src.options) do if o.kind == "buy" then direct = o end end
          mat.alt = best
          bits[#bits + 1] = "|cff66d17aCheaper:|r " .. UI.MatSourceText(best, mat.itemID)
            .. (direct and (" — saves " .. Money(direct.total - best.total)) or "")
          if ns.AH.IsOpen() then local ids = {}; UI.SourceIDs(src, ids); ns.AH.Search(ids) end
        end
      end
      if mat.dual and mat.short > 0 then
        local t = mat.makeSecs and ("takes ≈ " .. (mat.makeSecs >= 90 and (math.floor(mat.makeSecs / 60 + 0.5) .. " min") or (math.ceil(mat.makeSecs) .. " sec")))
          or ("Make: " .. mat.makeCrafts .. " crafts")
        local d = mat.makeSaves or 0
        if math.abs(d) < math.max(100, 0.02 * (mat.buyUnit or 0) * mat.short) then t = "|cff9a9da4Same price either way|r · buying saves the time (" .. t .. ")"
        elseif d >= 0 then t = "|cff66d17aMaking is cheaper|r by " .. ns.FormatMoney(d) .. " · " .. t
        else t = "|cfff5cc55Buying is cheaper|r by " .. ns.FormatMoney(-d) .. " · " .. t end
        bits[#bits + 1] = t
      end
      local rowH = 13 + math.max(17, m.name:GetStringHeight() or 17)
      if #bits > 0 then
        m.note:SetText(table.concat(bits, " · ")); m.note:Show()
        rowH = rowH + 5 + math.max(15, m.note:GetStringHeight() or 15)
      else
        m.note:Hide()
      end
      rowH = math.max(UI.bottom and 40 or 46, rowH + 10) -- (the bottom box: four of them fit)
      m:SetHeight(rowH)
      m:ClearAllPoints(); m:SetPoint("TOPLEFT", 0, -matY)
      matY = matY + rowH + (UI.bottom and 3 or 5)
      local tint = ({ have = C.row, bank = { 0.12, 0.16, 0.24, 1 }, make = { 0.14, 0.20, 0.16, 1 }, vendor = { 0.12, 0.16, 0.24, 1 }, green = { 0.14, 0.22, 0.16, 1 }, yellow = { 0.25, 0.22, 0.12, 1 }, red = { 0.27, 0.13, 0.13, 1 } })[mat.state] or C.row
      m:SetBackdropColor(unpack(tint))
      -- buttons: one wide button, or [Buy][Make] for mats you can do either way
      local dual = mat.dual and mat.short > 0 and not (mat.fromBank > 0 and ns.Inventory.bankOpen)
      m.make2:SetShown(dual)
      m.buy:SetWidth(dual and 44 or 88)
      m.buy:ClearAllPoints(); m.buy:SetPoint("TOPRIGHT", dual and -54 or -6, -7)
      if dual then
        m.make2:SetTint(mat.make and C.accent or nil)
        m.make2.label:SetTextColor(unpack(mat.make and C.text or C.dim))
        m.buy:SetTint((not mat.make) and C.accent or nil)
      else
        m.buy:SetTint(nil)
      end
      if dual and mat.make then
        m.buy:SetLabel("|cff9a9da4Buy|r"); m.buy:Enable() -- picks Buy
      elseif mat.fromBank > 0 and ns.Inventory.bankOpen then
        m.buy:SetLabel("|cff8cbfffTake " .. mat.fromBank .. "|r"); m.buy:Enable()
      elseif mat.short <= 0 and mat.fromBank > 0 then
        m.buy:SetLabel("|cff8cbfffBank|r"); m.buy:Disable()
      elseif mat.short <= 0 and (mat.fromMail or 0) > 0 then
        m.buy:SetLabel("|cfff5cc55In mailbox|r"); m.buy:Disable() -- bought: take it out of the mailbox
      elseif mat.short <= 0 then
        m.buy:SetLabel("|TInterface\\RaidFrame\\ReadyCheck-Ready:14|t"); m.buy:Disable() -- you have enough
      elseif mat.make then
        m.buy:SetLabel("|cff66d17aMake|r"); m.buy:Enable()
      elseif dual and not ns.AH.IsOpen() then
        m.buy:SetLabel("Buy"); m.buy:Enable() -- adds it to the shopping list
      elseif mat.vendor then
        if mat.atMerchant then m.buy:SetLabel("Buy"); m.buy:Enable()
        else m.buy:SetLabel("|cff8cbfffVendor|r"); m.buy:Disable() end
      elseif not ns.AH.IsOpen() then
        m.buy:SetLabel("|cff8a8d94At the AH|r"); m.buy:Disable() -- lights up when the auction house opens
      elseif mat.alt and p and p.itemID == mat.alt.itemID then
        if p.stage == "confirm" then m.buy:SetLabel(p.moved and "|cffeb6161Confirm|r" or "Confirm"); m.buy:Enable()
        else m.buy:SetLabel("…"); m.buy:Disable() end
      elseif mat.alt and not p then
        m.buy:SetLabel("|cff66d17a" .. (mat.alt.kind == "de" and "Green" or (ItemName(mat.alt.itemID):match("^(%S+)") or "Buy")) .. "|r"); m.buy:Enable() -- the cheaper way
      elseif p and p.itemID == mat.itemID then
        if p.stage == "quoting" then m.buy:SetLabel("…"); m.buy:Disable()
        elseif p.stage == "confirm" then m.buy:SetLabel(p.moved and "|cffeb6161Confirm|r" or "Confirm"); m.buy:Enable()
        else m.buy:SetLabel("…"); m.buy:Disable() end
      elseif not mat.live then
        m.buy:SetLabel("…"); m.buy:Disable()
      elseif mat.notEnough and (mat.available or 0) == 0 then
        m.buy:SetLabel("None"); m.buy:Disable()
      else
        m.buy:SetLabel("Buy"); m.buy:Enable()
      end
      m:Show()
    else
      m.data = nil
      m:Hide()
    end
  end

  -- the whole bill at a glance: AH + vendor mats together, split underneath
  craft.fillCost:SetText("To buy:  |cffffffff" .. Money(plan.fillCost + plan.vendorCost) .. "|r")
  local costSub = {}
  if plan.vendorCost > 0 then
    costSub[#costSub + 1] = "|cff8cbfffincl. " .. ns.FormatMoney(plan.vendorCost, true) .. " vendor mats|r"
  end
  if plan.estimated then costSub[#costSub + 1] = "estimate" end
  craft.fillSub:SetText(table.concat(costSub, " · "))
  craft.fillCost:ClearAllPoints()
  craft.fillCost:SetPoint(#costSub > 0 and "BOTTOMLEFT" or "LEFT", craft.fill, "LEFT", -(CW - 32 - 196), #costSub > 0 and 1 or 0)
  craft.fillCost:SetPoint("RIGHT", craft.fill, "LEFT", -10, 0)
  -- vendor mats still needed (shown on the status line whatever else is going on)
  local vendorNote, merchantMats = {}, {}
  for _, mat in ipairs(plan.mats) do
    if mat.vendor and mat.short > 0 then
      vendorNote[#vendorNote + 1] = mat.short .. " " .. ItemName(mat.itemID)
      if mat.atMerchant then merchantMats[#merchantMats + 1] = mat end
    end
  end
  local vendorLine = #vendorNote > 0 and ("|cff8cbfffVendor:|r |cffe6e6e6" .. table.concat(vendorNote, ", ") .. "|r") or ""
  local bankNote = {}
  for _, mat in ipairs(plan.mats) do
    if mat.fromBank > 0 then bankNote[#bankNote + 1] = mat.fromBank .. " " .. ItemName(mat.itemID) end
  end
  if #bankNote > 0 then vendorLine = vendorLine .. (vendorLine ~= "" and "\n" or "") .. "|cff8cbfffFrom your bank:|r |cffe6e6e6" .. table.concat(bankNote, ", ") .. "|r" end
  -- fill button + status line
  local status = ""
  local bankMats = 0
  for _, mat in ipairs(plan.mats) do if mat.fromBank > 0 then bankMats = bankMats + 1 end end
  if bankMats > 0 and ns.Inventory.bankOpen and not p then
    craft.fill:SetLabel("Take mats from bank")
    status = "Your bank is open — one click takes exactly what this batch needs."
  elseif #merchantMats > 0 and not p then
    local cost = 0
    for _, mat in ipairs(merchantMats) do cost = cost + (mat.buyCost or 0) end
    craft.fill:SetLabel("Buy vendor mats  " .. Money(cost))
    status = "This merchant sells " .. #merchantMats .. " of your mats. One click buys exactly what you're short."
  elseif not ns.AH.IsOpen() then
    craft.fill:SetLabel("|cff8a8d94Buy at the auction house|r")
    status = "Open the auction house: the Buy buttons light up with live prices."
  elseif p then
    local name = ItemName(p.itemID)
    if p.stage == "quoting" then
      craft.fill:SetLabel("Getting quote…")
      status = "Asking the auction house for a price on " .. p.qty .. " " .. name .. "…"
    elseif p.stage == "confirm" then
      craft.fill:SetLabel((p.moved and "|cffeb6161" or "") .. "Confirm " .. Money(p.total) .. (p.moved and "|r" or ""))
      status = string.format("%d %s for %s (%s each).", p.qty, name, Money(p.total), Money(p.unit))
      if p.moved then status = "|cffeb6161Price moved since the search: now " .. Money(p.total) .. ". Confirm, or right-click to cancel.|r" end
    else
      craft.fill:SetLabel("Buying…")
      status = "Buying " .. name .. "…"
    end
  else
    local nextMat = UI.NextToBuy(plan)
    if nextMat then
      craft.fill:SetLabel("Buy " .. nextMat.short .. "× " .. ItemName(nextMat.itemID))
      status = plan.profit and plan.profit <= 0 and "|cffeb6161At these listings this batch loses money.|r" or "Click to get a quote, then click again to confirm."
    else
      local waiting = false
      for _, mat in ipairs(plan.mats) do if mat.short > 0 and not mat.live and not mat.vendor and not mat.make then waiting = true end end
      craft.fill:SetLabel(waiting and "Reading listings…" or (#vendorNote > 0 and "Rest is from a vendor" or "All filled"))
      status = waiting and "Searching the auction house for your mats…" or (#vendorNote > 0 and "Nothing left to buy here." or "You have everything for this batch.")
    end
  end
  if UI.crafting and UI.crafting.spellID == row.spellID then
    status = "|cffe2b54aCrafting… " .. UI.crafting.left .. " left.|r"
  end
  craft.status:SetText(status .. ((status ~= "" and vendorLine ~= "") and "\n" or "") .. vendorLine)
  -- materials list: room for its rows, and it stops above the How to get it box
  craft.matContent:SetHeight(math.max(1, matY))
  if UI.bottom then UI.LayoutCraftBox(row, matY) else UI.LayoutCraftBottom() end
  -- a new recipe starts at the top of its materials; the same recipe keeps your scroll, but never
  -- past the end (a shorter list used to leave the view scrolled past every row: blank box)
  if craft.matSpell ~= row.spellID then
    craft.matSpell = row.spellID
    craft.matScroll:SetVerticalScroll(0)
  else
    local view = craft.matScroll:GetHeight() or 0
    local max = math.max(0, matY - view)
    if (craft.matScroll:GetVerticalScroll() or 0) > max then craft.matScroll:SetVerticalScroll(max) end
  end
end

-- bottom of the recipe panel, stacked upward so nothing overlaps:
-- status lines · to-buy + main button · craft / pattern row · how to get it · (materials end here)
function UI.LayoutCraftBottom()
  local st = craft.status:GetText() or ""
  local sh = st ~= "" and math.max(15, craft.status:GetStringHeight() or 15) or 0
  local fillY = 14 + (sh > 0 and (sh + 12) or 0)
  craft.fill:ClearAllPoints(); craft.fill:SetPoint("BOTTOMRIGHT", -16, fillY)
  local rowY = fillY + 32 + 12
  for _, d in ipairs(craft.craftDock) do d[4] = rowY end
  if not InCombatLockdown() then
    for _, d in ipairs(craft.craftDock) do
      if d[1]:GetParent() == craft then d[1]:ClearAllPoints(); d[1]:SetPoint(d[2], craft, d[2], d[3], d[4]) end
    end
  end
  craft.stop:ClearAllPoints(); craft.stop:SetPoint("BOTTOMLEFT", 288, rowY)
  craft.buyPattern:ClearAllPoints(); craft.buyPattern:SetPoint("BOTTOMLEFT", 16, rowY)
  craft.waypoint:ClearAllPoints(); craft.waypoint:SetPoint("BOTTOMRIGHT", -16, rowY)
  craft.bookHint:ClearAllPoints(); craft.bookHint:SetPoint("BOTTOMLEFT", 16, rowY + 9)
  craft.combat:ClearAllPoints(); craft.combat:SetPoint("BOTTOMLEFT", 16, rowY + 9)
  local bottom = rowY + 32 + 12
  craft.howto:ClearAllPoints()
  craft.howto:SetPoint("BOTTOMLEFT", 16, bottom); craft.howto:SetPoint("BOTTOMRIGHT", -16, bottom)
  if craft.howtoHead:IsShown() then bottom = bottom + (craft.howto:GetStringHeight() or 0) + 26 end
  craft.matScroll:SetPoint("BOTTOMRIGHT", -16, bottom)
end

-- ---------------------------------------------------------------- crafting from the panel

function UI.UpdateCraftButtons(row, canMake)
  local one, all = craft.craftOne, craft.craftAll
  craft.bookHint:SetShown(row.known and UI.docked and ns.Professions.openLine == row.line)
  if InCombatLockdown() then return end -- secure buttons can't change in combat
  local prof = ns.Professions.Get(row.line)
  local function Set(b, mode, label, count, enabled)
    b.mode, b.count = mode, count
    b.label:SetText(label)
    b.label:SetTextColor(unpack(enabled and C.text or C.dim))
    if mode == "open" then
      b:SetAttribute("type", "spell")
      b:SetAttribute("spell", ns.Professions.SpellName(row.line))
    elseif mode == "craft" then
      ns.CraftSecure(b) -- leaves cat / bear / travel form (Ghost Wolf) first: Forever doesn't (Moe, 2026-11-27)
    else
      b:SetAttribute("type", nil)
    end
    if enabled then b:Enable() else b:Disable() end
  end
  if not row.known or UI.docked then
    one:Hide(); all:Hide() -- unknown: Buy pattern takes this spot; docked: you craft in the book
  elseif not ns.Professions.CanCraft(row.line) then
    one:Show()
    Set(one, "open", "Open " .. (prof and prof.name or "profession") .. " to craft", 0, true)
    one:SetWidth(246)
    all:Hide()
  else
    one:Show()
    one:SetWidth(96)
    local n = math.min(state.qty, canMake)
    Set(one, "craft", "Craft", 1, canMake > 0)
    Set(all, "craft", "Craft " .. n .. (n < state.qty and (" of " .. state.qty) or ""), n, n > 0)
    all:Show()
  end
  local crafting = UI.crafting and UI.crafting.spellID == row.spellID
  craft.stop:SetShown(crafting and C_TradeSkillUI.StopRecipeRepeat ~= nil)
end

-- one button to get a recipe you don't know: shows the AH price, buys the pattern (Buy › Confirm)
function UI.UpdatePatternButton(row)
  local b, learn = craft.buyPattern, row.learn
  -- "How to get it" box + waypoint, for recipes you don't know
  if row.known or not learn then
    craft.howto:SetText(""); craft.howtoHead:Hide(); craft.waypoint:Hide()
  else
    local lines = {}
    for i, l in ipairs(UI.HowToGet(learn, 2)) do
      if i > 6 then break end
      local c = l[3]
      local text = l[1] .. ((l[2] and l[2] ~= "") and ("  |cffa0a0a0" .. l[2] .. "|r") or "")
      if c then text = string.format("|cff%02x%02x%02x%s|r", c[1] * 255, c[2] * 255, c[3] * 255, text) end
      lines[#lines + 1] = text
    end
    craft.howto:SetText(table.concat(lines, "\n"))
    craft.howtoHead:Show()
    local name, map, x, y, zone = UI.WaypointFor(learn)
    craft.waypoint.target = name and { name, map, x, y, zone } or nil
    craft.waypoint:SetShown(name ~= nil)
  end
  if row.known or not learn then b:Hide() return end
  b:Show()
  local function Off(text) b:SetLabel(text); b.label:SetTextColor(unpack(C.dim)); b:Disable() end
  b.label:SetTextColor(unpack(C.text))
  if learn.kind == "trainer" then return Off("Learn it at your trainer" .. (learn.price and (" — " .. Money(learn.price)) or "")) end
  if learn.kind ~= "pattern" or not learn.itemID then return Off(learn.kind == "quest" and "Quest reward — see above" or "Learn it first") end
  if not ns.AH.IsOpen() then
    return Off("Pattern on AH" .. (learn.ahPrice and (" ~" .. Money(learn.ahPrice)) or "") .. " — open the AH")
  end
  local p = ns.AH.purchase
  if p and p.itemID == learn.itemID then
    if p.stage == "confirm" then
      b:SetLabel((p.moved and "|cffeb6161" or "") .. "Confirm " .. Money(p.total) .. (p.moved and "|r" or "")); b:Enable()
    else Off("Buying…") end
    return
  end
  local ladder = ns.AH.ladders[learn.itemID]
  if not ladder then ns.AH.Search({ learn.itemID }); return Off("Checking the AH…") end
  local t = ladder.tiers[1]
  if not t then return Off("Pattern not on the AH right now") end
  b.price = ladder.kind == "item" and t.buyout or t.price
  b:SetLabel("Buy pattern  " .. Money(b.price))
  b:Enable()
end

-- said when the purchase went through, not when you clicked
ns.On("Purchased", function(itemID)
  if not itemID or itemID ~= UI.patternBuying then return end
  UI.patternBuying = nil
  ns.Print("Pattern bought — it goes to your mailbox. Learn it and the lists update.")
end)
function UI.BuyPatternClicked()
  local row = state.row
  local learn = row and row.learn
  if not (learn and learn.itemID) then return end
  local p = ns.AH.purchase
  if p and p.itemID == learn.itemID then
    if p.stage == "confirm" then UI.patternBuying = learn.itemID; ns.AH.Confirm() end
    return
  end
  if not p then ns.AH.StartBuy(learn.itemID, 1, craft.buyPattern.price) end
end

function UI.DoCraft(count)
  local row = state.row
  if not row then return end
  -- an enchant goes onto an item you pick once; each press enchants it again
  if ns.Enchant and ns.Enchant.EnchantSlot(row.spellID) then ns.Enchant.CastOn(row.spellID); UI.RefreshCraft(); return end
  if not ns.Professions.CanCraft(row.line) then
    ns.Print("Open " .. ((ns.Professions.Get(row.line) or {}).name or "the profession") .. " first, then click Craft.")
    UI.RefreshCraft()
    return
  end
  local ok, err = pcall(C_TradeSkillUI.CraftRecipe, row.spellID, count)
  if ok then
    UI.crafting = { spellID = row.spellID, left = count }
  else
    ns.Print("Couldn't start crafting: " .. tostring(err))
  end
  UI.RefreshCraft()
end

ns.RegisterEvent("UNIT_SPELLCAST_SUCCEEDED", function(_, unit, _, spellID)
  local c = UI.crafting
  if unit ~= "player" or not c or spellID ~= c.spellID then return end
  c.left = c.left - 1
  if state.row and state.row.spellID == spellID and state.qty > 1 then state.qty = state.qty - 1 end
  if c.left <= 0 then UI.crafting = nil end
  if craft and craft:IsShown() then UI.RefreshCraft() end
end)
local function StopCrafting()
  if UI.crafting then UI.crafting = nil; if craft and craft:IsShown() then UI.RefreshCraft() end end
end
ns.RegisterEvent("UPDATE_TRADESKILL_CAST_STOPPED", StopCrafting)
ns.RegisterEvent("TRADE_SKILL_CLOSE", StopCrafting)
ns.RegisterEvent("UNIT_SPELLCAST_INTERRUPTED", function(_, unit) if unit == "player" then StopCrafting() end end)

-- secure buttons may not be shown/hidden in combat: park them before combat starts, bring them back after
ns.RegisterEvent("PLAYER_REGEN_DISABLED", function()
  if not craft then return end
  for _, d in ipairs(craft.craftDock) do d[1]:Hide(); d[1]:ClearAllPoints(); d[1]:SetParent(UIParent) end
  craft.combat:Show()
end)
ns.RegisterEvent("PLAYER_REGEN_ENABLED", function()
  if not craft then return end
  for _, d in ipairs(craft.craftDock) do
    d[1]:SetParent(craft); d[1]:ClearAllPoints(); d[1]:SetPoint(d[2], craft, d[2], d[3], d[4]); d[1]:Show()
  end
  craft.combat:Hide()
  if craft:IsShown() then UI.RefreshCraft() end
end)

function UI.NextToBuy(plan)
  for _, mat in ipairs(plan.mats) do
    if mat.short > 0 and not mat.vendor and not mat.make and mat.live and (mat.available or 0) > 0 then return mat end
  end
end


-- open the recipe that makes a mat (for "Make"), sized to what you're short
function UI.OpenMakeRecipe(mat)
  local data = mat and mat.makeSpell and ns.RecipeData[mat.makeSpell]
  if not data then return end
  local yield = data.output and data.output.quantity or 1
  local line = data.skillLine
  UI.ShowRecipe(line, mat.makeSpell, math.max(1, math.ceil(mat.short / yield)))
  if ns.Professions.openLine == line and state.row then UI.JumpToRecipe(state.row) end
end

function UI.BuyClicked(mat, mouse)
  if not mat or not currentPlan then return end
  local p = ns.AH.purchase
  if mouse == "RightButton" then if p then ns.AH.Cancel() end return end
  if mat.fromBank > 0 and ns.Inventory.bankOpen then
    local got = ns.Inventory.TakeFromBank(mat.itemID, mat.fromBank)
    if got > 0 then ns.Print("Took " .. got .. " " .. ItemName(mat.itemID) .. " from the bank.") end
    return
  end
  if mat.dual and mat.make then
    -- they picked Buy: switch to buying (the AH lookup starts; click Buy again to purchase)
    ns.Engine.SetMatChoice(mat.itemID, "buy")
    if ns.AH.IsOpen() then ns.AH.Search({ mat.itemID }) end
    return
  end
  if mat.make then UI.OpenMakeRecipe(mat) return end
  if mat.vendor then
    if ns.Vendor.Buy(mat.itemID, mat.short) then ns.Print("Bought " .. mat.short .. " " .. ItemName(mat.itemID) .. ".") end
    return
  end
  if not ns.AH.IsOpen() then return end -- buying happens at the auction house
  if mat.alt then UI.BuySource(mat.alt) return end
  if p and p.itemID == mat.itemID and p.stage == "confirm" then ns.AH.Confirm(); return end
  if p then return end
  ns.AH.StartBuy(mat.itemID, mat.short, mat.buyCost)
end

function UI.FillClicked(mouse)
  if not currentPlan then return end
  local p = ns.AH.purchase
  if p and state.row and state.row.learn and state.row.learn.itemID == p.itemID then
    if mouse == "RightButton" then ns.AH.Cancel() end
    return -- the pattern purchase is the pattern button's job
  end
  if mouse == "RightButton" then if p then ns.AH.Cancel() end return end
  if not p and ns.Inventory.bankOpen then
    local took = {}
    for _, mat in ipairs(currentPlan.mats) do
      if mat.fromBank > 0 then
        local got = ns.Inventory.TakeFromBank(mat.itemID, mat.fromBank)
        if got > 0 then took[#took + 1] = got .. " " .. ItemName(mat.itemID) end
      end
    end
    if #took > 0 then ns.Print("Took " .. table.concat(took, ", ") .. " from the bank."); return end
  end
  if not p and ns.Vendor.open then
    local bought = {}
    for _, mat in ipairs(currentPlan.mats) do
      if mat.vendor and mat.short > 0 and mat.atMerchant and ns.Vendor.Buy(mat.itemID, mat.short) then
        bought[#bought + 1] = mat.short .. " " .. ItemName(mat.itemID)
      end
    end
    if #bought > 0 then ns.Print("Bought " .. table.concat(bought, ", ") .. "."); return end
  end
  if not ns.AH.IsOpen() then return end -- buying happens at the auction house
  if p then
    if p.stage == "confirm" then ns.AH.Confirm() end
    return
  end
  local mat = UI.NextToBuy(currentPlan)
  if mat then ns.AH.StartBuy(mat.itemID, mat.short, mat.buyCost) end
end

local function SearchMats()
  if not (state.row and ns.AH.IsOpen()) then return end
  local ids = {}
  for _, m in ipairs(state.row.mats) do
    if m.src ~= "vendor" and m.src ~= "make" then ids[#ids + 1] = m.itemID end -- vendor / make-it-yourself mats aren't searched
  end
  ns.AH.Search(ids)
end

function UI.ShowCraft()
  if Busy("open", UI.ShowCraft) then return end
  if not craft then BuildCraft() end
  UI.PlaceCraft()
  craft:Show()
  UI.RefreshCraft()
  SearchMats()
end

-- ---------------------------------------------------------------- first-time welcome
local welcome
function UI.ShowWelcome()
  if not main then return end
  if not welcome then
    welcome = CreateFrame("Frame", "MoeMoneyCraftsWelcome", main, "BackdropTemplate")
    welcome:SetSize(340, 268)
    welcome:SetPoint("CENTER", main, "CENTER", 0, 20)
    welcome:SetFrameStrata("DIALOG")
    welcome:EnableMouse(true)
    Paint(welcome, { 0.09, 0.10, 0.12, 0.99 }, C.accent)
    local t = Text(welcome, 15, C.accent)
    t:SetPoint("TOPLEFT", 16, -16)
    t:SetText("Welcome to Moe Money Crafts")
    local body = Text(welcome, 12, C.text)
    body:SetPoint("TOPLEFT", 16, -44)
    body:SetPoint("TOPRIGHT", -16, -44)
    body:SetWordWrap(true)
    body:SetJustifyV("TOP")
    body:SetSpacing(4)
    body:SetText(
      "Three quick steps so I can do the math:\n\n" ..
      "|cffe2b54a1.|r  Open each of your |cffffffffprofession windows|r once. I record the recipes you know and their colors.\n\n" ..
      "|cffe2b54a2.|r  At the auction house, run a |cfffffffffull scan|r in Auctionator. That's where prices come from.\n\n" ..
      "|cffe2b54a3.|r  Visit your |cfffffffftrainer|r once. Trainer recipes then show up in Recipes to get.\n\n" ..
      "|cff9a9da4Journalator tracks what actually sells as you go.|r")
    welcome.body = body
    local ok = Button(welcome, 110, 28, "Got it", 12)
    ok:SetPoint("BOTTOM", 0, 14)
    ok:SetTint(C.accent)
    ok:SetScript("OnClick", function() ns.db.welcomed = true; welcome:Hide() end)
    welcome.ok = ok
  end
  welcome:Show()
end

-- ---------------------------------------------------------------- open / close / live updates
-- ---------------------------------------------------------------- docking to the profession window
-- Opens on the LEFT of whichever profession window is showing (Naowh's or Blizzard's), so the
-- profession's own category list on the right stays clear. Closes with it.
UI.docked = false

local function DockTarget()
  local nf = _G.NaowhForever and _G.NaowhForever.Professions and _G.NaowhForever.Professions.State
  local f = nf and nf.frame
  if f and f.IsShown and f:IsShown() and f:GetAlpha() > 0 then return f end
  if _G.ProfessionsFrame and ProfessionsFrame:IsShown() and ProfessionsFrame:GetAlpha() > 0 then return ProfessionsFrame end
  if _G.TradeSkillFrame and TradeSkillFrame:IsShown() then return TradeSkillFrame end
end

function UI.BookWindow() return DockTarget() end

-- Opened from the batch block, the crafting window is there to craft: the list stays closed (UI.craftOnly) and a
-- "Show recipes" button hangs under the window's left corner. Opened any other way (K…), the list opens beside it.
local tab
function UI.PlaceRecipesTab()
  if not (tab and tab:IsShown()) then return end
  local target = DockTarget()
  local l, b = target and target:GetLeft(), target and target:GetBottom()
  if not (UI.craftOnly and l and b) then tab:Hide() return end
  local ts, s = target:GetEffectiveScale() or 1, tab:GetEffectiveScale() or 1
  tab:ClearAllPoints()
  -- by position, not anchored to the window; inside its bottom edge if there's no room under it
  tab:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", (l * ts) / s + 8, math.max((b * ts) / s - 2, 30))
end
function UI.ShowRecipesTab()
  if not tab then
    tab = Button(UIParent, 130, 28, "« Show recipes", 13)
    tab:SetFrameStrata("HIGH")
    tab:SetTint(C.accent)
    tab:SetScript("OnClick", function() UI.ShowRecipes() end)
    tab:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      GameTooltip:AddLine("Show recipes")
      GameTooltip:AddLine("Opens the Moe Money Crafts list: what pays, what gives skill-ups, and + Batch.", 1, 1, 1, true)
      GameTooltip:Show()
    end)
    tab:SetScript("OnLeave", function(self) self:SetBackdropBorderColor(unpack(C.accent)); GameTooltip:Hide() end)
    UI.recipesTab = tab
  end
  tab:SetScale(ns.Scale())
  tab:Show()
  UI.PlaceRecipesTab()
end
function UI.ShowRecipes()
  UI.craftOnly = nil
  if tab then tab:Hide() end
  UI.Dock()
end

-- craft panel: right of the list when floating; left of it when docked (or on top of it if
-- there isn't room on screen to the left)
-- beside the crafting window, by position: x (its left edge), top and height, in f's own units; + a key that says if it moved
local function BesideBook(f)
  local target = UI.dockTarget
  local l, t, b = target and target.GetLeft and target:GetLeft(), target and target.GetTop and target:GetTop(), target and target.GetBottom and target:GetBottom()
  if not (l and t and b) then return end
  local ts, ms = target:GetEffectiveScale() or 1, f:GetEffectiveScale() or 1
  -- a batch across the top of the screen: start under it, not on it (Moe, 2026-12-28)
  local block = ns.Tracker and ns.Tracker.BlockBottom and ns.Tracker.BlockBottom()
  if block and block < t * ts and block - 4 > b * ts + 200 * ms then t = (block - 4) / ts end
  return l * ts / ms - 6, t * ts / ms, math.max(200, (t - b) * ts / ms), string.format("%.1f %.1f %.1f %.3f", l * ts, t * ts, b * ts, ms)
end

function UI.PlaceCraft()
  if not craft then return end
  UI.CraftShape(UI.bottom)
  craft:ClearAllPoints()
  if UI.docked then
    -- one panel, two views: the recipe details replace the list in the same spot
    craft:SetPoint("TOPLEFT", main, "TOPLEFT", 0, 0)
    craft:SetPoint("BOTTOMRIGHT", main, "BOTTOMRIGHT", 0, 0)
    craft:SetFrameLevel(main:GetFrameLevel() + 20)
    craft.close:SetSize(64, 22)
    craft.close:SetLabel("« Back")
  else
    craft:SetSize(CW, H)
    craft:SetPoint("TOPLEFT", main, "TOPRIGHT", 4, 0)
    craft.close:SetSize(22, 22)
    craft.close:SetLabel("×")
  end
end

-- select the recipe in the profession book so you craft there with its own buttons.
-- Naowh's window: set its selection and redraw (its internals — wrapped, so if Naowh changes,
-- the book just doesn't jump). Blizzard's window: the official C_TradeSkillUI.OpenRecipe.
-- auto: called on its own (a timer after the window opens), not from your click. The game's OpenRecipe
-- is blocked then (ADDON_ACTION_BLOCKED), so only Naowh's window is moved; Blizzard's stays as it is.
function UI.JumpToRecipe(row, auto)
  if not (row and row.known and ns.Professions.openLine == row.line) then return false end
  local nf = _G.NaowhForever and _G.NaowhForever.Professions
  local st, win = nf and nf.State, nf and nf.Window
  if st and st.frame and st.frame:IsShown() and win and win.Render then
    local ok = pcall(function()
      st.selectedID, st.selectedUnlearned, st.planOpen = row.spellID, nil, nil
      win.Render()
    end)
    if ok then
      if auto and UI.ResetBookFollow then UI.ResetBookFollow() end -- (we picked it, not you: the list stays where it is)
      return true
    end
  end
  if C_TradeSkillUI.OpenRecipe and not auto then
    return (pcall(C_TradeSkillUI.OpenRecipe, row.spellID))
  end
  return false
end

-- Docked = placed beside the profession window by screen position, NOT anchored to it. The list holds
-- secure buttons (Craft, Practise); a frame that secure buttons are anchored to becomes protected, and
-- a protected window can't be closed by its own (add-on) X button in combat — Naowh's window had to be
-- closed with K. So: copy its position, and follow it when it moves (out of combat).
local function PlaceDocked()
  local target = UI.dockTarget
  if not (main and UI.docked and target) or InCombatLockdown() or UI.moving then return end
  if UI.bottom then
    -- its own spot at the bottom, centered (clear of the chat): it doesn't follow the crafting window
    local p, w, h = ns.db.boxPos, ScreenSize()
    local us, ms = UIParent:GetEffectiveScale() or 1, main:GetEffectiveScale() or 1
    local x, y = p and p.x or w * 0.5, p and p.y or h * 0.146
    local key = string.format("box %.1f %.1f %.3f", x * us, y * us, ms)
    if key ~= UI.dockKey then
      UI.dockKey = key
      main:ClearAllPoints()
      main:SetPoint("BOTTOM", UIParent, "BOTTOMLEFT", x * us / ms, y * us / ms)
      main:SetWidth(BOX.W); main:SetHeight(BOX.H)
    end
    return
  end
  local x, y, h, key = BesideBook(main)
  if not x or key == UI.dockKey then return end
  UI.dockKey = key
  main:ClearAllPoints()
  main:SetPoint("TOPRIGHT", UIParent, "BOTTOMLEFT", x, y)
  main:SetWidth(W); main:SetHeight(h) -- same height as the book
end
UI.PlaceDocked = PlaceDocked

-- the profession the game's window was last on. Every craft makes the game update its recipes: only a real switch there
-- moves our list, so you can look through another profession while a batch is being made (Moe, 2026-12-29)
local bookLine
local function FollowLine(line)
  if not line or line == bookLine then return false end
  bookLine = line
  if line == state.line then return false end
  state.line = line
  return true
end

function UI.Dock()
  if ns.db.dock == false then return end
  if Busy("dock", UI.Dock) then return end
  local target = DockTarget()
  if not target then return end
  -- (the box at the bottom isn't in the way of crafting: it opens either way. Enchanting's tabs use the tall list)
  if UI.craftOnly and (ns.db.box == false or ns.Professions.openLine == ns.Enchant.LINE) then UI.ShowRecipesTab() return end
  UI.craftOnly = nil
  if not main then BuildMain() end
  local wasShown = main:IsShown() and not UI.docked
  if not (UI.docked and main:IsShown()) then bookLine = nil end -- just opened: start on the profession it's on
  UI.docked = true
  UI.dockedAt = GetTime()
  if UI.ResetBookFollow then UI.ResetBookFollow() end
  UI.dockTarget = target
  UI.dockWasOpen = wasShown
  UI.dockKey = nil
  PlaceDocked()
  FollowLine(ns.Professions.openLine)
  UI.PlaceCraft()
  if not main:IsShown() then
    main:Show()
    ns.Prices.CatchUp(); ns.Sales.Invalidate(); ns.Engine.Invalidate()
  end
  UI.Refresh()
  if not ns.db.welcomed then UI.ShowWelcome() end
end

-- ---------------------------------------------------------------- follow the book
-- Pick a recipe in the profession window yourself (Naowh's or Blizzard's) and the docked panel
-- switches to it — the recipe panel with its quantity and Start, so you can craft that way too.
local lastBookSel
local function BookSelection()
  local nf = _G.NaowhForever and _G.NaowhForever.Professions
  local st = nf and nf.State
  if type(st) == "table" and type(st.frame) == "table" and st.frame.IsShown and st.frame:IsShown() then
    if st.selectedUnlearned then
      local r = st.selectedUnlearned
      return type(r) == "table" and (r.spell or r.spellID) or nil
    end
    return st.selectedID
  end
  local pf = _G.ProfessionsFrame
  local page = pf and pf.IsShown and pf:IsShown() and pf.CraftingPage
  local form = type(page) == "table" and page.SchematicForm
  if type(form) == "table" and type(form.GetRecipeInfo) == "function" then
    local ok, info = pcall(form.GetRecipeInfo, form)
    if ok and type(info) == "table" then return info.recipeID end
  end
end
UI.BookSelection = BookSelection
function UI.ResetBookFollow() lastBookSel = BookSelection() end
function UI.FollowBook()
  if not (UI.docked and main and main:IsShown()) then return end
  local sel = BookSelection()
  if not sel or sel == lastBookSel then return end
  lastBookSel = sel
  -- the book picks a recipe by itself while it opens: that's not you choosing one
  if UI.dockedAt and GetTime() - UI.dockedAt < 1.5 then return end
  if state.row and state.row.spellID == sel and craft and craft:IsShown() then return end
  local data = ns.RecipeData[sel]
  if not (data and ns.Thresholds[sel]) then return end
  local row = ns.Engine.Row(data.skillLine, sel, ns.Professions.Skill(data.skillLine) or 0)
  state.line = data.skillLine
  state.row = row
  state.qty = ns.DEFAULT_BATCH
  UI.ShowCraft()
end
local follow = CreateFrame("Frame")
follow:SetScript("OnUpdate", function(self, elapsed)
  self.t = (self.t or 0) + elapsed
  if self.t < 0.3 then return end
  self.t = 0
  if UI.docked then pcall(UI.FollowBook); pcall(PlaceDocked) end
  pcall(UI.PlaceRecipesTab)
end)

function UI.Undock()
  if Busy("dock", UI.Undock) then return end
  if UI.ForgetShrink then UI.ForgetShrink() end
  if not UI.docked then return end
  UI.docked = false
  UI.dockTarget = nil
  UI.dockKey = nil
  if main then
    local wasBox = UI.bottom
    UI.moving = nil
    UI.SetShape()
    main:ClearAllPoints()
    main:SetSize(W, H)
    local pos = ns.db.window
    if pos and pos.point then main:SetPoint(pos.point, UIParent, pos.relPoint, pos.x, pos.y)
    else main:SetPoint("CENTER", UIParent, "CENTER", -200, 40) end
    if UI.dockWasOpen then
      UI.PlaceCraft()
      if wasBox then UI.Refresh() end
    else main:Hide() end
  end
end

-- as soon as the window it goes beside is there and the game says which profession it is; Naowh's window (if any) takes
-- over a moment after the game's. Half a second at most, then beside whatever is open.
local dockTry = 0
local function DockSoon(check, before)
  dockTry = dockTry + 1
  local mine, tries = dockTry, 0
  local function Try()
    if mine ~= dockTry then return end
    tries = tries + 1
    local prof = _G.NaowhForever and _G.NaowhForever.Professions
    local target = DockTarget()
    local there = target and (not prof or (type(prof.State) == "table" and target == prof.State.frame))
    if tries < 10 and not (there and ns.Professions.ReadOpenLine()) then C_Timer.After(0.05, Try) return end
    if check and not check() then return end
    if before then before() end
    UI.Dock()
  end
  C_Timer.After(0.05, Try)
end
UI.DockSoon = DockSoon
ns.RegisterEvent("TRADE_SKILL_SHOW", function()
  DockSoon(nil, function()
    if ns.db.dock ~= false and not UI.docked and ns.Tracker and ns.Tracker.OpenedBook() then UI.craftOnly = true end
  end)
end)
-- another profession in the same window: its list at once, not when its recipes have been read
ns.RegisterEvent("TRADE_SKILL_DATA_SOURCE_CHANGED", function()
  if not UI.docked then return end
  if FollowLine(ns.Professions.ReadOpenLine()) then UI.Refresh() end
end)
-- the window is made ahead of time, hidden, a while after login: making it takes longer than filling it in
local function MakeAhead()
  if main then return end
  if InCombatLockdown() then C_Timer.After(5, MakeAhead) return end
  BuildMain()
  main:Hide()
end
ns.On("Init", function() C_Timer.After(4, MakeAhead) end)
ns.RegisterEvent("TRADE_SKILL_CLOSE", function()
  dockTry = dockTry + 1 -- (closed again before ours was up)
  UI.craftOnly = nil
  if tab then tab:Hide() end
  UI.Undock()
end)
ns.On("DataChanged", function(what)
  if what == "recipes" and UI.docked then FollowLine(ns.Professions.openLine) end -- switched profession while docked
end)
ns.On("DockToggle", function()
  ns.db.dock = (ns.db.dock == false)
  ns.Print("Docking to the profession window " .. (ns.db.dock and "on" or "off") .. ".")
  if not ns.db.dock then UI.Undock() end
end)

-- ---------------------------------------------------------------- Deals: a side panel on the auction house
-- Opens beside the auction house whenever you open it, closes with it. Flips / Cheap mats, what you can
-- afford, the live listings and a Buy button that only buys at the deal price.
local deals
local DW, DROWS = 420, 12
-- Find deals: what it's doing (finding) and what it found (found) — kept off the frame
local dstate = {}
UI.DealsState = function() return dstate end
local function BuildDeals()
  deals = CreateFrame("Frame", "MoeMoneyCraftsDeals", UIParent, "BackdropTemplate")
  deals:SetSize(DW, 640)
  deals:SetScale(ns.Scale())
  deals:SetFrameStrata("HIGH")
  deals:SetClampedToScreen(true)
  deals:SetMovable(true); deals:EnableMouse(true); deals:RegisterForDrag("LeftButton")
  deals:SetScript("OnDragStart", deals.StartMoving)
  deals:SetScript("OnDragStop", deals.StopMovingOrSizing)
  Paint(deals, C.bg, C.border)
  deals.title = Text(deals, 16, C.accent)
  deals.title:SetPoint("TOPLEFT", 14, -12)
  deals.title:SetText("Moe Money Crafts")
  local close = Button(deals, 24, 24, "×", 15)
  close:SetPoint("TOPRIGHT", -8, -8)
  close:SetScript("OnClick", function() deals:Hide() end)
  -- two scan buttons, side by side under the title:
  --   Check live    = fresh live listings for the deals already on the list (a few seconds)
  --   Full AH scan  = Auctionator's own full scan: new prices for everything, which finds new deals
  local half = (DW - 28 - 8) / 2
  deals.rescan = Button(deals, half, 26, "Check live", 12)
  deals.rescan:SetPoint("TOPLEFT", 14, -40)
  -- nothing runs on its own (it made the AH's own Post button flicker): the first click finds deals from
  -- your last scan, after that it checks the top of the list live — only when you click
  deals.rescan:SetScript("OnClick", function()
    if dstate.finding then UI.StopFind() else UI.FindDeals() end
  end)
  deals.rescan:HookScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    if dstate.finding then
      GameTooltip:AddLine("Stop")
      GameTooltip:AddLine("Stops waiting for item details and shows what it found with what's loaded so far.", 1, 1, 1, true)
    else
      GameTooltip:AddLine("Find deals")
      GameTooltip:AddLine("One pass over your last scan for Disenchant, Vendor and Patterns (Crates always shows what's in your bags). Then the lists stay put: nothing updates on its own, and nothing is searched on the auction house.", 1, 1, 1, true)
      GameTooltip:AddLine("Buy on a row looks up just that one item. For fresh prices run a Full AH scan — it finds deals by itself when it's done.", 0.6, 0.6, 0.6, true)
    end
    GameTooltip:Show()
  end)
  deals.rescan:HookScript("OnLeave", function() GameTooltip:Hide() end)
  deals.fullscan = Button(deals, half, 26, "Full AH scan", 12)
  deals.fullscan:SetPoint("TOPRIGHT", -14, -40)
  deals.fullscan:SetScript("OnClick", function()
    if UI.StartFullScan() then deals.autoFind, deals.autoFindAt = "waiting", GetTime() end
    UI.RefreshDeals()
  end)
  deals.fullscan:HookScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:AddLine("Full AH scan")
    GameTooltip:AddLine("Runs Auctionator's full scan: fresh prices for everything on the auction house. When it finishes, Find deals runs by itself (a full scan started from Auctionator doesn't do that).", 1, 1, 1, true)
    GameTooltip:AddLine("The game allows one every 15 minutes.", 0.6, 0.6, 0.6, true)
    GameTooltip:Show()
  end)
  deals.fullscan:HookScript("OnLeave", function() GameTooltip:Hide() end)
  -- keep the button labels current (scan running, minutes until the next full scan)
  local tick = 0
  deals:SetScript("OnUpdate", function(_, elapsed)
    tick = tick + elapsed
    if tick < 1 then return end
    tick = 0
    -- our own Full AH scan finished: find deals right away (a scan run from Auctionator itself doesn't do this)
    if deals.autoFind == "waiting" and UI.FullScanRunning() then deals.autoFind = "running" end
    if deals.autoFind == "waiting" and GetTime() - (deals.autoFindAt or 0) > 15 then deals.autoFind = nil end -- it never started
    if deals.autoFind == "running" and not UI.FullScanRunning() then
      deals.autoFind = nil
      UI.FindDeals()
    end
    -- Find deals waiting on item details: finish once they're in (or after DE_LOAD_WAIT), else show how many are left
    if dstate.finding then
      if ns.Engine.DeLoadLeft() == 0 or GetTime() - dstate.finding.at > ns.Engine.DE_LOAD_WAIT + 2 then UI.FinishFind()
      else UI.RefreshDeals() end
    end
    UI.DealButtons()
  end)
  deals.switch = CreateFrame("Frame", nil, deals)
  deals.switch:SetSize(DW - 28, 28); deals.switch:SetPoint("TOPLEFT", 14, -74)
  deals.switch.buttons = {}
  for i, opt in ipairs({ { "de", "Disenchant" }, { "vendor", "Vendor" }, { "pattern", "Patterns" }, { "crate", "Crates" } }) do
    local b = Button(deals.switch, (DW - 28) / 4, 28, opt[2], 12)
    b:SetPoint("LEFT", (i - 1) * (DW - 28) / 4, 0)
    b.key = opt[1]
    b:SetScript("OnClick", function(self) ns.db.dealSort = self.key; UI.RefreshDeals() end)
    deals.switch.buttons[i] = b
  end
  deals.note = Text(deals, 12, C.dim)
  deals.note:SetPoint("TOPLEFT", 14, -108); deals.note:SetPoint("TOPRIGHT", -14, -108)
  deals.note:SetWordWrap(true)
  deals.afford = CreateFrame("Button", nil, deals)
  deals.afford:SetHeight(18); deals.afford:SetPoint("TOPLEFT", 14, -140); deals.afford:SetPoint("TOPRIGHT", -14, -140)
  deals.afford.text = Text(deals.afford, 12, C.dim)
  deals.afford.text:SetPoint("LEFT")
  -- Disenchant: who disenchants for you, and how many items are still loading
  deals.afford:SetScript("OnClick", function() if ns.DEBox and ns.DEBox.Open() > 0 then ns.DEBox.Show() end end)
  deals.afford:SetScript("OnEnter", function(self)
    if ns.DEBox and ns.DEBox.Open() > 0 then
      GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
      GameTooltip:AddLine("Your Disenchant list")
      GameTooltip:AddLine("Keep buying — nothing switches. Close the auction house and the Disenchant box stays on screen: it takes these out of your mailbox and disenchants them one press at a time. Click to show it now.", 1, 1, 1, true)
      GameTooltip:Show()
      return
    end
    if not self.mats then return end
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:AddLine("If you bought the top " .. self.top .. " and disenchanted them")
    for _, m in ipairs(self.mats) do
      local p = ns.Prices.Get(m.id)
      GameTooltip:AddDoubleLine("≈ " .. math.floor(m.n + 0.5) .. " " .. ItemName(m.id), p and p.usualListed and ("usually ~" .. math.floor(p.usualListed + 0.5) .. " listed") or "", 1, 1, 1, 0.7, 0.7, 0.7)
    end
    GameTooltip:AddLine("Selling far more than usually sits on the AH pushes the price down — buy what the market can take.", 0.6, 0.6, 0.6, true)
    GameTooltip:Show()
  end)
  deals.afford:SetScript("OnLeave", function() GameTooltip:Hide() end)
  deals.scroll = CreateFrame("ScrollFrame", nil, deals)
  deals.scroll:SetPoint("TOPLEFT", 14, -164); deals.scroll:SetPoint("BOTTOMRIGHT", -14, 14)
  deals.content = CreateFrame("Frame", nil, deals.scroll)
  deals.content:SetSize(DW - 28, ns.TOP_N * 50)
  deals.scroll:SetScrollChild(deals.content)
  deals.scroll:EnableMouseWheel(true)
  deals.scroll:SetScript("OnMouseWheel", function(self, delta)
    local max = math.max(0, deals.content:GetHeight() - self:GetHeight())
    self:SetVerticalScroll(ns.Clamp(self:GetVerticalScroll() - delta * 100, 0, max))
  end)
  deals.rows = {}
  for i = 1, ns.TOP_N do
    local r = CreateFrame("Button", nil, deals.content, "BackdropTemplate")
    r:SetSize(DW - 28, 46)
    r:SetPoint("TOPLEFT", 0, -(i - 1) * 50)
    Paint(r, C.row, C.row)
    r.icon = r:CreateTexture(nil, "ARTWORK")
    r.icon:SetSize(32, 32); r.icon:SetPoint("LEFT", 7, 0)
    r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    r.name = Text(r, 14, C.text)
    r.name:SetPoint("TOPLEFT", r.icon, "TOPRIGHT", 10, 1); r.name:SetPoint("RIGHT", r, "RIGHT", -104, 0)
    r.sub = Text(r, 12, C.dim)
    r.sub:SetPoint("BOTTOMLEFT", r.icon, "BOTTOMRIGHT", 10, -1); r.sub:SetPoint("RIGHT", r, "RIGHT", -104, 0)
    r.profit = Text(r, 14, C.good, "RIGHT"); r.profit:SetPoint("TOPRIGHT", -10, -7)
    r.bracket = Text(r, 12, C.dim, "RIGHT"); r.bracket:SetPoint("BOTTOMRIGHT", -10, 7)
    r.learnBtn = Button(r, 92, 28, "", 12); r.learnBtn:Hide()
    r.dealBtn = Button(r, 92, 28, "Buy", 12)
    r.dealBtn:SetPoint("RIGHT", -9, 0)
    r.dealBtn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    r.dealBtn:SetScript("OnClick", function(_, mouse)
      if mouse == "RightButton" then if ns.AH.purchase then ns.AH.Cancel() end return end
      if r.data and r.data.vflip then UI.OpenVendorFlip(r.data) return end
      if r.data and r.data.kind == "de" and ns.DEBox then ns.DEBox.pending[r.data.itemID] = r.data end
      if r.data and r.data.crate then UI.CrateBuyClicked(r.data) return end
      UI.DealBuyClicked(r.data)
    end)
    r.dealBtn:HookScript("OnEnter", function(self)
      local dd = r.data
      if not dd then return end
      if dd.vflip then UI.VendorFlipTooltip(self, dd) return end
      if dd.crate then UI.CrateTooltip(self, dd) return end
      GameTooltip:SetOwner(self, "ANCHOR_LEFT")
      GameTooltip:AddLine("Buy at " .. Money(dd.buy) .. " or less — never more")
      if dd.pattern then GameTooltip:AddLine("One per click (quote, then confirm) — up to 10% over your last scan's cheapest. Then right-click it in your bags to learn it.", 1, 1, 1, true) end
      if dd.kind == "de" then GameTooltip:AddLine("One per click (quote, then confirm). It goes on your Disenchant list — close the AH and the box takes you to the mailbox, then disenchants.", 1, 1, 1, true) end
      if self.n and self.n > 0 then GameTooltip:AddLine(self.n .. " listed at that price or less: " .. Money(self.cost) .. " in all.", 1, 1, 1, true) end
      GameTooltip:AddLine("Click for a quote, click again to confirm. Right-click cancels.", 0.6, 0.6, 0.6, true)
      GameTooltip:Show()
    end)
    r.dealBtn:HookScript("OnLeave", function() GameTooltip:Hide() end)
    r:SetScript("OnEnter", function(self)
      self:SetBackdropColor(unpack(C.rowHover))
      if self.data and self.data.vflip then UI.VendorFlipTooltip(self, self.data)
      elseif self.data and self.data.pattern then UI.PatternTooltip(self, self.data)
      elseif self.data and self.data.crate then UI.CrateTooltip(self, self.data)
      elseif self.data then UI.DeTooltip(self, self.data) end
    end)
    r:SetScript("OnLeave", function(self) self:SetBackdropColor(unpack(C.row)); GameTooltip:Hide() end)
    r:SetScript("OnClick", function(self)
      if self.data and self.data.vflip then UI.OpenVendorFlip(self.data)
      elseif self.data and self.data.crate then if self.data.best then UI.SearchAH(self.data.best.itemID) end
      elseif self.data then UI.SearchAH(self.data.itemID) end
    end)
    r:Hide()
    deals.rows[i] = r
  end
  deals.empty = Text(deals, 13, C.dim, "CENTER")
  deals.empty:SetPoint("TOP", 0, -200); deals.empty:SetWidth(DW - 60); deals.empty:SetWordWrap(true)
  deals:Hide()
end

-- Craft & vendor rows
local function FillVendorRow(r, f)
  r.data = f
  r.icon:SetTexture(ns.GetItemIcon(f.itemID))
  r.name:SetText(ItemName(f.itemID) .. (f.n and ("  |cffffffff×" .. f.n .. "|r") or "") .. "  |cff66d17a+" .. Money(f.total) .. "|r")
  r.name:SetTextColor(unpack(C.text))
  local mins = math.max(1, math.floor(f.secs / 60 + 0.5))
  r.sub:SetText("+" .. Money(f.each) .. " each · pays while " .. ItemName(f.mainID) .. " is " .. Money(f.breakEven) .. " or less" .. " · ~" .. mins .. " min"
    .. (f.skillUp and " · |cff66d17a+skill|r" or "") .. (f.live and "" or " · |cff9a9da4last scan|r"))
  r.profit:Hide(); r.bracket:Hide()
  r.dealBtn:SetLabel(f.n and ("|cff66d17aMake " .. f.n .. "|r") or "|cff8a8d94Check live|r")
  r.dealBtn:Enable()
  r.dealBtn:Show()
  r:Show()
end

-- open the recipe at the profitable quantity: Fill then buys exactly what that takes
function UI.OpenVendorFlip(f)
  local row = ns.Engine.Row(f.line, f.spellID, ns.Professions.Skill(f.line) or 0)
  if not f.n then
    -- not checked against live listings yet: read them now
    local ids = {}
    for _, m in ipairs(f.mats) do ids[#ids + 1] = m.itemID end
    if ns.AH.IsOpen() and #ids > 0 then ns.AH.Search(ids, true) end
  end
  UI.OpenRecipe(row, f.n or 1)
end

function UI.VendorFlipTooltip(owner, f)
  GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
  GameTooltip:AddLine(ItemName(f.itemID) .. " — craft & sell to a merchant")
  GameTooltip:AddDoubleLine("Merchant pays", Money(f.value) .. " each", 1, 1, 1, 1, 1, 1)
  GameTooltip:AddDoubleLine("First craft's mats", Money(f.firstCost), 1, 1, 1, 1, 1, 1)
  if f.n then
    GameTooltip:AddDoubleLine("Profitable now", f.n .. " crafts · +" .. Money(f.total), 1, 1, 1, 0.4, 0.82, 0.48)
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("Buying for " .. f.n .. " crafts:", 0.89, 0.71, 0.29)
    for _, m in ipairs(f.mats) do
      if m.bought > 0 then GameTooltip:AddDoubleLine(m.bought .. " " .. ItemName(m.itemID), Money(m.spent) .. "  (" .. Money(m.spent / m.bought) .. " each)", 1, 1, 1, 0.8, 0.8, 0.8) end
    end
    if f.fixed > 0 then GameTooltip:AddDoubleLine("Vendor mats", Money(f.fixed * f.n), 1, 1, 1, 0.8, 0.8, 0.8) end
    GameTooltip:AddLine("Stops where the next craft would earn under " .. math.floor(ns.Engine.VENDOR_MIN_MARGIN * 100) .. "% — buying deeper gets dearer.", 0.6, 0.6, 0.6, true)
  else
    GameTooltip:AddLine("From your last scan — at the auction house, click to read the live listings and get the real count.", 0.6, 0.6, 0.6, true)
  end
  GameTooltip:AddDoubleLine("Break-even", ItemName(f.mainID) .. " at " .. Money(f.breakEven), 1, 1, 1, 0.8, 0.8, 0.8)
  GameTooltip:AddDoubleLine("Time", "~" .. math.max(1, math.floor(f.secs / 60 + 0.5)) .. " min · " .. Money(f.perHour) .. "/hour", 1, 1, 1, 0.8, 0.8, 0.8)
  if f.skillUp then GameTooltip:AddLine("Still gives skill-ups, too.", 0.4, 0.82, 0.48) end
  GameTooltip:AddLine("Click: open the recipe at that quantity — Fill buys the mats, Start crafts.", 0.6, 0.6, 0.6, true)
  GameTooltip:Show()
end

-- what an item disenchants into, short: "dust 75% · essence 20% · shard 5%"
local function DeShort(de)
  local bits = {}
  for _, m in ipairs(de.mats) do
    if m.chance > 0 then
      local n = ItemName(m.id)
      local kind = n:find("Dust") and "dust" or n:find("Essence") and "essence" or n:find("Crystal") and "crystal" or "shard"
      bits[#bits + 1] = kind .. (m.chance < 1 and (" " .. math.floor(m.chance * 100 + 0.5) .. "%") or "")
    end
  end
  return table.concat(bits, " · ")
end
-- the live picture: how many are listed at or under the most you'd pay, the cheapest, and the profit there
function UI.DeLive(d)
  local ladder = ns.AH.ladders[d.itemID]
  if not ladder or (time() - (ladder.time or 0)) > 120 or not ladder.tiers then return nil end
  local n, cheapest = 0, nil
  for _, t in ipairs(ladder.tiers) do
    cheapest = cheapest and math.min(cheapest, t.price) or t.price
    if t.price <= d.maxBuy then n = n + t.qty end
  end
  return { n = n, cheapest = cheapest, profit = cheapest and (d.value - cheapest) or nil }
end
local function FillDeRow(r, d)
  r.data = d
  if d.close then
    r.icon:SetTexture(ns.GetItemIcon(d.itemID))
    r.name:SetText(ItemName(d.itemID))
    r.name:SetTextColor(unpack(C.dim))
    r.sub:SetText("|cff9a9da4not worth it · buy " .. ns.FormatMoney(d.price, true) .. " » worth " .. ns.FormatMoney(d.value, true) .. "|r")
    r.profit:SetText(SignedMoney(d.profit)); r.profit:SetTextColor(unpack(d.profit >= 0 and C.dim or C.bad))
    r.bracket:SetText("|cff9a9da4close · " .. math.floor(d.margin * 100 + 0.5) .. "%|r")
    r.profit:Show(); r.bracket:Show(); r.dealBtn:Hide()
    r:Show()
    return
  end
  r.icon:SetTexture(ns.GetItemIcon(d.itemID))
  r.name:SetText(ItemName(d.itemID))
  local q = d.de.quality
  local qc = q and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q]
  if qc then r.name:SetTextColor(qc.r, qc.g, qc.b) else r.name:SetTextColor(unpack(C.text)) end
  local L = ns.AH.IsOpen() and d.checked and UI.DeLive(d) -- live only for a row you clicked Buy on
  if L and L.n > 0 then
    r.sub:SetText("|cff66d17a" .. L.n .. " listed at up to " .. ns.FormatMoney(d.maxBuy, true) .. "|r · cheapest " .. ns.FormatMoney(L.cheapest, true) .. " · worth " .. ns.FormatMoney(d.value, true))
    r.profit:SetText(SignedMoney(L.profit)); r.profit:SetTextColor(unpack(L.profit >= 0 and C.good or C.bad))
    r.bracket:SetText("|cff66d17alive|r")
  elseif L then
    r.sub:SetText("|cffeb6161none that cheap now|r" .. (L.cheapest and (" · cheapest " .. ns.FormatMoney(L.cheapest, true)) or " · none listed"))
    r.profit:SetText(SignedMoney(d.profit)); r.profit:SetTextColor(unpack(C.dim))
    r.bracket:SetText("|cff9a9da4gone|r")
  else
    r.sub:SetText("buy " .. ns.FormatMoney(d.price, true) .. " » worth " .. ns.FormatMoney(d.value, true) .. " · " .. DeShort(d.de))
    r.profit:SetText(SignedMoney(d.profit)); r.profit:SetTextColor(unpack(C.good))
    r.bracket:SetText((d.de.flooded and "|cfff5cc55flooded|r · " or "") .. math.floor(d.margin * 100 + 0.5) .. "% · last scan")
  end
  r.profit:Show(); r.bracket:Show(); r.dealBtn:Hide()
  if ns.AH.IsOpen() then
    -- Buy: one listing per click, never above what still pays (quote, then confirm)
    local st = UI.DealState(d)
    local b = r.dealBtn
    b.n, b.cost = st.n, st.cost
    b:SetLabel(st.label == "Check" and "|cff8a8d94Check|r" or st.label)
    if st.enabled then b:Enable() else b:Disable() end
    b:Show()
    r.profit:Hide(); r.bracket:Hide()
    if not L then r.sub:SetText(r.sub:GetText() .. " · |cff66d17a" .. SignedMoney(d.profit) .. "|r") end
  end
  r:Show()
end
function UI.DeTooltip(owner, d)
  GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
  UI.SetItemQuiet(d.itemID, true)
  GameTooltip:AddLine(" ")
  GameTooltip:AddLine("Moe Money Crafts — disenchant", 0.89, 0.71, 0.29)
  GameTooltip:AddLine("Disenchants into (item level " .. (d.de.ilvl or "?") .. ") — mats at their usual low, after the 5% cut:", 1, 1, 1, true)
  for _, m in ipairs(d.de.mats) do
    if m.chance > 0 then
      local avg = m.avg == math.floor(m.avg) and tostring(m.avg) or string.format("%.1f", m.avg)
      local range = (m.min and m.max and m.min ~= m.max) and (m.min .. "–" .. m.max) or avg
      GameTooltip:AddDoubleLine("  " .. math.floor(m.chance * 100 + 0.5) .. "%  " .. range .. " " .. ItemName(m.id) .. (m.flooded and "  |cfff5cc55flooded|r" or ""),
        m.price and (Money(m.price) .. " each") or "?", 1, 1, 1, 0.8, 0.8, 0.8)
    end
  end
  GameTooltip:AddDoubleLine("Worth on average (after 5% cut)", Money(d.value), 1, 1, 1, 1, 1, 1)
  GameTooltip:AddDoubleLine("Cheapest on your last scan", Money(d.price), 1, 1, 1, 1, 1, 1)
  GameTooltip:AddDoubleLine("Profit each", SignedMoney(d.profit) .. string.format("  (%d%%)", math.floor(d.margin * 100 + 0.5)), 1, 1, 1, 0.4, 0.82, 0.48)
  if d.close then
    GameTooltip:AddLine("Not worth buying: a deal needs 20%+ and " .. ns.FormatMoney(ns.Engine.DE_MIN_PROFIT, true) .. "+ profit, and a batch of 10 that wins 90% of the time.", 0.92, 0.38, 0.38, true)
    GameTooltip:Show()
    return
  end
  GameTooltip:AddDoubleLine("Pays up to", Money(d.maxBuy) .. "  (20%, " .. ns.FormatMoney(ns.Engine.DE_MIN_PROFIT, true) .. ", a batch of 10 wins 90%)", 1, 1, 1, 0.8, 0.8, 0.8)
  if d.batchWin then GameTooltip:AddDoubleLine("A batch of 10 makes money", math.min(99, math.floor(d.batchWin * 100)) .. "% of the time", 1, 1, 1, 0.4, 0.82, 0.48) end
  -- how it plays out: a single one can come up short, the average is what a batch earns
  if d.lossChance and d.lossChance > 0.005 then
    GameTooltip:AddDoubleLine("One comes up short", math.floor(d.lossChance * 100 + 0.5) .. "% of the time", 1, 1, 1, 0.96, 0.8, 0.33)
    GameTooltip:AddLine("Buy several and the average evens it out — that's the profit above.", 0.6, 0.6, 0.6, true)
  else
    GameTooltip:AddDoubleLine("One comes up short", "never (every result pays)", 1, 1, 1, 0.4, 0.82, 0.48)
  end
  GameTooltip:AddDoubleLine("Still pays if mat prices drop", "up to " .. math.floor(d.profit / math.max(1, d.value) * 100) .. "%", 1, 1, 1, 0.8, 0.8, 0.8)
  if d.de.flooded then GameTooltip:AddLine("A mat it gives is flooded right now (twice the usual listed) — it may sell slower or lower.", 0.96, 0.8, 0.33, true) end
  local L = ns.AH.IsOpen() and d.checked and UI.DeLive(d)
  local ladder = L and ns.AH.ladders[d.itemID]
  if ladder then
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("Listed right now", 0.89, 0.71, 0.29)
    for i, t in ipairs(ladder.tiers) do
      if i > 6 then GameTooltip:AddLine("  …", 0.6, 0.6, 0.6) break end
      local ok = t.price <= d.maxBuy
      GameTooltip:AddDoubleLine((ok and "|cff66d17a" or "") .. Money(t.price) .. (ok and "  « pays|r" or ""), "×" .. t.qty, 1, 1, 1, 0.8, 0.8, 0.8)
    end
  end
  GameTooltip:AddLine(" ")
  if not d.de.can then GameTooltip:AddLine("None of your characters on this realm has Enchanting — you can't disenchant it.", 0.92, 0.38, 0.38, true) end
  GameTooltip:AddLine(d.de.quality == 2 and "Odds from the classic disenchant tables — they matched your own disenchants on Forever."
    or "Odds from the classic disenchant tables — not checked against Forever disenchants yet (estimate).", 0.6, 0.6, 0.6, true)
  GameTooltip:AddLine("Click: search it on the auction house.", 0.6, 0.6, 0.6, true)
  GameTooltip:Show()
end

-- Find deals: one pass over your last scan for all three tabs, then the results stay put (no live
-- updating — AH activity, posting and other add-ons never rebuild the list). While the game is still
-- sending item details it shows how many are left, with Stop.
local function MarkTabs(mode)
  local r = dstate.found
  local counts = r and { de = #r.de, vendor = #r.vendor, pattern = #r.pattern } or {}
  local nc = 0
  local okC, crates = pcall(ns.Engine.Crates)
  if okC then for _, c in ipairs(crates) do nc = nc + c.count end end
  counts.crate = nc
  local names = { de = "Disenchant", vendor = "Vendor", pattern = "Patterns", crate = "Crates" }
  for _, b in ipairs(deals.switch.buttons) do
    local on = b.key == mode
    local n = counts[b.key]
    b:SetLabel(names[b.key] .. ((n and n > 0) and (" |cff66d17a(" .. n .. ")|r") or ""))
    b:SetBackdropColor(unpack(on and C.rowHover or C.row))
    b:SetTint(on and C.accent or nil)
    b.label:SetTextColor(unpack(on and C.text or C.dim))
  end
end
local DEAL_MODES = { vendor = true, pattern = true, crate = true }
UI.VendorTabCount = function() if deals then MarkTabs(DEAL_MODES[ns.db.dealSort] and ns.db.dealSort or "de") end end
function UI.FindDeals()
  if not deals or dstate.finding then return end
  ns.Engine.InvalidateDeals()
  dstate.finding = { at = GetTime() }
  local de = ns.Engine.DisenchantDeals() -- asks the game for any item details it doesn't have yet
  if (de.waiting or 0) > 0 then UI.RefreshDeals() return end -- the 1-second tick finishes it
  UI.FinishFind()
end
function UI.StopFind() if deals and dstate.finding then UI.FinishFind(true) end end
function UI.FinishFind(stopped)
  if not deals then return end
  ns.Engine.InvalidateDeals()
  local de = ns.Engine.DisenchantDeals()
  local vendor = {}
  local okV, all = pcall(ns.Engine.VendorFlips)
  for i = 1, math.min(ns.TOP_N, okV and #all or 0) do all[i].vflip = true; vendor[i] = all[i] end
  local okP, pattern = pcall(ns.Engine.PatternDeals)
  dstate.found = { at = time(), scanAt = ns.Engine.ScanTime(), de = de, vendor = vendor, pattern = okP and pattern or {},
    partial = stopped or (de.waiting or 0) > 0 }
  dstate.finding = nil
  deals.started = true
  UI.RefreshDeals()
end
local function FoundLine(r)
  local when = date("%I:%M %p", r.at):gsub("^0", "")
  local scan = r.scanAt and ("from your scan " .. ns.FormatAgo(time() - r.scanAt)) or "no scan yet"
  return "Found at " .. when .. " · " .. scan .. (r.partial and "  |cfff5cc55· stopped early|r" or "")
end
UI.FoundLine = FoundLine

function UI.RefreshDeals()
  if not (deals and deals:IsShown()) then return end
  local mode = DEAL_MODES[ns.db.dealSort] and ns.db.dealSort or "de"
  UI.DealButtons()
  MarkTabs(mode)
  -- Crates works from your bags and your last scan: no Find deals needed
  if mode == "crate" then return UI.RefreshCrates() end
  local r = dstate.found
  if dstate.finding or not r then
    deals.list = {}
    for _, row in ipairs(deals.rows) do row.data = nil; row:Hide() end
    deals.content:SetHeight(1)
    deals.afford:Hide()
    if dstate.finding then
      local left = ns.Engine.DeLoadLeft()
      deals.note:SetText("|cffe2b54aFinding deals…|r going through your last scan for all three tabs.")
      deals.empty:SetText(left > 0 and ("Reading item details from the game — " .. left .. " left.\nClick Stop to use what's loaded so far.") or "Working it out…")
    else
      deals.note:SetText(mode == "vendor" and "Crafts that pay at a merchant — click Find deals when you're ready."
        or mode == "pattern" and "Patterns for your professions whose item turns a profit — click Find deals when you're ready."
        or "Gear worth more disenchanted than it costs — click Find deals when you're ready.")
      deals.empty:SetText("Nothing runs until you click |cffffffffFind deals|r —\nsell, post and search as usual.")
    end
    deals.empty:Show()
    return
  end
  if mode == "vendor" then return UI.RefreshVendorFlips() end
  if mode == "pattern" then return UI.RefreshPatterns() end
  local list = r.de
  deals.list = list
  deals.note:SetText("Gear on your last scan that disenchants into more than it costs — 20%+ and " .. ns.FormatMoney(ns.Engine.DE_MIN_PROFIT, true) .. "+ profit each. Most profit first; click a row to search it.")
  local skill = ns.Sales.EnchantingSkill()
  local info = FoundLine(r) .. (skill and ("  ·  |cff66d17aEnchanting " .. skill .. "|r") or "  ·  |cffeb6161No Enchanting on this realm|r")
  local mats, totals = {}, {}
  for i = 1, math.min(DROWS, #list) do
    for _, m in ipairs(list[i].de.mats) do
      if not totals[m.id] then totals[m.id] = { id = m.id, n = 0 }; mats[#mats + 1] = totals[m.id] end
      totals[m.id].n = totals[m.id].n + m.chance * m.avg
    end
  end
  table.sort(mats, function(x, y) return x.n > y.n end)
  deals.afford.mats, deals.afford.top = (#mats > 0) and mats or nil, math.min(DROWS, #list)
  deals.afford.text:SetText(info .. (#mats > 0 and "  ·  |cff8cbfffwhat it adds|r" or ""))
  local tot = ns.DEBox and ns.DEBox.Totals()
  if tot and tot.open > 0 then
    deals.afford.text:SetText("|cffe2b54aTo disenchant: " .. tot.open .. " bought · ≈ +" .. ns.FormatMoney(math.max(0, tot.value - tot.paid), true)
      .. " expected|r  ·  |cff8cbfffshow box »|r")
  end
  deals.afford:Show()
  local shown = list
  if #list == 0 and list.close and #list.close > 0 then shown = list.close end
  for i, row in ipairs(deals.rows) do
    if shown[i] then FillDeRow(row, shown[i]) else row.data = nil; row:Hide() end
  end
  deals.content:SetHeight(math.max(1, #shown * 50))
  if shown ~= list then
    deals.note:SetText("|cfff5cc55No deals on this scan|r — the nearest ones, not worth buying. Other enchanters keep gear at its disenchant value; deals show up as fresh cheap listings, so check after each scan.")
  end
  deals.empty:SetShown(#shown == 0)
  deals.empty:SetText("Nothing on your latest scan disenchants for 20%+ and " .. ns.FormatMoney(ns.Engine.DE_MIN_PROFIT, true) .. "+ profit.\nRun a Full AH scan for fresh prices.")
end
UI.DealsFrame = function() return deals end

-- Patterns tab: a pattern on your last scan for a recipe you don't know, whose item turns a profit
local function FillPatternRow(r, d)
  r.data = d
  r.icon:SetTexture(ns.GetItemIcon(d.itemID))
  r.name:SetText(ItemName(d.itemID))
  r.name:SetTextColor(unpack(d.now and C.text or C.dim))
  -- one short line that fits: the skill it needs, what one craft's mats cost, and the profit (the rest is in the tooltip)
  local tags = {}
  if d.spec and d.specOpen then tags[#tags + 1] = "|cffe2b54a" .. d.spec.short .. "|r" end
  if d.row.station then tags[#tags + 1] = "|cfff5cc55" .. d.row.station.name .. "|r" end
  local skillTxt = (d.need > d.skill and "|cfff5cc55" or "|cffffffff") .. "Skill " .. d.need .. "|r"
  local each = d.row.cost and d.row.cost / (d.row.yield or 1)
  r.sub:SetText(skillTxt .. " · mats " .. (each and ns.FormatMoney(each, true) or "?") .. " · |cff66d17a+" .. ns.FormatMoney(d.profit, true) .. "|r"
    .. (#tags > 0 and (" · " .. table.concat(tags, " · ")) or ""))
  r.profit:SetText(ns.FormatMoney(d.price, true)); r.profit:SetTextColor(unpack(C.text))
  r.bracket:SetText(d.now and "|cff66d17alearn now|r" or "|cff9a9da4later|r")
  r.profit:Show(); r.bracket:Show(); r.dealBtn:Hide()
  if ns.AH.IsOpen() then
    local b = r.dealBtn
    if d.owned then
      b.n, b.cost = 0, 0
      b:SetLabel("|cff9a9da4In bags|r"); b:Disable()
    else
      local st = UI.DealState(d)
      b.n, b.cost = st.n, st.cost
      b:SetLabel(st.label == "Check" and "|cff8a8d94Check|r" or st.label)
      if st.enabled then b:Enable() else b:Disable() end
    end
    b:Show()
    r.profit:Hide(); r.bracket:Hide()
    r.sub:SetText(r.sub:GetText() .. " · " .. ns.FormatMoney(d.price, true))
  end
  r:Show()
end
function UI.PatternTooltip(owner, d)
  GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
  UI.SetItemQuiet(d.itemID)
  GameTooltip:AddLine(" ")
  local good = d.profit >= 0
  GameTooltip:AddLine("Moe Money Crafts — pattern to buy", 0.89, 0.71, 0.29)
  ns.Tooltip.Headline(GameTooltip, d.profit, true)
  local made = d.row.itemID and ItemName(d.row.itemID) or (ns.Engine.RecipeName(d.row) or "?")
  GameTooltip:AddDoubleLine("Makes", made .. ((d.row.yield or 1) > 1 and (" ×" .. d.row.yield) or ""), 1, 1, 1, 1, 1, 1)
  GameTooltip:AddDoubleLine("Pattern, cheapest on your last scan", Money(d.price) .. (d.listed and ("  ×" .. d.listed) or ""), 1, 1, 1, 1, 1, 1)
  -- once you've learned it: what each craft takes, at today's prices (live listings if you just looked)
  GameTooltip:AddLine(" ")
  GameTooltip:AddLine("Each craft, once learned", 0.89, 0.71, 0.29)
  local anyLive = false
  for _, m in ipairs(d.row.mats or {}) do
    local live = ns.Engine.MatLive(m.itemID)
    anyLive = anyLive or live
    local src = m.src == "vendor" and "vendor" or m.src == "make" and "make" or (live and "live" or "scan")
    GameTooltip:AddDoubleLine("  " .. m.qty .. "× " .. ItemName(m.itemID),
      (m.unit and Money(m.unit * m.qty) or "?") .. "  |cff9a9da4" .. src .. "|r", 0.85, 0.85, 0.85, 1, 1, 1)
  end
  local each = d.row.cost and d.row.cost / (d.row.yield or 1)
  GameTooltip:AddDoubleLine("  Mats", each and ("-" .. Money(each)) or "?", 1, 1, 1, 0.92, 0.38, 0.38)
  if d.row.unitValue then GameTooltip:AddDoubleLine("  Sells for (after 5% cut)", Money(d.row.unitValue), 1, 1, 1, 1, 1, 1) end
  GameTooltip:AddDoubleLine("  Profit each craft", SignedMoney(d.profit), 1, 1, 1, good and 0.4 or 0.92, good and 0.82 or 0.38, good and 0.48 or 0.38)
  GameTooltip:AddDoubleLine("  Pays for the pattern after", d.payback .. (d.payback == 1 and " craft" or " crafts"), 1, 1, 1, 0.8, 0.8, 0.8)
  UI.StationLines(GameTooltip, d.row)
  GameTooltip:AddLine(" ")
  local s = d.sale
  if s and (s.sold + s.failed) > 0 then
    GameTooltip:AddDoubleLine("Your sales of it", s.sold .. " sold · " .. s.failed .. " expired", 1, 1, 1, 0.8, 0.8, 0.8)
  else
    GameTooltip:AddDoubleLine("Your sales of it", "none yet", 1, 1, 1, 0.6, 0.6, 0.6)
  end
  if d.need > d.skill then
    GameTooltip:AddLine("Needs " .. ns.Professions.Name(d.line) .. " " .. d.need .. " to learn — you're " .. d.skill .. ". Buy it now, learn it later.", 0.96, 0.8, 0.33, true)
  else
    GameTooltip:AddLine("You can learn it now (" .. ns.Professions.Name(d.line) .. " " .. d.skill .. ").", 0.4, 0.82, 0.48, true)
  end
  if d.spec and d.specOpen then GameTooltip:AddLine("Only " .. ns.A(d.spec.name) .. " can learn it — " .. UI.SpecNeeds(d.spec) .. ".", 0.96, 0.8, 0.33, true) end
  if d.owned then GameTooltip:AddLine("You already have one in your bags — right-click it to learn it.", 0.55, 0.75, 1, true) end
  UI.AddWhoKnows(GameTooltip, d.line, d.spellID)
  GameTooltip:AddLine("Click: search it on the auction house.", 0.6, 0.6, 0.6, true)
  GameTooltip:Show()
end
-- Crates tab: every Waylaid Crate in your bags, and the cheapest bundle to fill it
-- "have 5 · 10 in bank · 20 in mail · Moe Savage 30" — where what you already have is
local function CrateHave(o)
  local bits = {}
  if o.bags > 0 then bits[#bits + 1] = o.bags .. " in bags" end
  if o.bank > 0 then bits[#bits + 1] = "|cff8cbfff" .. o.bank .. " in bank|r" end
  if o.mail > 0 then bits[#bits + 1] = "|cfff5cc55" .. o.mail .. " in mail|r" end
  for i, a in ipairs(o.altList or {}) do
    if i > 2 then bits[#bits + 1] = "+" .. (#o.altList - 2) .. " more"; break end
    bits[#bits + 1] = "|cffe2b54a" .. a.name .. " " .. a.total .. "|r"
  end
  return table.concat(bits, " · ")
end
UI.CrateHave = CrateHave
local function FillCrateRow(r, c)
  r.data = c
  r.icon:SetTexture(ns.GetItemIcon(c.crateID))
  r.name:SetText((c.writ and "|cffe2b54aWrit:|r " or "") .. ItemName(c.crateID):gsub("^Waylaid Crate: ", ""):gsub("^Craftsman's Writ: ", "") .. (c.count > 1 and ("  |cffffffff×" .. c.count .. "|r") or "")
    .. ((c.inBank or 0) > 0 and ("  |cff8cbfff" .. c.inBank .. " in bank|r") or "")
    .. ((c.inMail or 0) > 0 and ("  |cfff5cc55" .. c.inMail .. " in mail|r") or ""))
  r.name:SetTextColor(unpack(C.text))
  local b = c.best
  if not b then r.sub:SetText("|cff9a9da4what goes in it isn't known|r")
  elseif b.short == 0 then
    -- enough already: say where it is when it isn't all in your bags
    r.sub:SetText("|cff66d17aYou have enough:|r " .. b.need .. " " .. ItemName(b.itemID)
      .. (b.bags < b.need and ("  (" .. CrateHave(b) .. ")") or ""))
  else
    r.sub:SetText("cheapest: " .. b.need .. " " .. ItemName(b.itemID) .. (b.have > 0 and ("  (" .. CrateHave(b) .. ")") or "")
      .. ((#c.options > 1) and ("  ·  " .. (#c.options - 1) .. " other " .. ((#c.options - 1) == 1 and "option" or "options")) or ""))
  end
  -- a writ's item you can craft: say what making it costs (and if that beats buying it)
  local mk = c.writ and c.make
  if mk and b and b.short > 0 and mk.cost and mk.known then
    local cheaper = not b.cost or mk.cost < b.cost
    r.sub:SetText(r.sub:GetText() .. "  ·  " .. (cheaper and "|cff66d17amake ≈ " or "|cff9a9da4make ≈ ") .. ns.FormatMoney(mk.cost, true) .. "|r")
  end
  r.profit:SetText(b and (b.cost == 0 and "|cff66d17afree|r" or b.cost and ns.FormatMoney(b.cost, true) or "?") or "")
  r.profit:SetTextColor(unpack(C.text))
  r.bracket:SetText(b and (b.live and "|cff66d17alive|r" or (b.short > 0 and "last scan" or "")) or "")
  r.profit:Show(); r.bracket:Show(); r.dealBtn:Hide()
  if ns.AH.IsOpen() and b and b.short > 0 then
    local p = ns.AH.purchase
    local btn = r.dealBtn
    btn.n, btn.cost = b.short, b.cost
    if p and p.itemID == b.itemID then
      btn:SetLabel(p.stage == "confirm" and ("OK " .. ns.FormatMoney(p.total or 0, true)) or "…")
      if p.stage == "confirm" then btn:Enable() else btn:Disable() end
    elseif b.live then btn:SetLabel("Buy " .. b.short); if p then btn:Disable() else btn:Enable() end
    else btn:SetLabel("|cff8a8d94Check|r"); if p then btn:Disable() else btn:Enable() end end
    btn:Show()
    r.profit:Hide(); r.bracket:Hide()
    r.sub:SetText(r.sub:GetText() .. "  ·  " .. (b.cost and ns.FormatMoney(b.cost, true) or "?"))
  end
  r:Show()
end
function UI.CrateBuyClicked(c)
  local AH, b = ns.AH, c.best
  if not (b and b.short > 0 and AH.IsOpen()) then return end
  local p = AH.purchase
  if p and p.itemID == b.itemID then if p.stage == "confirm" then AH.Confirm() end return end
  if p then return end
  if not b.live then AH.Search({ b.itemID }, true); return end -- read the live listings first, then Buy
  AH.StartBuy(b.itemID, b.short, b.cost)
end
function UI.CrateTooltip(owner, c)
  GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
  GameTooltip:AddLine(ItemName(c.crateID) .. (c.count > 1 and ("  ×" .. c.count) or ""))
  if c.writ then
    GameTooltip:AddLine("This writ asks for" .. (c.count > 1 and (" (for all " .. c.count .. ")") or "") .. ":", 1, 1, 1, true)
  else
    GameTooltip:AddLine("Fill it with any ONE of these" .. (c.count > 1 and (" (for all " .. c.count .. ")") or "") .. " — cheapest first:", 1, 1, 1, true)
  end
  for i, o in ipairs(c.options) do
    local cost = o.short == 0 and "|cff66d17ahave them|r" or (o.cost and ns.FormatMoney(o.cost, true) or (o.notEnough and "not enough listed" or "not on your scan"))
    GameTooltip:AddDoubleLine((i == 1 and "|cff66d17a» |r" or "   ") .. o.need .. " " .. ItemName(o.itemID),
      cost .. (o.short > 0 and o.cost and ("  |cff9a9da4" .. (o.live and "live" or "scan") .. "|r") or ""), 1, 1, 1, 0.8, 0.8, 0.8)
    if o.have > 0 then GameTooltip:AddLine("      you have " .. o.have .. ": " .. CrateHave(o), 0.8, 0.8, 0.8, true) end
  end
  local mk = c.writ and c.make
  if mk then
    local prof = ns.Professions.Name(mk.line) or "your profession"
    if mk.known then
      GameTooltip:AddLine("Or make it: mats ≈ " .. (mk.cost and ns.FormatMoney(mk.cost, true) or (mk.each and ns.FormatMoney(mk.each, true)) or "?")
        .. " — you know the recipe (" .. prof .. ").", 0.4, 0.82, 0.48, true)
    else
      GameTooltip:AddLine((ns.A(prof):gsub("^a", "A")) .. " recipe makes it" .. (mk.each and (" (mats ≈ " .. ns.FormatMoney(mk.each, true) .. " each)") or "") .. " — this character doesn't know it.", 0.6, 0.6, 0.6, true)
    end
  end
  if c.cratePrice and not c.writ then GameTooltip:AddLine("An empty crate sells for about " .. ns.FormatMoney(c.cratePrice, true) .. " on your last scan.", 0.6, 0.6, 0.6, true) end
  local b = c.best
  if b and b.bags < math.min(b.need, b.have) then
    local steps = {}
    if b.bank > 0 then steps[#steps + 1] = "take " .. b.bank .. " out of your bank" end
    if b.mail > 0 then steps[#steps + 1] = "collect " .. b.mail .. " from your mailbox" end
    for _, a in ipairs(b.altList or {}) do steps[#steps + 1] = "mail " .. a.total .. " over from " .. a.name end
    if #steps > 0 then GameTooltip:AddLine("Before turning it in: " .. table.concat(steps, ", ") .. ".", 0.55, 0.75, 1, true) end
  end
  GameTooltip:AddLine("What you already have — bags, bank, mailbox, other characters — counts as free. At the AH: Check reads the live price, then Buy N → OK to confirm. Click the row to search it.", 0.6, 0.6, 0.6, true)
  GameTooltip:Show()
end
function UI.RefreshCrates()
  local list = ns.Engine.Crates()
  deals.list = list
  deals.note:SetText("Waylaid Crates and Craftsman's Writs in your bags, and the cheapest way to fill each — any one bundle fills a crate; a writ wants one item (buy it, or make it). What you have counts as free.")
  deals.afford.mats = nil
  deals.afford:Hide()
  for i, r in ipairs(deals.rows) do
    if list[i] then FillCrateRow(r, list[i]) else r.data = nil; r:Hide() end
  end
  deals.content:SetHeight(math.max(1, #list * 50))
  deals.empty:SetShown(#list == 0)
  deals.empty:SetText(list.noData and "Crate contents come from Naowh Forever (QoL) — it isn't loaded." or "No Waylaid Crates or Craftsman's Writs in your bags.")
end

function UI.RefreshPatterns()
  local list = dstate.found.pattern
  deals.list = list
  deals.note:SetText("Patterns on your last scan for recipes you don't know yet, where the item turns a profit. Learnable now first, most profit each first; then ones that need more skill.")
  if (list.unscanned or 0) > 0 then
    deals.afford.text:SetText(FoundLine(dstate.found) .. "  ·  |cfff5cc55open each profession window once|r (" .. list.unscanned .. " not read yet)")
  else
    deals.afford.text:SetText(FoundLine(dstate.found))
  end
  deals.afford.mats = nil
  deals.afford:Show()
  for i, r in ipairs(deals.rows) do
    if list[i] then FillPatternRow(r, list[i]) else r.data = nil; r:Hide() end
  end
  deals.content:SetHeight(math.max(1, #list * 50))
  deals.empty:SetShown(#list == 0)
  deals.empty:SetText("No patterns on your last scan pay for your professions.\nRun a Full AH scan for fresh prices.")
end
function UI.RefreshVendorFlips()
  local list = dstate.found.vendor
  deals.list = list
  deals.note:SetText("Buy the mats here, craft, sell to a merchant — the merchant's price never moves. Counts stop where buying deeper stops paying. Most profit first.")
  deals.afford.mats = nil
  deals.afford.text:SetText(FoundLine(dstate.found))
  deals.afford:Show()
  for i, r in ipairs(deals.rows) do
    if list[i] then FillVendorRow(r, list[i]) else r.data = nil; r:Hide() end
  end
  deals.content:SetHeight(math.max(1, #list * 50))
  deals.empty:SetShown(#list == 0)
  deals.empty:SetText("Nothing you can make pays at a merchant right now.\nThis checks every recipe you know, in every profession.")
end


-- Auctionator's own full scan — the same thing its Full Scan button does (Auctionator decides which
-- kind of scan, from its settings). Returns the scan frame, or nil if Auctionator isn't set up.
local function FullScanFrame()
  local A = _G.Auctionator
  local st, cfg = A and A.State, A and A.Config
  if not (st and cfg and type(cfg.Get) == "function" and cfg.Options) then return nil end
  local ok, replicate = pcall(cfg.Get, cfg.Options.REPLICATE_SCAN)
  local f = (ok and replicate) and st.FullScanFrameRef or st.IncrementalScanFrameRef
  if type(f) == "table" and type(f.InitiateScan) == "function" then return f, ok and replicate end
  return nil
end
function UI.FullScanRunning()
  local f = FullScanFrame()
  return f and (rawget(f, "inProgress") == true or rawget(f, "doingFullScan") == true) or false
end
-- seconds until the next full scan is allowed (the game's 15-minute limit), 0 = ready
function UI.FullScanWait()
  local f, replicate = FullScanFrame()
  if not f or not replicate then return 0 end
  local last = Auctionator.SavedState and Auctionator.SavedState.TimeOfLastReplicateScan
  if not last then return 0 end
  return math.max(0, 15 * 60 - (time() - last))
end
function UI.StartFullScan()
  local f = FullScanFrame()
  if not f then ns.Print("Full AH scan needs Auctionator."); return false end
  local ok = pcall(f.InitiateScan, f)
  return ok
end
function UI.DealButtons()
  if not deals then return end
  if dstate.finding then
    deals.rescan:SetLabel("|cffeb6161Stop|r"); deals.rescan:Enable()
    if deals.rescan.SetTint then deals.rescan:SetTint(nil) end
  elseif UI.FullScanRunning() then
    deals.rescan:SetLabel("Find deals"); deals.rescan:Disable() -- it runs by itself when the scan is done
  else
    deals.rescan:SetLabel("|cffe2b54aFind deals|r"); deals.rescan:Enable()
    if deals.rescan.SetTint then deals.rescan:SetTint(C.accent) end
  end
  local wait = UI.FullScanWait()
  if not FullScanFrame() then
    deals.fullscan:SetLabel("Full AH scan"); deals.fullscan:Disable()
  elseif UI.FullScanRunning() then
    deals.fullscan:SetLabel("Full scan running…"); deals.fullscan:Disable()
  elseif wait > 0 then
    deals.fullscan:SetLabel("Full scan in " .. math.ceil(wait / 60) .. "m"); deals.fullscan:Disable()
  else
    deals.fullscan:SetLabel("Full AH scan"); deals.fullscan:Enable()
  end
end

-- the crafting window wins: while a profession is open the Deals panel steps aside (it sat on top
-- of the crafting panel), and comes back when the profession closes if the auction house is still open
local ahOpen, craftOpen, dealsParked = false, false, false
ns.RegisterEvent("AUCTION_HOUSE_SHOW", function()
  ahOpen = true
  if not deals then BuildDeals() end
  dstate.finding, deals.autoFind = nil, nil -- nothing runs on its own; the last results stay (with when they're from)
  deals:ClearAllPoints()
  local ah = _G.AuctionHouseFrame
  if ah and ah.IsShown then deals:SetPoint("TOPLEFT", ah, "TOPRIGHT", 6, 0)
  else deals:SetPoint("RIGHT", UIParent, "RIGHT", -40, 0) end
  deals:SetScale(ns.Scale())
  if craftOpen then dealsParked = true; deals:Hide(); return end
  deals:Show()
  UI.RefreshDeals()
end)
ns.RegisterEvent("AUCTION_HOUSE_CLOSED", function()
  ahOpen, dealsParked = false, false
  if deals then deals:Hide() end
end)
ns.RegisterEvent("TRADE_SKILL_SHOW", function()
  craftOpen = true
  if deals and deals:IsShown() then dealsParked = true; deals:Hide() end
end)
ns.RegisterEvent("TRADE_SKILL_CLOSE", function()
  craftOpen = false
  if dealsParked and ahOpen and deals then deals:Show(); UI.RefreshDeals() end
  dealsParked = false
end)
local dealsSoon = ns.Debounce(0.3, function() UI.RefreshDeals() end)
for _, ev in ipairs({ "LadderUpdated", "PurchaseChanged", "DataChanged", "DEListChanged" }) do ns.On(ev, function() if deals and deals:IsShown() then dealsSoon() end end) end
ns.RegisterEvent("PLAYER_MONEY", function() if deals and deals:IsShown() then dealsSoon() end end)
ns.RegisterEvent("BAG_UPDATE_DELAYED", function() if deals and deals:IsShown() and ns.db.dealSort == "crate" then dealsSoon() end end)
ns.On("SizeChanged", function() if deals then deals:SetScale(ns.Scale()) end end)

-- ---------------------------------------------------------------- profession report (pops up beside
-- the game's Professions page — K — or /mmc report)
local report
local function ShortMoney(c)
  local a, sign = math.abs(c), c < 0 and "-" or "+"
  if a >= 10000 then return sign .. string.format(a >= 100000 and "%.0fg" or "%.1fg", a / 10000) end
  if a >= 100 then return sign .. math.floor(a / 100) .. "s" end
  return sign .. math.floor(a) .. "c"
end
-- Tell guild + Edit (on the "Which profession pays now" page — the one place for it)
local function GuildButtons(parent)
  -- Tell guild: a friendly note in guild chat with what you (and your alts) can make — not an ad
  local tg = Button(parent, 92, 20, "Tell guild", 11)
  tg:SetPoint("BOTTOMRIGHT", -12, 8)
  tg:SetScript("OnClick", function() UI.GuildPost() end)
  tg:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine("Tell your guild what you can make")
    local msgs = UI.GuildMessages()
    if #msgs == 0 then GameTooltip:AddLine("Open your profession windows once so I know your skills.", 1, 1, 1, true) end
    for _, m in ipairs(msgs) do GameTooltip:AddLine(m, 1, 1, 1, true) end
    GameTooltip:AddLine("Click posts this in guild chat (/mmc guild does too). Once every 10 minutes at most. Edit changes the wording.", 0.6, 0.6, 0.6, true)
    GameTooltip:Show()
  end)
  tg:SetScript("OnLeave", function() GameTooltip:Hide() end)
  parent.guildButton = tg
  local ge = Button(parent, 44, 20, "Edit", 11)
  ge:SetPoint("RIGHT", tg, "LEFT", -4, 0)
  ge:SetScript("OnClick", function() UI.EditGuild() end)
  ge:SetScript("OnEnter", function(self) GameTooltip:SetOwner(self, "ANCHOR_TOP"); GameTooltip:AddLine("Write the guild message your way"); GameTooltip:Show() end)
  ge:SetScript("OnLeave", function() GameTooltip:Hide() end)
  parent.guildEditButton = ge
end

local RW, NAMEW, COLW, ROWH = 398, 122, 64, 24
local function BuildReport()
  report = CreateFrame("Frame", "MoeMoneyCraftsReport", UIParent, "BackdropTemplate")
  report:SetFrameStrata("HIGH")
  report:SetClampedToScreen(true)
  report:SetMovable(true); report:EnableMouse(true); report:RegisterForDrag("LeftButton")
  report:SetScript("OnDragStart", report.StartMoving)
  report:SetScript("OnDragStop", report.StopMovingOrSizing)
  Paint(report, C.bg, C.border)
  report.title = Text(report, 15, C.accent)
  report.title:SetPoint("TOPLEFT", 12, -10)
  report.title:SetText("Which profession pays now")
  local close = Button(report, 22, 22, "×", 14)
  close:SetPoint("TOPRIGHT", -8, -8)
  close:SetScript("OnClick", function() report:Hide() end)
  report.incoming = IncomingLine(report)
  report.incoming:SetPoint("TOPLEFT", 12, -29)
  report.sub = Text(report, 11, C.dim)
  report.sub:SetPoint("TOPLEFT", 12, -50)
  report.sub:SetPoint("RIGHT", -12, 0)
  -- column headers (skill brackets)
  report.heads = {}
  for i, b in ipairs(ns.Engine.REPORT_BANDS) do
    local h = Text(report, 12, C.dim, "CENTER")
    h:SetPoint("TOPLEFT", 12 + NAMEW + (i - 1) * COLW, -72)
    h:SetWidth(COLW); h:SetText(b[3])
    report.heads[i] = h
  end
  report.rows = {}
  for r, line in ipairs(ns.Engine.REPORT_LINES) do
    local y = -92 - (r - 1) * ROWH
    local row = { line = line }
    row.name = Text(report, 13, C.text)
    row.name:SetPoint("TOPLEFT", 12, y - 4)
    row.name:SetWidth(NAMEW - 4)
    row.cells = {}
    for i = 1, #ns.Engine.REPORT_BANDS do
      local cell = CreateFrame("Button", nil, report, "BackdropTemplate")
      cell:SetSize(COLW - 4, ROWH - 3)
      cell:SetPoint("TOPLEFT", 12 + NAMEW + (i - 1) * COLW + 2, y)
      Paint(cell, C.row, C.row)
      cell.text = Text(cell, 12, C.text, "CENTER")
      cell.text:SetPoint("CENTER")
      cell:SetScript("OnEnter", function(self) UI.ReportCellTooltip(self, line, i) end)
      cell:SetScript("OnClick", function() UI.ShowReportList(line, i) end)
      cell:SetScript("OnLeave", function() GameTooltip:Hide() end)
      row.cells[i] = cell
    end
    report.rows[r] = row
  end
  report.foot = Text(report, 11, C.dim)
  report.foot:SetPoint("BOTTOMLEFT", 12, 36)
  report.foot:SetPoint("RIGHT", -12, 0)
  report.foot:SetWordWrap(true)
  GuildButtons(report)
  report.gridH = 92 + #ns.Engine.REPORT_LINES * ROWH + 44 + 28
  report:SetSize(RW, report.gridH)

  -- list view (click a box): the best recipes of that profession + bracket, where to learn each,
  -- and the skill it needs
  local list = CreateFrame("Frame", nil, report)
  list:SetPoint("TOPLEFT", 0, -70); list:SetPoint("BOTTOMRIGHT", 0, 30)
  list:Hide()
  report.list = list
  report.back = Button(report, 70, 22, "« Back", 12)
  report.back:SetPoint("TOPRIGHT", -36, -8)
  report.back:SetScript("OnClick", function() UI.ShowReportGrid() end)
  report.back:Hide()
  list.rows = {}
  for k = 1, 12 do
    local row = CreateFrame("Button", nil, list, "BackdropTemplate")
    row:SetPoint("TOPLEFT", 10, -(k - 1) * 36)
    row:SetPoint("TOPRIGHT", -10, -(k - 1) * 36)
    row:SetHeight(33)
    Paint(row, C.row, C.row)
    row.name = Text(row, 13, C.text)
    row.name:SetPoint("TOPLEFT", 8, -3); row.name:SetPoint("RIGHT", row, "RIGHT", -90, 0)
    row.profit = Text(row, 13, C.good, "RIGHT")
    row.profit:SetPoint("TOPRIGHT", -8, -3)
    row.sub = Text(row, 11, C.dim)
    row.sub:SetPoint("BOTTOMLEFT", 8, 4); row.sub:SetPoint("RIGHT", row, "RIGHT", -8, 0)
    row:SetScript("OnEnter", function(self) self:SetBackdropColor(unpack(C.rowHover)); UI.ReportRecipeTooltip(self, self.e) end)
    row:SetScript("OnLeave", function(self) self:SetBackdropColor(unpack(C.row)); GameTooltip:Hide() end)
    row:SetScript("OnClick", function(self)
      local e = self.e
      if e and IsShiftKeyDown() then
        local learn = e.learn
        UI.ShiftLink((learn and learn.itemID) or e.row.itemID)
      elseif e and e.learn then
        -- vendor / quest giver: map pin + arrow to it (same as the recipe panel's Set waypoint)
        local name, map, x, y, zone = UI.WaypointFor(e.learn)
        if name then UI.SetWaypoint(name, map, x, y, zone) end
      end
    end)
    row:Hide()
    list.rows[k] = row
  end
  report:Hide()
end

function UI.ReportCellTooltip(owner, line, band)
  local grid = ns.Engine.ProfessionReport()
  local cell = grid.lines[line] and grid.lines[line][band]
  local b = ns.Engine.REPORT_BANDS[band]
  GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
  GameTooltip:AddLine(ns.Professions.Name(line) .. "  " .. b[3], 0.89, 0.71, 0.29)
  if not cell or not cell.value then
    GameTooltip:AddLine("Not enough price data for this bracket yet.", 0.6, 0.6, 0.6, true)
    GameTooltip:Show()
    return
  end
  GameTooltip:AddLine("Profit per craft = what it sells for (after the 5% cut) minus buying its mats on the AH.", 1, 1, 1, true)
  GameTooltip:AddLine(" ")
  GameTooltip:AddDoubleLine("Best recipe", SignedMoney(cell.bestProfit), 1, 1, 1, cell.bestProfit >= 0 and 0.4 or 0.92, cell.bestProfit >= 0 and 0.82 or 0.38, 0.4)
  GameTooltip:AddDoubleLine("Typical  (the number shown)", SignedMoney(cell.value), 1, 1, 1, cell.value >= 0 and 0.4 or 0.92, cell.value >= 0 and 0.82 or 0.38, 0.4)
  GameTooltip:AddLine("Typical = the middle one of the 5 best, so one lucky item can't make a profession look good. From " .. cell.n .. " sellable recipe" .. (cell.n == 1 and "" or "s") .. ", at usual prices.", 0.75, 0.75, 0.75, true)
  if cell.thin then GameTooltip:AddLine("Thin market: most of these are rarely listed — profit may be hard to cash in.", 0.96, 0.8, 0.33, true) end
  GameTooltip:AddLine(" ")
  GameTooltip:AddLine("The 5 best  (easy sellers first; thin / flooded rank lower)", 0.89, 0.71, 0.29)
  for i = 1, math.min(5, #cell.recipes) do
    local e = cell.recipes[i]
    local tags = { "sells " .. ns.FormatMoney(e.sell * ns.AH_CUT * (e.row.yield or 1), true) .. " − mats " .. ns.FormatMoney(e.mats, true) }
    if e.proven then tags[#tags + 1] = "|cff66d17asells for you|r" end
    if e.slow then tags[#tags + 1] = "|cffeb6161doesn't sell for you|r" end
    if e.thin then tags[#tags + 1] = "|cfff5cc55thin|r" end
    if e.flooded then tags[#tags + 1] = "|cfff5cc55flooded|r" end
    tags[#tags + 1] = (e.info.listed or "?") .. " listed · " .. e.info.days .. " days"
    GameTooltip:AddDoubleLine((e == cell.middle and "» " or "") .. (ns.Engine.RecipeName(e.row) or "?") .. (e.row.known and "  |cff66d17a(known)|r" or ""), SignedMoney(e.profit), 1, 1, 1, e.profit >= 0 and 0.4 or 0.92, e.profit >= 0 and 0.82 or 0.38, 0.4)
    GameTooltip:AddLine("   " .. table.concat(tags, " · "), 0.65, 0.65, 0.65)
  end
  GameTooltip:AddLine("» = the typical one (the number in the box)", 0.6, 0.6, 0.6)
  GameTooltip:Show()
end

-- where to learn a recipe + the skill it needs (for the list view)
local function LearnLine(e)
  local line, spellID = e.row.line, e.row.spellID
  for _, ch in pairs(ns.db.characters or {}) do
    if ch.known and ch.known[line] and ch.known[line][spellID] ~= nil then
      return "|cff66d17aKnown" .. (ch.name and (" (" .. ch.name .. ")") or "") .. "|r"
    end
  end
  local ok, learn = pcall(ns.Engine.LearnInfo, line, spellID, 0)
  e.learn = ok and learn or nil
  local L = e.learn
  if not L then return "|cff9a9da4Source unknown|r" end
  -- exactly where: the NPC / quest / mob and the zone (click the row for a waypoint when there's a spot)
  local function Where(zone, x, y) return (zone or "?") .. (x and string.format(" (%.0f, %.0f)", x, y) or "") end
  if L.source == "vendor" and L.vendors and L.vendors[1] then
    local v = L.vendors[1]
    local stock, _, scol = UI.VendorStockText(L)
    return "|cff8cbfffVendor:|r " .. v.name .. " · " .. Where(v.zone, v.x, v.y)
      .. (L.vendorPrice and (" · " .. ns.FormatMoney(L.vendorPrice, true)) or "")
      .. (stock and string.format("  |cff%02x%02x%02x%s|r", scol[1] * 255, scol[2] * 255, scol[3] * 255, stock) or "")
      .. (#L.vendors > 1 and ("  |cff9a9da4+" .. (#L.vendors - 1) .. " more|r") or "")
  elseif L.source == "quest" and L.quests and L.quests[1] then
    local q = L.quests[1]
    return "|cfff5cc55Quest:|r " .. (q.name or "?") .. (q.giver and (" · from " .. q.giver .. ", " .. Where(q.zone, q.x, q.y)) or "")
  elseif L.source == "drop" and L.bosses and L.bosses[1] then
    local b = L.bosses[1]
    return "|cffc08cffDrop:|r " .. b.name .. " · " .. (b.zone or "?") .. (L.ahPrice and (" · or AH " .. ns.FormatMoney(L.ahPrice, true)) or "")
  elseif L.source == "drop" and L.mobs and L.mobs[1] then
    local m = L.mobs[1]
    local lvl = m.minLevel and (m.maxLevel and m.maxLevel ~= m.minLevel and (" lvl " .. m.minLevel .. "–" .. m.maxLevel) or (" lvl " .. m.minLevel)) or ""
    return "|cffc08cffDrop:|r " .. m.name .. lvl .. " · " .. (m.zone or "?") .. (m.chance and string.format(" · %.1f%%", m.chance) or "")
      .. (L.ahPrice and (" · or AH " .. ns.FormatMoney(L.ahPrice, true)) or "")
  end
  return UI.SourceText(L)
end

function UI.ShowReportList(line, band)
  local grid = ns.Engine.ProfessionReport()
  local cell = grid.lines[line] and grid.lines[line][band]
  if not (cell and cell.recipes and #cell.recipes > 0) then return end
  UI.reportListing = { line = line, band = band }
  local b = ns.Engine.REPORT_BANDS[band]
  report.title:SetText(ns.Professions.Name(line) .. "  " .. b[3])
  report.sub:SetText("Best recipes, easy sellers first · where to learn each · hover for details")
  for _, h in ipairs(report.heads) do h:Hide() end
  for _, row in ipairs(report.rows) do row.name:Hide(); for _, c in ipairs(row.cells) do c:Hide() end end
  local list = report.list
  local n = math.min(#list.rows, #cell.recipes)
  for k, row in ipairs(list.rows) do
    local e = cell.recipes[k]
    row.e = e
    if e then
      local tags = {}
      if e.proven then tags[#tags + 1] = "|cff66d17asells for you|r" end
      if e.slow then tags[#tags + 1] = "|cffeb6161doesn't sell for you|r" end
      if e.thin then tags[#tags + 1] = "|cfff5cc55thin|r" end
      if e.flooded then tags[#tags + 1] = "|cfff5cc55flooded|r" end
      local skill = ns.Engine.RecipeMinSkill(e.row.line, e.row.spellID)
      row.name:SetText((ns.Engine.RecipeName(e.row) or "?") .. "  |cff9a9da4skill " .. skill .. "|r")
      row.profit:SetText(SignedMoney(e.profit) .. " |cff9a9da4(AH)|r")
      row.profit:SetTextColor(unpack(e.profit >= 0 and C.good or C.bad))
      row.sub:SetText(LearnLine(e) .. (#tags > 0 and ("  ·  " .. table.concat(tags, " · ")) or ""))
      row:Show()
    else
      row:Hide()
    end
  end
  list:Show()
  report.back:Show()
  report:SetHeight(70 + n * 36 + 40)
  report.foot:SetText("Click a vendor/quest recipe for a waypoint · shift-click to paste the pattern")
end

function UI.ShowReportGrid()
  UI.reportListing = nil
  report.list:Hide(); report.back:Hide()
  report.title:SetText("Which profession pays now")
  for _, h in ipairs(report.heads) do h:Show() end
  for _, row in ipairs(report.rows) do row.name:Show(); for _, c in ipairs(row.cells) do c:Show() end end
  report:SetHeight(report.gridH)
  UI.RefreshReport()
end

function UI.ReportRecipeTooltip(owner, e)
  if not e then return end
  GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
  if e.row.itemID then UI.SetItemQuiet(e.row.itemID) else GameTooltip:AddLine(ns.Engine.RecipeName(e.row) or "?") end
  GameTooltip:AddLine(" ")
  GameTooltip:AddDoubleLine("Skill needed", ns.Engine.RecipeMinSkill(e.row.line, e.row.spellID), 1, 1, 1, 1, 1, 1)
  GameTooltip:AddDoubleLine("Sells for (after cut)", Money(e.sell * ns.AH_CUT * (e.row.yield or 1)), 1, 1, 1, 1, 1, 1)
  GameTooltip:AddDoubleLine("Mats (bought on the AH)", Money(e.mats), 1, 1, 1, 1, 1, 1)
  GameTooltip:AddDoubleLine("Profit per craft", SignedMoney(e.profit) .. " (AH)", 1, 1, 1, e.profit >= 0 and 0.4 or 0.92, e.profit >= 0 and 0.82 or 0.38, 0.4)
  GameTooltip:AddDoubleLine("Market", (e.info.listed or "?") .. " listed · " .. e.info.days .. " days of data", 1, 1, 1, 0.8, 0.8, 0.8)
  if e.learn then
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("How to get it", 0.89, 0.71, 0.29)
    for _, l in ipairs(UI.HowToGet(e.learn)) do
      local c = l[3] or C.text
      if l[2] and l[2] ~= "" then GameTooltip:AddDoubleLine(l[1], l[2], c[1], c[2], c[3], 0.75, 0.75, 0.75)
      else GameTooltip:AddLine(l[1], c[1], c[2], c[3], true) end
    end
  end
  GameTooltip:Show()
end

function UI.RefreshReport()
  if not (report and report:IsShown()) then return end
  if UI.reportListing then return end
  local grid = ns.Engine.ProfessionReport()
  -- your characters' professions in white, the rest gray
  local mine = {}
  for _, ch in pairs(ns.db.characters or {}) do for line in pairs(ch.known or {}) do mine[line] = true end end
  for _, row in ipairs(report.rows) do
    row.name:SetText(ns.Professions.Name(row.line))
    row.name:SetTextColor(unpack(mine[row.line] and C.text or C.dim))
    local cells = grid.lines[row.line] or {}
    for b, cell in ipairs(row.cells) do
      local c = cells[b]
      local v = c and c.value
      if not v then
        cell.text:SetText("|cff6a6d74—|r")
        cell:SetBackdropBorderColor(unpack(C.row))
      else
        local best = grid.best[b] == row.line
        local col = v < 0 and "eb6161" or (best and "e2b54a" or "66d17a")
        cell.text:SetText((c.thin and "~" or "") .. "|cff" .. col .. ShortMoney(v) .. "|r")
        cell:SetBackdropBorderColor(unpack(best and C.accent or C.row))
      end
    end
  end
  local at = ns.Prices.LastScanTime()
  report.sub:SetText("Typical profit per craft (sell price after cut − mats) · gold = best")
  report.foot:SetText("Usual prices from " .. grid.scanDays .. " days of your scans" .. (at and (" · newest " .. ns.FormatAgo(time() - at)) or "")
    .. "  ·  ~ thin market · hover for the recipes")
end

function UI.ShowReport(anchor)
  if not report then BuildReport() end
  UI.reportFromBook = anchor ~= nil
  report:SetScale(ns.Scale())
  report:ClearAllPoints()
  -- left of the window (its right edge has the profession tab buttons); if there's no room on the
  -- left, to the right but past those buttons
  if anchor then
    local room = (anchor:GetLeft() or 0) * (anchor:GetEffectiveScale() or 1)
    local need = (report:GetWidth() or RW) * (report:GetEffectiveScale() or 1) + 8
    -- (under the batch across the top of the screen, if the window reaches up behind it)
    local block, drop = ns.Tracker and ns.Tracker.BlockBottom and ns.Tracker.BlockBottom(), 0
    local top = (anchor:GetTop() or 0) * (anchor:GetEffectiveScale() or 1)
    if block and block < top then drop = (block - 4 - top) / (report:GetEffectiveScale() or 1) end
    if room >= need then report:SetPoint("TOPRIGHT", anchor, "TOPLEFT", -6, drop)
    else report:SetPoint("TOPLEFT", anchor, "TOPRIGHT", 60, drop) end
  else report:SetPoint("CENTER", UIParent, "CENTER", 0, 60) end
  report:Show()
  report.incoming:Update()
  if UI.reportListing then UI.ShowReportGrid() else UI.RefreshReport() end
end
ns.On("DataChanged", function(what)
  if what == "owned" and report and report:IsShown() then report.incoming:Update() end
end)
function UI.ToggleReport()
  if report and report:IsShown() then report:Hide() else UI.ShowReport() end
end
ns.On("Report", UI.ToggleReport)
ns.On("SizeChanged", function() if report then report:SetScale(ns.Scale()) end end)

-- the game's Professions page (K): pop the report up beside it, hide it with it.
-- On Forever that page is the profession window's book page (ProfessionsFrame.BookPage); Naowh's
-- addon draws its own window over it, so the report sits beside whichever window is on screen.
local function BookAnchor(fallback)
  local nf = _G.NaowhForever and _G.NaowhForever.Professions and _G.NaowhForever.Professions.State
  local w = nf and nf.frame
  if w and w.IsShown and w:IsShown() and (w:GetAlpha() or 1) > 0 then return w end
  return fallback
end
local hookedBook, hookedPage = false, false
local function HookProfessionsBook()
  local f = _G.ProfessionsBookFrame
  if f and not hookedBook then
    hookedBook = true
    f:HookScript("OnShow", function(self) UI.ShowReport(self) end)
    f:HookScript("OnHide", function() if report then report:Hide() end end)
    if f:IsShown() then UI.ShowReport(f) end
  end
  local page = _G.ProfessionsFrame and _G.ProfessionsFrame.BookPage
  if type(page) == "table" and page.HookScript and not hookedPage then
    hookedPage = true
    -- wait a moment so Naowh's window (if any) has taken over before we pick what to sit beside
    -- the overview page has no recipes: step the docked recipe list aside (it comes back when you
    -- pick a profession again), so it can't sit under the report
    page:HookScript("OnShow", function()
      if UI.docked then UI.Undock() end
      C_Timer.After(0.2, function()
        if page:IsShown() then UI.ShowReport(BookAnchor(_G.ProfessionsFrame)) end
      end)
    end)
    page:HookScript("OnHide", function()
      if report then report:Hide() end
      UI.DockSoon(function() return _G.ProfessionsFrame and _G.ProfessionsFrame:IsShown() and not page:IsShown() end)
    end)
    _G.ProfessionsFrame:HookScript("OnHide", function() if report and UI.reportFromBook then report:Hide() end end)
    if page:IsShown() and _G.ProfessionsFrame:IsShown() then UI.ShowReport(BookAnchor(_G.ProfessionsFrame)) end
  end
end
ns.RegisterEvent("ADDON_LOADED", function(_, name)
  if name == "Blizzard_ProfessionsBook" or name == "Blizzard_Professions" then HookProfessionsBook() end
end)
ns.On("Init", HookProfessionsBook)
if hooksecurefunc and _G.ToggleProfessionsBook then
  hooksecurefunc("ToggleProfessionsBook", function() C_Timer.After(0, HookProfessionsBook) end)
end

-- ---------------------------------------------------------------- at a profession trainer
-- Opens beside the trainer on Recipes to get ("what this trainer teaches you"), then puts things back.
local function TrainerFrame()
  local f = _G.ClassTrainerFrame
  if f and f:IsShown() then return f end
end
function UI.AtTrainer(line)
  if Busy("trainer", function() UI.AtTrainer(line) end) then return end
  if not main then BuildMain() end
  if not UI.atTrainer then
    UI.atTrainer = { wasOpen = main:IsShown(), tab = state.tab, line = state.line }
    if not UI.docked then
      local f = TrainerFrame()
      if f then main:ClearAllPoints(); main:SetPoint("TOPLEFT", f, "TOPRIGHT", 6, 0) end
    end
  end
  state.line, state.tab = line, "toget"
  if craft then craft:Hide() end
  if not main:IsShown() then
    main:Show()
    ns.Prices.CatchUp(); ns.Sales.Invalidate(); ns.Engine.Invalidate()
  end
  UI.Refresh()
end
function UI.LeaveTrainer()
  if Busy("trainer", UI.LeaveTrainer) then return end
  local t = UI.atTrainer
  if not t then return end
  UI.atTrainer = nil
  state.tab, state.line = t.tab or state.tab, t.line or state.line
  if main and not UI.docked then
    main:ClearAllPoints()
    local pos = ns.db.window
    if pos and pos.point then main:SetPoint(pos.point, UIParent, pos.relPoint, pos.x, pos.y)
    else main:SetPoint("CENTER", UIParent, "CENTER", -200, 40) end
    if not t.wasOpen then main:Hide() end
  end
  if UI.IsShown() then UI.Refresh() end
end
ns.On("TrainerChanged", function(line)
  if line then UI.AtTrainer(line) else UI.LeaveTrainer() end
end)

function UI.Toggle()
  if Busy("toggle", UI.Toggle) then ns.Print("Moe Money Crafts opens/closes as soon as combat ends.") return end
  if not main then BuildMain() end
  if main:IsShown() then main:Hide() return end
  if UI.craftOnly and DockTarget() then UI.ShowRecipes() return end
  state.line = state.line or (ns.db.window and ns.db.window.line)
  state.tab = (ns.db.window and ns.db.window.tab) or state.tab
  if state.tab == "deals" then state.tab = "skillups" end -- Deals moved to the auction house panel
  main:Show()
  ns.Prices.CatchUp(); ns.Sales.Invalidate(); ns.Engine.Invalidate()
  UI.Refresh()
  if not ns.db.welcomed then UI.ShowWelcome() end
end
function UI.IsShown() return main and main:IsShown() end

ns.On("Toggle", UI.Toggle)
local function Rescale()
  if not main or Busy("scale", Rescale) then return end -- (it holds a secure button: can't change in combat)
  main:SetScale(UI.WindowScale())
  UI.PlaceDocked()
end
ns.On("SizeChanged", function() Rescale() end)
ns.On("Welcome", function() if not UI.IsShown() then UI.Toggle() end UI.ShowWelcome() end)
ns.On("ResetWindow", function()
  ns.db.boxPos = nil
  ns.StockWindow.ResetPlace()
  if UI.docked then
    UI.dockKey = nil
    if main and not Busy("center", UI.PlaceDocked) then UI.PlaceDocked() end
    ns.db.tracker = nil
    if ns.Tracker and ns.Tracker.DefaultPosition then ns.Tracker.DefaultPosition() end
    return
  end
  local function Center() main:ClearAllPoints(); main:SetPoint("CENTER", UIParent, "CENTER", -200, 40) end
  if main and not Busy("center", Center) then Center() end
  ns.db.tracker = nil
  if ns.Tracker and ns.Tracker.DefaultPosition then ns.Tracker.DefaultPosition() end
end)

local refreshSoon = ns.Debounce(0.3, function() UI.Refresh() end)
ns.On("DataChanged", function() if UI.IsShown() then refreshSoon() end end)
-- the batch changed from its own window: "In batch" on the cards of the bottom box follows
function UI.BatchChanged() ns.StockWindow.BatchChanged(); if UI.IsShown() and UI.bottom then refreshSoon() end end
ns.On("LadderUpdated", function()
  if craft and craft:IsShown() then UI.RefreshCraft() end
end)
ns.On("PurchaseChanged", function()
  if craft and craft:IsShown() then UI.RefreshCraft() end
end)
ns.On("AHChanged", function()
  if UI.IsShown() then refreshSoon() end
  if craft and craft:IsShown() then SearchMats() end
end)
ns.RegisterEvent("GET_ITEM_INFO_RECEIVED", function()
  ns.Engine.ItemLoaded()
  if UI.waitingForItems and UI.IsShown() then refreshSoon() end
end)


-- ---------------------------------------------------------------- shared pieces for the tracker / toasts

-- ---------------------------------------------------------------- Enchanting › Shop tab
-- one row per enchant you know: ★ highlight · name · ×N on hand · price · Free / Your mats / Paid / Off
local MODE_LABEL = { free = "|cff66d17aFree|r", theirs = "|cff8cbfffYour mats|r", paid = "|cffe2b54aPaid|r", off = "|cff8a8d94Off|r" }

local function ShopPrice(o)
  if not o.offer then return "|cff8a8d94not offered|r" end
  if o.offer == "free" then return "|cff66d17aFREE|r" end
  if o.offer == "theirs" then return "|cff8cbfffFree with their mats|r" end
  if o.offer == "paidTheirs" then return "their mats " .. Money(o.priceTheirs) end
  return Money(o.priceMine) .. "  |cff9a9da4(their mats " .. Money(o.priceTheirs) .. ")|r"
end

local function FillShopRow(r, o)
  r.learnBtn:Hide(); r.dealBtn:Hide(); r.lvlBtn:Hide()
  o.shop = true
  r.data = o
  r.icon:SetTexture(ns.Engine.RecipeIcon({ spellID = o.spellID }))
  r.name:SetPoint("RIGHT", r, "RIGHT", -128, 0)
  r.sub:SetPoint("RIGHT", r, "RIGHT", -128, 0)
  r.name:SetText(o.short .. (o.highlight and "  |TInterface\\TargetingFrame\\UI-RaidTargetingIcon_1:12:12|t|cffe2b54a in ad|r" or ""))
  r.name:SetTextColor(unpack(DIFF[o.color] or C.text))
  local have = o.have > 0 and ("|cff66d17a×" .. o.have .. " on hand|r" .. (o.inBank and " |cff8cbfff(bank)|r" or ""))
    or "|cffeb6161none on hand|r"
  local chance = math.floor((o.chance or 0) * 100 + 0.5)
  r.sub:SetText(have .. " · " .. ShopPrice(o) .. " · " .. (chance > 0 and (chance .. "% skill-up") or "no skill-up"))
  r.profit:SetText(""); r.bracket:SetText(""); r.tag:SetText("")
  r.modeBtn:SetLabel(MODE_LABEL[o.mode] or o.mode)
  r.modeBtn:Show()
  r.starBtn.tex:SetDesaturated(not o.star)
  r.starBtn.tex:SetAlpha(o.star and 1 or 0.35)
  r.starBtn:Show()
  r:Show()
end

function UI.RefreshShop()
  local X = ns.Enchant
  main.switch:Hide(); main.switchNote:Hide(); main.undercut:Hide()
  local y = -138
  if main.banner:IsShown() then
    main.banner:ClearAllPoints()
    main.banner:SetPoint("TOPLEFT", 14, y); main.banner:SetPoint("TOPRIGHT", -14, y)
    y = y - 54
  end
  main.shop:ClearAllPoints(); main.shop:SetPoint("TOPLEFT", 14, y); main.shop:Show()
  local offers = X.Offers()
  UI.EnsureRows(#offers) -- (an enchanter can know more than the usual 50 rows)
  main.shop.open:SetLabel(X.open and "Close shop" or "|cff66d17aOpen shop|r")
  main.shop.state:SetText(X.open and "|cff66d17aShop open|r" or "Shop closed")
  for i, fb in ipairs(main.shop.fees) do
    local br = X.BRACKETS[i]
    fb:SetLabel(string.format("|cff9a9da4%d+|r %s", br[1], Money(X.Fee(i))))
  end
  local ad = X.BuildAd(offers)
  local shown, total = select(2, X.BuildAd(offers))
  main.shop.ad:SetText(ad and ("|cff9a9da4Ad:|r " .. ad .. ((shown or 0) < (total or 0) and ("  |cfff5cc55(" .. (total - shown) .. " starred didn't fit)|r") or ""))
    or "Ad: star the enchants you want in it (the star on each row), or click Suggest.")
  local adH = math.max(14, main.shop.ad:GetStringHeight() or 14)
  local listY = y - 64 - adH - 10
  for i, r in ipairs(main.rows) do
    if offers[i] then FillShopRow(r, offers[i]) else r.data = nil; r:Hide() end
  end
  main.scroll:ClearAllPoints()
  main.scroll:SetPoint("TOPLEFT", 14, listY)
  main.scroll:SetPoint("BOTTOMRIGHT", -14, 30)
  main.content:SetHeight(math.max(1, #offers * 50))
  if UI.lastListKey ~= "shop" then main.scroll:SetVerticalScroll(0); UI.lastListKey = "shop" end
  UI.UpdateThumb()
  if #offers == 0 then
    main.empty:SetText(ns.Professions.Scanned(X.LINE) and "You don't know any enchants yet." or "Open your Enchanting window once so I can see your enchants.")
  end
  main.footer:SetText("Click a row for its mats · |TInterface\\TargetingFrame\\UI-RaidTargetingIcon_1:12:12|t = in the ad · counts are this character's bags + bank")
end

function UI.ShopTooltip(owner, o)
  GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
  GameTooltip:AddLine(o.short)
  GameTooltip:AddLine(o.effect and (o.slot .. " — " .. o.effect) or "", 0.7, 0.7, 0.7)
  -- what the enchant does, in the game's own words
  local desc = ns.Enchant.Description(o.spellID)
  if desc then GameTooltip:AddLine(desc, 1, 0.82, 0, true) end
  GameTooltip:AddDoubleLine("Learned at", tostring(o.skill), 1, 1, 1, 1, 1, 1)
  GameTooltip:AddDoubleLine("On hand (bags + bank)", "×" .. o.have .. (o.inBank and "  (some in bank)" or ""), 1, 1, 1, 1, 1, 1)
  for _, m in ipairs(o.mats or {}) do
    GameTooltip:AddDoubleLine("   " .. m.quantity .. "× " .. ItemName(m.itemID), "have " .. ns.Inventory.Have(m.itemID), 0.8, 0.8, 0.8, 0.6, 0.6, 0.6)
  end
  GameTooltip:AddDoubleLine("Your mats cost (AH now)", o.matsCost and Money(o.matsCost) or "not priced", 1, 1, 1, 1, 1, 1)
  GameTooltip:AddDoubleLine("Work fee", Money(o.fee), 1, 1, 1, 1, 1, 1)
  GameTooltip:AddLine(" ")
  GameTooltip:AddDoubleLine("Price, their mats", o.offer and (o.priceTheirs > 0 and Money(o.priceTheirs) or "free (tips appreciated)") or "—", 1, 1, 1, 0.55, 0.75, 1)
  GameTooltip:AddDoubleLine("Price, your mats", o.priceMine and Money(o.priceMine) or (o.offer == "free" and "free (tips appreciated)" or "—"), 1, 1, 1, 0.9, 0.72, 0.3)
  if o.priceMine then GameTooltip:AddLine("= mats " .. Money(o.matsCost) .. " + 10% + fee " .. Money(o.fee) .. ", rounded", 0.6, 0.6, 0.6) end
  if o.saves then GameTooltip:AddLine(string.format("Done free with their mats, each skill-up saves you about %s in mats.", Money(o.saves)), 0.4, 0.82, 0.48, true) end
  GameTooltip:AddLine("Click: mats + Buy · Mode button: Free › Your mats › Paid › Off · right-click it: own fee", 0.6, 0.6, 0.6, true)
  GameTooltip:Show()
end

-- change a work fee: a bracket (click a fee button) or one enchant (right-click its mode button)
function UI.EditFee(bracket, o)
  local X = ns.Enchant
  local what = o and o.short or string.format("enchants learned at %d+", X.BRACKETS[bracket][1])
  local cur = o and o.fee or X.Fee(bracket)
  if not (StaticPopupDialogs and StaticPopup_Show) then return end
  StaticPopupDialogs.MOEMONEYCRAFTS_FEE = StaticPopupDialogs.MOEMONEYCRAFTS_FEE or {
    text = "Work fee for %s\n(like 25s, 1g 20s, or 0 = free):", button1 = ACCEPT or "OK", button2 = CANCEL or "Cancel",
    hasEditBox = true, timeout = 0, whileDead = true, hideOnEscape = true,
    OnShow = function(self, data) local eb = self.editBox or self.EditBox; if eb then eb:SetText(data.cur); eb:HighlightText() end end,
    OnAccept = function(self, data)
      local eb = self.editBox or self.EditBox
      local v = eb and X.ParseMoney(eb:GetText())
      if not v then ns.Print("Couldn't read that amount — try 25s or 1g 20s."); return end
      if data.o then X.SetEnchantFee(data.o.spellID, v) else X.SetFee(data.bracket, v) end
    end,
    EditBoxOnEnterPressed = function(self) local p = self:GetParent(); StaticPopupDialogs.MOEMONEYCRAFTS_FEE.OnAccept(p, p.data); p:Hide() end,
  }
  StaticPopup_Show("MOEMONEYCRAFTS_FEE", what, nil, { bracket = bracket, o = o, cur = ns.FormatMoney(cur, true) })
end

ns.On("EnchantChanged", function() if UI.IsShown() then refreshSoon() end end) -- debounced: never a burst of rebuilds
ns.On("EnchantShop", function() if UI.IsShown() and state.tab == "shop" then UI.Refresh() end end)

-- ---------------------------------------------------------------- Enchanting › Level up tab
-- the cheapest route to your next points (today's prices + what you carry), the practice key,
-- and for each mat you'd buy: buy it, or buy cheap greens and disenchant them
local lvlRoute
-- ---------------------------------------------------------------- where a mat comes from (shared by the
-- Level up cards and the recipe panel): buy it · buy the other essence and split/combine · disenchant greens
local function ShortName(id) return (ItemName(id):match("(%S+)$") or ItemName(id)):lower() end

function UI.MatSourceText(o, matID)
  if o.kind == "buy" then
    return string.format("buy %d %s (%s each) = %s", o.qty, ItemName(matID), Money(o.each), Money(o.total))
  elseif o.kind == "pair" then
    return string.format("buy %d %s and %s them (%s per %s) = %s", o.qty, ItemName(o.itemID), o.verb, Money(o.each), ShortName(matID), Money(o.total))
  else
    return string.format("disenchant %d × %s (green %s, item level %s, %s each) ≈ %s per %s = %s",
      o.greens, ItemName(o.itemID), o.weapon and "weapon" or "armor", tostring(o.ilvl or "?"), Money(o.price), Money(o.each), ShortName(matID), Money(o.total))
  end
end

local function OddsText(odds)
  local t = {}
  for _, m in ipairs(odds or {}) do
    t[#t + 1] = string.format("%d%% %s×%s", math.floor(m.chance * 100 + 0.5), ShortName(m.id),
      (m.avg == math.floor(m.avg)) and tostring(m.avg) or string.format("%.1f", m.avg))
  end
  return table.concat(t, " · ")
end
UI.OddsText = OddsText

-- what the button says for a source
function UI.SourceButton(o)
  if o.kind == "buy" then return "Buy " .. o.qty end
  if o.kind == "pair" then return "Buy " .. o.qty .. " " .. (ItemName(o.itemID):match("^(%S+)") or "") end
  return "Buy 1 green"
end

-- what to search at the AH for a source set
function UI.SourceIDs(src, list)
  for _, o in ipairs(src.options) do list[#list + 1] = o.itemID end
end

-- buy a source at the AH: quote first, the next click confirms
function UI.BuySource(o)
  if not (o and ns.AH.IsOpen()) then return end
  local p = ns.AH.purchase
  if p and p.itemID == o.itemID and p.stage == "confirm" then ns.AH.Confirm() return end
  if p then return end
  local lad = ns.AH.ladders[o.itemID]
  if not lad or (time() - (lad.time or 0)) > 60 then ns.AH.Search({ o.itemID }, true) return end
  if o.kind == "de" then ns.AH.StartBuy(o.itemID, 1, o.price)
  else ns.AH.StartBuy(o.itemID, o.qty, ns.Engine.LadderCost(lad.tiers or {}, o.qty)) end
end

-- the lines under the best source: the others, how much the best saves, odds/bonus for disenchanting
function UI.SourceDetail(src, matID)
  local best = src.best
  local lines = {}
  for _, o in ipairs(src.options) do
    if o ~= best then
      if o.kind == "de" and not o.practical then
        lines[#lines + 1] = "|cff9a9da4Disenchanting: ≈ " .. o.greens .. " greens needed" .. (o.listed and (", " .. o.listed .. " listed") or "") .. " — not practical.|r"
      else
        lines[#lines + 1] = "|cff9a9da4vs " .. UI.MatSourceText(o, matID) .. (best and o.total > best.total and (" — the cheapest saves " .. Money(o.total - best.total)) or "") .. "|r"
      end
    end
  end
  if best and best.kind == "de" then
    local b = {}
    for _, x in ipairs(best.bonus or {}) do if x.n > 0 then b[#b + 1] = x.n .. " " .. ItemName(x.id) end end
    lines[#lines + 1] = "Average of a roll: " .. OddsText(best.odds) .. (#b > 0 and (" · |cff8cbfffbonus you keep: ~" .. table.concat(b, ", ") .. "|r") or "")
  end
  return table.concat(lines, "\n")
end

-- Level up cards are taller (3 lines, full width) — these put a row back to the normal list layout
local function ResetRow(r)
  if not r.custom then return end
  if r.tall then
    r.tall = nil
    r.icon:SetSize(32, 32)
    r.bracket:ClearAllPoints(); r.bracket:SetPoint("BOTTOMRIGHT", -10, 7)
    r.line3:SetFont(STANDARD_TEXT_FONT, 11, ""); r.line3:SetWordWrap(true)
  end
  r.custom = nil
  r:SetHeight(46)
  r:ClearAllPoints(); r:SetPoint("TOPLEFT", 0, -(r.index - 1) * 50); r:SetPoint("TOPRIGHT", 0, -(r.index - 1) * 50)
  r.icon:ClearAllPoints(); r.icon:SetPoint("LEFT", 7, 0); r.icon:Show()
  r.profit:ClearAllPoints(); r.profit:SetPoint("TOPRIGHT", -10, -7)
  r.name:ClearAllPoints(); r.name:SetPoint("TOPLEFT", r.icon, "TOPRIGHT", 10, 1); r.name:SetPoint("RIGHT", r.tag, "LEFT", -6, 0)
  r.sub:ClearAllPoints(); r.sub:SetPoint("BOTTOMLEFT", r.icon, "BOTTOMRIGHT", 10, -1); r.sub:SetPoint("RIGHT", r, "RIGHT", -104, 0)
  r.lvlBtn:ClearAllPoints(); r.lvlBtn:SetPoint("RIGHT", -9, 0)
  r.line3:SetText(""); r.line3:Hide()
  r.name:SetWordWrap(false); r.sub:SetWordWrap(false)
end
UI.ResetRow = ResetRow

-- a card: name (left of the button) · line 2 · line 3 (full width, wraps)
local function Card(r, hasButton)
  r.custom = true
  r.learnBtn:Hide(); r.dealBtn:Hide(); r.modeBtn:Hide(); r.starBtn:Hide(); r.tag:SetText("")
  r.profit:SetText(""); r.bracket:SetText("")
  r.icon:ClearAllPoints(); r.icon:SetPoint("TOPLEFT", 7, -8)
  -- each line sits under the one before it, so wrapped text pushes the next line down (no overlap)
  r.name:ClearAllPoints(); r.name:SetPoint("TOPLEFT", 49, -8); r.name:SetPoint("RIGHT", r, "RIGHT", hasButton and -124 or -10, 0)
  r.name:SetWordWrap(true)
  r.sub:ClearAllPoints(); r.sub:SetPoint("TOPLEFT", r.name, "BOTTOMLEFT", 0, -5); r.sub:SetPoint("RIGHT", r, "RIGHT", hasButton and -124 or -10, 0)
  r.sub:SetWordWrap(true)
  r.line3:ClearAllPoints(); r.line3:SetPoint("TOPLEFT", r.sub, "BOTTOMLEFT", 0, -6); r.line3:SetPoint("RIGHT", r, "RIGHT", -10, 0)
  r.lvlBtn:ClearAllPoints(); r.lvlBtn:SetPoint("TOPRIGHT", -9, -8)
end

local function FillLevelRow(r, s)
  r.data = s
  if s.kind == "src" then
    local hasBtn = true
    Card(r, hasBtn)
    r.icon:SetTexture(ns.GetItemIcon(s.itemID))
    r.name:SetTextColor(unpack(C.text))
    local b = r.lvlBtn
    if s.vendor then
      r.name:SetText(ItemName(s.itemID) .. "  ×" .. s.qty .. " to buy")
      r.sub:SetText("Sold by vendors" .. (s.buy and (": " .. Money(s.buy) .. " each = " .. Money(s.buy * s.qty)) or "") .. " · " .. ns.Vendor.TypesText(s.itemID))
      r.line3:SetText("")
      if ns.Vendor.MerchantIndex(s.itemID) then b:SetLabel("|cff66d17aBuy " .. s.qty .. "|r"); b:Enable()
      else b:SetLabel("|cff8a8d94At a vendor|r"); b:Disable() end
    else
      local src = ns.Enchant.BestSource(s.itemID, s.qty)
      s.srcLive = src
      local best = src.best
      r.name:SetText(ItemName(s.itemID) .. "  ×" .. s.qty .. " to buy")
      if best then
        r.sub:SetText("|cff66d17aCheapest:|r " .. UI.MatSourceText(best, s.itemID) .. (best.live and " |cff9a9da4(live)|r" or " |cff9a9da4(last scan)|r"))
      else
        r.sub:SetText("No price for it yet — scan the AH")
      end
      r.line3:SetText(UI.SourceDetail(src, s.itemID))
      local p = ns.AH.purchase
      if not ns.AH.IsOpen() then b:SetLabel("|cff8a8d94At the AH|r"); b:Disable()
      elseif not best then b:SetLabel("—"); b:Disable()
      elseif p and p.itemID == best.itemID and p.stage == "confirm" then
        b:SetLabel((p.moved and "|cffeb6161" or "") .. "Confirm " .. Money(p.total) .. (p.moved and "|r" or "")); b:Enable()
      elseif p then b:SetLabel("…"); b:Disable()
      else b:SetLabel("|cff66d17a" .. UI.SourceButton(best) .. "|r"); b:Enable() end
    end
    b:Show()
    r.line3:SetShown(r.line3:GetText() ~= nil and r.line3:GetText() ~= "")
    r:Show()
    return
  end
  if s.kind == "tool" then UI.FillToolRow(r, s) return end
  local fromBank = ns.Inventory.bankOpen and #ns.Enchant.NeedsFromBank(s) > 0
  local crafted = not s.enchant
  Card(r, fromBank or crafted)
  if fromBank then r.lvlBtn:SetLabel("|cff8cbfffTake from bank|r"); r.lvlBtn:Enable(); r.lvlBtn:Show()
  elseif crafted then r.lvlBtn:SetLabel("|cff66d17aMake it…|r"); r.lvlBtn:Enable(); r.lvlBtn:Show()
  else r.lvlBtn:Hide() end
  r.icon:SetTexture(ns.Engine.RecipeIcon({ spellID = s.spellID, itemID = s.itemID }))
  r.name:SetText(s.short .. "  |cffffffff×" .. s.casts .. " casts|r")
  r.name:SetTextColor(unpack(C.text))
  local stretches, points = {}, 0
  for _, rg in ipairs(s.ranges or { { s.from, s.to } }) do stretches[#stretches + 1] = rg[1] .. " to " .. rg[2]; points = points + (rg[2] - rg[1]) end
  local line2 = "Takes your skill from " .. table.concat(stretches, ", then ") .. " (+" .. points .. ")"
  if s.learn then line2 = "|cffe2b54aLearn it first: Enchanting trainer, " .. Money(s.learn) .. "|r · then " .. line2:sub(1, 1):lower() .. line2:sub(2) end
  r.sub:SetText(line2)
  local have, buy = {}, {}
  for _, m in ipairs(s.mats) do
    if (m.inBags or 0) > 0 then have[#have + 1] = m.inBags .. " " .. ItemName(m.itemID) end
    if (m.inBank or 0) > 0 then have[#have + 1] = m.inBank .. " " .. ItemName(m.itemID) .. " |cff8cbfff(in your bank)|r" end
    if (m.inMail or 0) > 0 then have[#have + 1] = m.inMail .. " " .. ItemName(m.itemID) .. " |cfff5cc55(in your mailbox)|r" end
    if m.toBuy > 0 then buy[#buy + 1] = m.toBuy .. " " .. ItemName(m.itemID) end
  end
  r.line3:SetText((#have > 0 and ("|cff66d17aYou have:|r " .. table.concat(have, ", ")) or "|cff9a9da4You have none of the mats|r")
    .. (#buy > 0 and (" · |cfff5cc55To buy:|r " .. table.concat(buy, ", ") .. " (≈ " .. Money(s.cash) .. ", see below)") or " · nothing to buy"))
  r.line3:Show()
  r:Show()
end

-- a rod's mats: { itemID, need, bags, bank, short (still missing after bags+bank) }
function UI.RodMats(itemID)
  local row = UI.RodRow(itemID)
  local list = {}
  for _, r in ipairs(row and ns.RecipeData[row.spellID] and ns.RecipeData[row.spellID].reagents or {}) do
    local bags = ns.GetItemCount(r.itemID) or 0
    local bank = math.max(0, (ns.Inventory.Have(r.itemID) or 0) - bags)
    list[#list + 1] = { itemID = r.itemID, need = r.quantity, bags = bags, bank = bank, short = math.max(0, r.quantity - bags - bank) }
  end
  return list, row
end

-- a needed rod's button: take one from the bank if you have one there, otherwise open its recipe
function UI.ToolAction(t)
  local id = t.itemID
  local bags = ns.GetItemCount(id) or 0
  local bank = (ns.Inventory.Have(id) or 0) - bags
  if bags > 0 then return { label = "|cff66d17aIn your bags|r" } end
  if bank > 0 and ns.Inventory.bankOpen then
    return { label = "|cff8cbfffTake from bank|r", run = function() ns.Enchant.CancelPick(true); ns.Inventory.TakeFromBank(id, 1) end }
  end
  local row = UI.RodRow(id)
  if not row then return { label = "|cff8a8d94—|r" } end
  return { label = "|cff66d17aMake it…|r", run = function() UI.OpenRecipe(row, 1) end }
end

-- hovering a rod card (Enchanting › Level up): the rod itself, then what the button does
function UI.ToolTooltip(owner, t)
  GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
  if GameTooltip.SetItemByID then pcall(GameTooltip.SetItemByID, GameTooltip, t.itemID) else GameTooltip:AddLine(t.name or ItemName(t.itemID)) end
  GameTooltip:AddLine(" ")
  GameTooltip:AddLine("Moe Money Crafts", 0.89, 0.71, 0.29)
  GameTooltip:AddLine("Needed: unlocks " .. (t.short or "the next enchants") .. ". Bind on pickup — you make it yourself.", 1, 1, 1, true)
  local a = UI.ToolAction(t)
  if a.run then GameTooltip:AddLine("The button: " .. (a.label or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""), 0.6, 0.6, 0.6, true) end
  GameTooltip:Show()
end

function UI.FillToolRow(r, t)
  Card(r, true)
  r.icon:SetTexture(ns.GetItemIcon(t.itemID))
  r.name:SetText(t.name .. "  |cff9a9da4— needed|r")
  r.name:SetTextColor(unpack(C.text))
  local mats, row = UI.RodMats(t.itemID)
  local cost = row and row.cost
  r.sub:SetText("Unlocks " .. t.short .. " · bind on pickup, so you make it" .. (cost and (" (mats ≈ " .. Money(cost) .. ")") or "")
    .. ((row and not row.known) and (" · |cffe2b54alearn it first" .. (row.learn and row.learn.price and (", " .. Money(row.learn.price)) or "") .. "|r") or ""))
  local lines = {}
  for _, m in ipairs(mats) do
    local state
    if m.bags >= m.need then state = "|cff66d17ain bags|r"
    elseif m.bags + m.bank >= m.need then state = "|cff8cbfff" .. (m.need - m.bags) .. " in your bank|r"
    else state = "|cfff5cc55" .. m.short .. " to buy|r" .. ((m.bags + m.bank) > 0 and (" (have " .. (m.bags + m.bank) .. ")") or "") end
    lines[#lines + 1] = m.need .. " " .. ItemName(m.itemID) .. " — " .. state
  end
  r.line3:SetText((#lines > 0 and (table.concat(lines, "\n") .. "\n") or "")
    .. "|cff9a9da4Make it… opens its recipe: buy each mat or take it from the bank, then Start.|r")
  r.line3:Show()
  local a = UI.ToolAction(t)
  r.lvlBtn:SetLabel(a.label)
  if a.run then r.lvlBtn:Enable() else r.lvlBtn:Disable() end
  r.lvlBtn:Show()
  r:Show()
end

-- the first mat of a step you still have to buy
function UI.LevelNextBuy(s)
  for _, m in ipairs(s.mats or {}) do if m.toBuy > 0 then return m end end
end

-- a mat row's button at the AH: buy the cheaper way — the green (one at a time) or the mats
function UI.LevelRowClicked(s)
  if s and s.casts then
    if ns.Inventory.bankOpen and #ns.Enchant.NeedsFromBank(s) > 0 then ns.Enchant.TakeStepFromBank(s) return end
    if not s.enchant then -- a crafted item (wand, oil): its recipe panel, like every other craft
      UI.OpenRecipe(ns.Engine.Row(ns.Enchant.LINE, s.spellID, ns.Professions.Skill(ns.Enchant.LINE) or 0), s.casts)
    end
    return
  end
  if s and s.kind == "tool" then
    local a = UI.ToolAction(s)
    if a and a.run then a.run() end
    return
  end
  if s and s.kind == "src" and s.vendor then
    if ns.Vendor.MerchantIndex(s.itemID) and ns.Vendor.Buy(s.itemID, s.qty) then ns.Print("Bought " .. s.qty .. " " .. ItemName(s.itemID) .. ".") end
    return
  end
  if not (s and s.kind == "src" and ns.AH.IsOpen()) then return end
  local src = s.srcLive or ns.Enchant.BestSource(s.itemID, s.qty)
  UI.BuySource(src.best)
end

function UI.RefreshLevelUp()
  local X = ns.Enchant
  main.switch:Hide(); main.switchNote:Hide(); main.undercut:Hide(); main.shop:Hide()
  local y = -138
  if main.banner:IsShown() then
    main.banner:ClearAllPoints()
    main.banner:SetPoint("TOPLEFT", 14, y); main.banner:SetPoint("TOPRIGHT", -14, y)
    y = y - 54
  end
  local route = X.Route()
  lvlRoute = route
  local L = main.lvl
  L:ClearAllPoints(); L:SetPoint("TOPLEFT", 14, y); L:Show()
  if #route.steps == 0 then
    L.summary:SetText("No skill-ups left from what you know."); L.summary2:SetText("")
  else
    L.summary:SetText(string.format("%d to %d: |cffffffff%d casts|r · |cfff5cc55%s to buy|r%s",
      route.from, route.to, route.casts, Money(route.cash), route.learn > 0 and (" · " .. Money(route.learn) .. " to learn") or ""))
    L.summary2:SetText("Uses " .. Money(route.owned) .. " of mats you already have")
  end
  -- practice items + the key
  local nxt = X.NextCast(route)
  local parts = {}
  local slots = {}
  for _, s in ipairs(route.steps) do if s.enchant and s.slot and not slots[s.slot] then slots[s.slot] = true; parts[#parts + 1] = s.slot end end
  local lines = {}
  for _, slot in ipairs(parts) do
    local loc = X.PracticeLocation(slot)
    lines[#lines + 1] = slot .. ": " .. (loc and ("|cff66d17a" .. (loc.name or "item") .. "|r") or "|cff9a9da4not picked|r")
  end
  L.items:SetText(#lines > 0 and ("Practice items — " .. table.concat(lines, " · ")) or "")
  local needPick = nxt and nxt.enchant and not X.PracticeLocation(nxt.slot)
  local windowOpen = not ns.Professions.CanCraft or ns.Professions.CanCraft(X.LINE)
  local status
  L.pick:SetLabel(X.Picking() and "Cancel" or "Change item")
  if X.Picking() then
    L.go:SetLabel("Click the " .. X.Picking():lower() .. " to practise on  ·  |cff9a9da4click here to cancel|r"); L.go:Enable()
    status = "|cff8cbfffOpen your bags (B) or character panel (C) and click it. Clicking anything else just cancels — nothing gets stuck.|r"
  elseif X.pendingYes then
    L.go:SetLabel("|cfff5cc55Yes — replace the enchant (press again)|r"); L.go:Enable()
    status = "|cfff5cc55The game asks to replace the enchant — press again (button or key) for Yes.|r"
  elseif needPick then
    L.go:SetLabel("|cff8cbfffChoose your " .. nxt.slot:lower() .. " to practise on|r"); L.go:Enable()
    status = "|cff8cbfffPick the item once — after that it's one press per enchant.|r"
  elseif nxt and not windowOpen then
    L.go:SetLabel("|cff8a8d94Open your Enchanting window|r"); L.go:Disable()
    status = "|cff9a9da4The game only enchants with the Enchanting window open (K).|r"
  elseif nxt then
    L.go:SetLabel("|cff66d17aPractise: " .. nxt.short .. "|r  ·  " .. nxt.casts .. " left"); L.go:Enable()
    status = "|cff66d17aOne press (button or practise key) per enchant. When it asks to replace, press again for Yes.|r"
  else
    L.go:SetLabel("|cfff5cc55" .. (X.Blocker(route) or "Nothing to cast") .. "|r"); L.go:Disable()
  end
  local first = route.steps[1]
  L.go.learnStep = nil
  if not nxt and not X.Picking() and not X.pendingYes and first and first.learn then
    L.go.learnStep = first
    local t = ns.Professions.NearestTrainer(X.LINE)
    L.go:Enable()
    status = t and ("|cff8cbfffClick for a waypoint to the nearest Enchanting trainer: " .. t.name .. (t.visited and "" or (t.title and (", " .. t.title) or "")) .. " (" .. (UI.ZoneName and UI.ZoneName(t.mapID) or "?") .. ").|r")
      or "|cff9a9da4No trainer location known yet — once you talk to one, MMC remembers where it stands.|r"
  end
  -- the first step's mats are in the bank: the bar takes them out (bank open) or says to open the bank
  L.go.bankStep = nil
  if not nxt and not (first and first.learn) and not X.Picking() and not X.pendingYes and first and #X.NeedsFromBank(first) > 0 then
    L.go.bankStep = first
    local bits = {}
    for _, m in ipairs(X.NeedsFromBank(first)) do bits[#bits + 1] = m.count .. " " .. ItemName(m.itemID) end
    if ns.Inventory.bankOpen then
      L.go:SetLabel("|cff8cbfffTake " .. table.concat(bits, ", ") .. " from the bank|r"); L.go:Enable()
      status = "|cff8cbfffClick (or your practise key) — it moves exactly what this step needs into your bags.|r"
    else
      L.go:SetLabel("|cff8a8d94" .. table.concat(bits, ", ") .. " is in your bank|r"); L.go:Enable()
      status = "|cff9a9da4Open your bank, then click this bar — it takes it out for you.|r"
    end
  end
  L.status:SetText(status or "")
  L.go.step = nxt
  -- a needed rod gets its own card (make / buy / take from bank); other notes stay as text
  local notes, toolRows = {}, {}
  for _, t in ipairs(route.tools or {}) do
    local id = UI.RodByName(t.name)
    if id then toolRows[#toolRows + 1] = { kind = "tool", itemID = id, name = t.name, short = t.short }; t.carded = true end
  end
  for _, n in ipairs(route.notes) do
    local tool = n:match("^Needs (.-) —")
    local carded = false
    for _, t in ipairs(route.tools or {}) do if t.carded and t.name == tool then carded = true end end
    if not carded then notes[#notes + 1] = n end
  end
  L.notes:SetText(table.concat(notes, "\n"))
  -- stack: summary › button › status › practice items (+ Change item) › notes — each below the last, as tall as its text
  local function SH(fs, d) local v = fs:GetStringHeight(); return (type(v) == "number" and v > 0) and v or d end
  local ly = -(SH(L.summary, 14) + (L.summary2:GetText() ~= "" and (3 + SH(L.summary2, 12)) or 0) + 6)
  local gh = math.max(30, math.ceil(SH(L.go.label, 14) + 14))
  L.go:SetHeight(gh)
  L.go:ClearAllPoints(); L.go:SetPoint("TOPLEFT", 0, ly); ly = ly - gh - 4
  L.status:ClearAllPoints(); L.status:SetPoint("TOPLEFT", 0, ly); L.status:SetPoint("TOPRIGHT", 0, ly)
  if L.status:GetText() ~= "" then ly = ly - SH(L.status, 12) - 6 end
  L.pick:ClearAllPoints(); L.pick:SetPoint("TOPRIGHT", 0, ly + 2)
  L.items:ClearAllPoints(); L.items:SetPoint("TOPLEFT", 0, ly - 2); L.items:SetPoint("TOPRIGHT", -96, ly - 2)
  ly = ly - math.max(22, SH(L.items, 12) + 6)
  L.notes:ClearAllPoints(); L.notes:SetPoint("TOPLEFT", 0, ly); L.notes:SetPoint("TOPRIGHT", 0, ly)
  if #notes > 0 then ly = ly - SH(L.notes, 14) - 4 end
  L:SetHeight(-ly)
  -- rows: route steps, then where to get the mats you'd buy
  local rows = {}
  -- a rod you need comes first: it unlocks recipes in the route
  for _, t in ipairs(toolRows) do rows[#rows + 1] = t end
  for _, s in ipairs(route.steps) do rows[#rows + 1] = s end
  for _, src in ipairs(X.MatSources(route)) do src.kind = "src"; rows[#rows + 1] = src end
  local cy = 0
  for i, r in ipairs(main.rows) do
    if rows[i] then
      FillLevelRow(r, rows[i])
      -- as tall as its text: top pad + name + sub + line 3 + bottom pad (the button needs 42 at least)
      local function H(fs, d) local v = fs:GetStringHeight(); return (type(v) == "number" and v > 0) and v or d end
      local h = 8 + H(r.name, 16) + 5 + H(r.sub, 14) + (r.line3:IsShown() and (6 + H(r.line3, 14)) or 0) + 12
      h = math.max(r.lvlBtn:IsShown() and 46 or 40, math.ceil(h))
      r:SetHeight(h)
      r:ClearAllPoints(); r:SetPoint("TOPLEFT", 0, -cy); r:SetPoint("TOPRIGHT", 0, -cy)
      cy = cy + h + 6
    else r.data = nil; r:Hide() end
  end
  -- at the AH: read the live listings of the mats you'd buy and of their cheapest greens
  if ns.AH.IsOpen() then
    local ids = {}
    for _, src in ipairs(rows) do
      if src.kind == "src" and src.src then UI.SourceIDs(src.src, ids) end

    end
    if #ids > 0 then ns.AH.Search(ids) end
  end
  local listY = y + ly - 6
  main.scroll:ClearAllPoints()
  main.scroll:SetPoint("TOPLEFT", 14, listY)
  main.scroll:SetPoint("BOTTOMRIGHT", -14, 30)
  main.content:SetHeight(math.max(1, cy))
  -- wrapped text measures right only once the frame has its final width: lay out once more, next frame
  if not UI.levelSecondPass then
    UI.levelSecondPass = true
    C_Timer.After(0, function() if UI.IsShown() and state.tab == "levelup" then UI.Refresh() end; UI.levelSecondPass = false end)
  end
  if UI.lastListKey ~= "levelup" then main.scroll:SetVerticalScroll(0); UI.lastListKey = "levelup" end
  UI.UpdateThumb()
  main.footer:SetText("Practise key: Esc › Options › Key Bindings › Moe Money Crafts › practise")
end

function UI.LevelTooltip(owner, s)
  GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
  if s.kind == "src" then
    GameTooltip:AddLine(ItemName(s.itemID) .. " ×" .. s.qty .. " — the cheapest way to get it")
    local src = s.srcLive or (s.src) or {}
    for i, o in ipairs(src.options or {}) do
      GameTooltip:AddLine((i == 1 and "|cff66d17a" or "|cffa0a0a0") .. UI.MatSourceText(o, s.itemID) .. "|r", 1, 1, 1, true)
      if o.kind == "de" then
        GameTooltip:AddLine("   " .. OddsText(o.odds) .. (o.practical and "" or "  (not practical: " .. o.greens .. " greens" .. (o.listed and (", " .. o.listed .. " listed") or "") .. ")"), 0.7, 0.7, 0.7, true)
      end
    end
    GameTooltip:AddLine("Disenchanting counts only the mat you want — the rest is a bonus you keep. Greater and Lesser essences turn into each other 3 : 1 (right-click).", 0.6, 0.6, 0.6, true)
    GameTooltip:AddLine(ns.AH.IsOpen() and "The button buys the cheapest way (quote, then confirm)." or "Open the auction house: the button lights up with live prices.", 0.6, 0.6, 0.6, true)
  else
    GameTooltip:AddLine(s.short)
    local desc = s.enchant and ns.Enchant.Description(s.spellID)
    if desc then GameTooltip:AddLine(desc, 1, 0.82, 0, true) end
    GameTooltip:AddDoubleLine("Skill", s.from .. " › " .. s.to, 1, 1, 1, 1, 1, 1)
    GameTooltip:AddDoubleLine("Casts (expected)", tostring(s.casts), 1, 1, 1, 1, 1, 1)
    for _, m in ipairs(s.mats) do
      GameTooltip:AddDoubleLine("   " .. m.need .. "× " .. ItemName(m.itemID), (m.fromBags > 0 and (m.fromBags .. " yours") or "")
        .. (m.toBuy > 0 and ((m.fromBags > 0 and " + " or "") .. m.toBuy .. " to buy (" .. Money(m.unit) .. ")") or ""), 0.8, 0.8, 0.8, 0.8, 0.8, 0.8)
    end
    if s.learn then GameTooltip:AddLine("Learn it at your Enchanting trainer first (" .. Money(s.learn) .. ").", 0.89, 0.71, 0.29, true) end
    GameTooltip:AddLine("Cheapest per skill point at today's prices — what you already carry costs nothing extra. Yellow/green recipes take more than one cast per point.", 0.6, 0.6, 0.6, true)
    if ns.AH.IsOpen() and UI.LevelNextBuy(s) then GameTooltip:AddLine("Click Buy: quote first, click again to confirm (stops itself if the price jumps over 10%).", 0.6, 0.6, 0.6, true) end
  end
  GameTooltip:Show()
end

ns.On("PurchaseChanged", function() if UI.IsShown() and state.tab == "levelup" then UI.Refresh() end end)
ns.On("LadderUpdated", function() if UI.IsShown() and state.tab == "levelup" then UI.Refresh() end end)

UI.Kit = { C = C, DIFF = DIFF, Paint = Paint, Text = Text, Button = Button, Money = Money, SignedMoney = SignedMoney, ItemName = ItemName }

-- reopen the full window on a recipe (from the tracker)
function UI.ShowRecipe(line, spellID, qty)
  if Busy("open", function() UI.ShowRecipe(line, spellID, qty) end) then return end
  if not main then BuildMain() end
  if not main:IsShown() then UI.Toggle() end -- (beside the crafting window when that's open)
  state.line = line
  local skill = ns.Professions.Skill(line) or 0
  state.row = ns.Engine.Row(line, spellID, skill)
  state.qty = qty or ns.DEFAULT_BATCH
  UI.Refresh()
  UI.ShowCraft()
end

function UI.HideAll()
  if Busy("hideAll", UI.HideAll) then return end
  -- the box at the bottom and the batch across the top don't get in each other's way: it stays, up to date
  if main and main:IsShown() and UI.bottom and ns.db.strip ~= false then
    if craft then craft:Hide() end
    UI.BatchChanged()
    return
  end
  if main and main:IsShown() then main:Hide() end
end

-- ---------------------------------------------------------------- shrink while moving
-- The window gets out of the way while you run and comes back when you stop.
local shrunk
ns.RegisterEvent("PLAYER_STARTED_MOVING", function()
  if ns.db.shrink == false or InCombatLockdown() or not (main and main:IsShown()) then return end
  shrunk = { craft = craft and craft:IsShown(), docked = UI.docked }
  UI.shrinking = true
  main:Hide()
  UI.shrinking = false
end)
ns.RegisterEvent("PLAYER_STOPPED_MOVING", function()
  if not shrunk then return end
  C_Timer.After(0.25, function()
    if not shrunk or (IsPlayerMoving and IsPlayerMoving()) or InCombatLockdown() then return end
    local s = shrunk
    shrunk = nil
    -- only come back to the same place: docked windows only while the profession is still open
    if s.docked ~= UI.docked then return end
    main:Show()
    UI.Refresh()
    if s.craft and craft then UI.PlaceCraft(); craft:Show(); UI.RefreshCraft() end
  end)
end)
-- the window was closed for real (× / Escape / profession closed): don't bring it back on stop
function UI.ForgetShrink() shrunk = nil end

ns.On("ShrinkToggle", function()
  ns.db.shrink = (ns.db.shrink == false)
  ns.Print("Hide while moving " .. (ns.db.shrink and "on" or "off") .. ".")
end)

-- ---------------------------------------------------------------- Suit Up
-- Gear a friend: level, class, one-click lean → the best craftable piece per armor slot, what it costs, who makes it.
local suit
local SUIT_W, SUIT_ROW = 600, 54
local suitChoice = {} -- [slot key] = spellID you picked from that slot's list
local suitPicker
local function SuitSettings()
  ns.db.suit = ns.db.suit or {}
  local s = ns.db.suit
  s.level = s.level or 15
  s.class = s.class or "DRUID"
  s.lean = s.lean or {}
  return s
end
function UI.SuitStatText(stats)
  local order = { "ITEM_MOD_STRENGTH_SHORT", "ITEM_MOD_AGILITY_SHORT", "ITEM_MOD_STAMINA_SHORT", "ITEM_MOD_INTELLECT_SHORT",
    "ITEM_MOD_SPIRIT_SHORT", "ITEM_MOD_ATTACK_POWER_SHORT", "ITEM_MOD_SPELL_POWER_SHORT", "ITEM_MOD_SPELL_DAMAGE_DONE_SHORT",
    "ITEM_MOD_SPELL_HEALING_DONE_SHORT", "ITEM_MOD_DEFENSE_SKILL_RATING_SHORT" }
  local t = {}
  for _, k in ipairs(order) do
    local v = stats and tonumber(stats[k])
    if v and v ~= 0 then t[#t + 1] = "+" .. v .. " " .. ns.Engine.SUIT_STAT_SHORT[k] end
  end
  local armor = stats and tonumber(stats.RESISTANCE0_NAME)
  if armor and armor > 0 then t[#t + 1] = armor .. " armor" end
  return #t > 0 and table.concat(t, " ") or "no stats"
end
local function ItemLink(id)
  local ok, name, link = pcall(ns.GetItemInfo, id)
  return ok and link or nil
end

local function SuitTooltip(owner, c)
  if not c then return end
  GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
  UI.SetItemQuiet(c.itemID)
  GameTooltip:AddLine(" ")
  GameTooltip:AddLine("Suit Up", 0.89, 0.71, 0.29)
  local row = ns.Engine.Row(c.line, c.spellID, ns.Professions.Skill(c.line) or 0)
  for _, m in ipairs(row.mats or {}) do
    GameTooltip:AddDoubleLine("  " .. m.qty .. "× " .. ItemName(m.itemID), m.unit and Money(m.unit * m.qty) or "?", 0.85, 0.85, 0.85, 1, 1, 1)
  end
  GameTooltip:AddDoubleLine("  Mats", c.cost and Money(c.cost) or "not priced yet", 1, 1, 1, 1, 1, 1)
  if c.known then
    GameTooltip:AddLine(c.mine and "You can make it." or (c.who .. " can make it."), 0.4, 0.82, 0.48, true)
  else
    GameTooltip:AddLine("Nobody knows it yet — learn it first:", 0.96, 0.8, 0.33, true)
    for i, l in ipairs(c.learn and UI.HowToGet(c.learn, 2) or {}) do
      if i > 4 then break end
      GameTooltip:AddLine("  " .. l[1] .. ((l[2] and l[2] ~= "") and ("  " .. l[2]) or ""), 0.8, 0.8, 0.8, true)
    end
  end
  GameTooltip:AddLine("Shift-click: put its link in chat.", 0.6, 0.6, 0.6)
  GameTooltip:Show()
end

function UI.RefreshSuit()
  if not (suit and suit:IsShown()) then return end
  local st = SuitSettings()
  local cls = ns.Engine.SuitClass(st.class)
  if not suit.level:HasFocus() then suit.level:SetText(st.level) end
  suit.class.label:SetText(cls.name)
  for i, b in ipairs(suit.leans) do
    local l = cls.leans[i]
    if l then
      b.key = l.key
      b:SetLabel(l.label); b:SetWidth(math.max(80, (b.label:GetStringWidth() or 60) + 20)); b:Show()
      if i > 1 then b:ClearAllPoints(); b:SetPoint("LEFT", suit.leans[i - 1], "RIGHT", 4, 0) end
      local on = (st.lean[cls.key] or cls.leans[1].key) == l.key
      b:SetBackdropColor(unpack(on and C.rowHover or C.row)); b:SetTint(on and C.accent or nil)
      b.label:SetTextColor(unpack(on and C.text or C.dim))
    else b:Hide() end
  end
  local res = ns.Engine.SuitUp(st.level, cls.key, st.lean[cls.key])
  suit.result = res
  -- a piece you picked from a slot's list replaces the automatic pick (until level, class or lean change)
  for _, s in ipairs(res.slots) do
    local want = suitChoice[s.slot.key]
    if want then
      for _, o in ipairs(s.options or {}) do
        if o.spellID == want then s.pick, s.upgrade, s.chosen = ns.Engine.SuitDetail(o), nil, true end
      end
    end
  end
  local total, made = 0, 0
  for i, r in ipairs(suit.rows) do
    local s = res.slots[i]
    local c = s and s.pick
    r.slotText:SetText(s and s.slot.label or "")
    r.data = c
    if c then
      r.icon:SetTexture(ns.GetItemIcon(c.itemID)); r.icon:Show()
      local qc = ITEM_QUALITY_COLORS and c.quality and ITEM_QUALITY_COLORS[c.quality]
      r.name:SetText((qc and qc.hex or "|cffffffff") .. ItemName(c.itemID) .. "|r")
      local who = c.known and (c.mine and "|cff66d17ayou|r" or ("|cff8cbfff" .. c.who .. "|r")) or "|cfff5cc55learnable|r"
      r.sub:SetText((c.level > 0 and ("lvl " .. c.level) or "any level") .. " · " .. UI.SuitStatText(c.stats) .. " · " .. who
        .. (s.chosen and "  |cffe2b54a· your pick|r" or ""))
      local u = s.upgrade
      r.up:SetText(u and ("|cff9a9da4better if learned:|r " .. ItemName(u.itemID) .. "  |cff9a9da4" .. UI.SuitStatText(u.stats) .. "|r") or "")
      r.cost:SetText(c.cost and Money(c.cost) or "|cff9a9da4?|r")
      if c.cost then total = total + c.cost end
      if c.known and c.mine then made = made + 1 end
    else
      r.icon:Hide()
      r.name:SetText("|cff9a9da4nothing craftable at " .. st.level .. "|r")
      r.sub:SetText(s and s.next and ("|cff9a9da4next: " .. ItemName(s.next.itemID) .. " at level " .. s.next.level .. "|r") or "")
      r.up:SetText(""); r.cost:SetText("")
    end
    r:Show()
  end
  suit.total:SetText("Total ≈ " .. Money(total) .. ((res.pending or 0) > 0 and ("  |cff9a9da4(loading items…)|r") or ""))
  suit.batch:SetEnabled(made > 0)
  if (res.pending or 0) > 0 and not suit.waiting then -- one timer at a time
    suit.waiting = true
    C_Timer.After(1, function() suit.waiting = nil; UI.RefreshSuit() end)
  end
end

-- a slot's list: every piece that fits, what your characters can make first (best first), then ones to learn
local PICK_MAX, PICK_ROW = 12, 38
local function BuildSuitPicker()
  local p = CreateFrame("Frame", nil, suit, "BackdropTemplate")
  p:SetSize(430, 40)
  p:SetFrameStrata("DIALOG")
  Paint(p, C.bg, C.accent)
  p.title = Text(p, 13, C.accent)
  p.title:SetPoint("TOPLEFT", 10, -8); p.title:SetPoint("RIGHT", p, "RIGHT", -34, 0)
  local x = Button(p, 22, 22, "×", 14)
  x:SetPoint("TOPRIGHT", -6, -6)
  x:SetScript("OnClick", function() p:Hide() end)
  p.buttons = {}
  for i = 1, PICK_MAX do
    local b = CreateFrame("Button", nil, p, "BackdropTemplate")
    b:SetSize(414, PICK_ROW - 2)
    b:SetPoint("TOPLEFT", 8, -32 - (i - 1) * PICK_ROW)
    Paint(b, C.row, C.row)
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetSize(26, 26); b.icon:SetPoint("LEFT", 5, 0); b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    b.name = Text(b, 12, C.text)
    b.name:SetPoint("TOPLEFT", 38, -4); b.name:SetPoint("RIGHT", b, "RIGHT", -70, 0); b.name:SetWordWrap(false)
    b.sub = Text(b, 11, C.dim)
    b.sub:SetPoint("BOTTOMLEFT", 38, 4); b.sub:SetPoint("RIGHT", b, "RIGHT", -6, 0); b.sub:SetWordWrap(false)
    b.cost = Text(b, 12, C.text, "RIGHT")
    b.cost:SetPoint("TOPRIGHT", -6, -4)
    b:SetScript("OnEnter", function(self) self:SetBackdropColor(unpack(C.rowHover)); SuitTooltip(self, self.data) end)
    b:SetScript("OnLeave", function(self) self:SetBackdropColor(unpack(C.row)); GameTooltip:Hide() end)
    b:SetScript("OnClick", function(self)
      if not (self.data and p.slotKey) then return end
          suitChoice[p.slotKey] = self.data.spellID
      p:Hide()
      UI.RefreshSuit()
    end)
    p.buttons[i] = b
  end
  p:Hide()
  suitPicker = p
end
function UI.SuitPickerFrame() return suitPicker end
function UI.HideSuitPicker() if suitPicker then suitPicker:Hide() end end
function UI.ToggleSuitPicker(row)
  if not suitPicker then BuildSuitPicker() end
  local p = suitPicker
  local s = suit.result and suit.result.slots[row.index]
  if not s or (p:IsShown() and p.slotKey == s.slot.key) then p:Hide(); return end
  p.slotKey = s.slot.key
  local opts = s.options or {}
  local nKnown = 0
  for _, o in ipairs(opts) do if o.known then nKnown = nKnown + 1 end end
  p.title:SetText(s.slot.label .. "  |cff9a9da4" .. #opts .. " that fit · " .. nKnown .. " you can make · click one to use it|r")
  local shown = 0
  for i, b in ipairs(p.buttons) do
    local o = opts[i]
    b.data = o
    if o then
      ns.Engine.SuitDetail(o)
      shown = i
      b.icon:SetTexture(ns.GetItemIcon(o.itemID))
      local qc = ITEM_QUALITY_COLORS and o.quality and ITEM_QUALITY_COLORS[o.quality]
      local cur = s.pick and s.pick.spellID == o.spellID
      b.name:SetText((cur and "|cffe2b54a» |r" or "") .. (qc and qc.hex or "|cffffffff") .. ItemName(o.itemID) .. "|r")
      local who = o.known and (o.mine and "|cff66d17ayou|r" or ("|cff8cbfff" .. o.who .. "|r")) or "|cfff5cc55learn it|r"
      b.sub:SetText((o.level > 0 and ("lvl " .. o.level) or "any level") .. " · " .. UI.SuitStatText(o.stats) .. " · " .. who)
      b.cost:SetText(o.cost and Money(o.cost) or "|cff9a9da4?|r")
      b:Show()
    else b:Hide() end
  end
  if shown == 0 then
    p.title:SetText(s.slot.label .. "  |cff9a9da4nothing fits at this level|r")
  end
  p:SetHeight(40 + shown * PICK_ROW)
  p:ClearAllPoints()
  p:SetPoint("TOPLEFT", row, "TOPRIGHT", 18, 0)
  p:Show()
end

local function BuildSuit()
  suit = CreateFrame("Frame", "MoeMoneyCraftsSuitUp", UIParent, "BackdropTemplate")
  suit:SetSize(SUIT_W, 160 + #ns.Engine.SUIT_SLOTS * SUIT_ROW)
  suit:SetScale(ns.Scale())
  suit:SetFrameStrata("HIGH")
  suit:SetClampedToScreen(true)
  suit:SetMovable(true); suit:EnableMouse(true); suit:RegisterForDrag("LeftButton")
  suit:SetScript("OnDragStart", suit.StartMoving)
  suit:SetScript("OnDragStop", suit.StopMovingOrSizing)
  Paint(suit, C.bg, C.border)
  suit:SetPoint("CENTER", UIParent, "CENTER", 120, 40)
  tinsert(UISpecialFrames, "MoeMoneyCraftsSuitUp")
  local title = Text(suit, 17, C.accent)
  title:SetPoint("TOPLEFT", 16, -14)
  title:SetText("Suit Up  |cff9a9da4— Tactical.|r")
  local close = Button(suit, 26, 26, "×", 16)
  close:SetPoint("TOPRIGHT", -10, -10)
  close:SetScript("OnClick", function() suit:Hide() end)
  local sub = Text(suit, 12, C.dim)
  sub:SetPoint("TOPLEFT", 16, -36); sub:SetPoint("RIGHT", suit, "RIGHT", -16, 0)
  sub:SetWordWrap(true)
  sub:SetText("The best armor your characters can craft for a friend's level, class and lean.")

  -- level · class · lean
  local lvlLabel = Text(suit, 13, C.text)
  lvlLabel:SetPoint("TOPLEFT", 16, -64); lvlLabel:SetText("Level")
  local box = CreateFrame("EditBox", nil, suit, "BackdropTemplate")
  box:SetSize(40, 24); box:SetPoint("LEFT", lvlLabel, "RIGHT", 6, 0)
  Paint(box, C.panel, C.border)
  box:SetFont(FONT, 13, ""); box:SetJustifyH("CENTER"); box:SetAutoFocus(false); box:SetNumeric(true); box:SetMaxLetters(2)
  local function SetLevel(self)
    local n = tonumber(self:GetText())
    if n and n >= 1 and n ~= SuitSettings().level then SuitSettings().level = math.min(60, n); wipe(suitChoice); UI.HideSuitPicker() end
    UI.RefreshSuit()
  end
  box:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
  box:SetScript("OnEditFocusLost", SetLevel)
  box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  suit.level = box
  local prev = Button(suit, 22, 24, "<", 13)
  prev:SetPoint("LEFT", box, "RIGHT", 14, 0)
  local cbtn = Button(suit, 90, 24, "", 13)
  cbtn:SetPoint("LEFT", prev, "RIGHT", 2, 0)
  local nextb = Button(suit, 22, 24, ">", 13)
  nextb:SetPoint("LEFT", cbtn, "RIGHT", 2, 0)
  local function Step(d)
    local st, list = SuitSettings(), ns.Engine.SUIT_CLASSES
    local i = 1
    for k, c in ipairs(list) do if c.key == st.class then i = k end end
    st.class = list[(i - 1 + d) % #list + 1].key
    wipe(suitChoice); UI.HideSuitPicker()
    UI.RefreshSuit()
  end
  prev:SetScript("OnClick", function() Step(-1) end)
  nextb:SetScript("OnClick", function() Step(1) end)
  cbtn:SetScript("OnClick", function(_, mouse) Step(mouse == "RightButton" and -1 or 1) end)
  suit.class = cbtn
  suit.leans = {}
  for i = 1, 3 do
    local b = Button(suit, 90, 24, "", 12)
    if i == 1 then b:SetPoint("LEFT", nextb, "RIGHT", 14, 0) end
    b:SetScript("OnClick", function(self)
      local st = SuitSettings()
      st.lean[st.class] = self.key
      wipe(suitChoice); UI.HideSuitPicker()
      UI.RefreshSuit()
    end)
    suit.leans[i] = b
  end

  -- one row per slot
  suit.rows = {}
  for i = 1, #ns.Engine.SUIT_SLOTS do
    local r = CreateFrame("Button", nil, suit, "BackdropTemplate")
    r:SetSize(SUIT_W - 28, SUIT_ROW - 4)
    r:SetPoint("TOPLEFT", 14, -98 - (i - 1) * SUIT_ROW)
    Paint(r, C.row, C.row)
    r.slotText = Text(r, 12, C.dim)
    r.slotText:SetPoint("LEFT", 8, 0); r.slotText:SetWidth(66)
    r.icon = r:CreateTexture(nil, "ARTWORK")
    r.icon:SetSize(30, 30); r.icon:SetPoint("LEFT", 76, 0); r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    r.name = Text(r, 13, C.text)
    r.name:SetPoint("TOPLEFT", 116, -5); r.name:SetPoint("RIGHT", r, "RIGHT", -90, 0)
    r.sub = Text(r, 11, C.dim)
    r.sub:SetPoint("TOPLEFT", r.name, "BOTTOMLEFT", 0, -2); r.sub:SetPoint("RIGHT", r, "RIGHT", -8, 0)
    r.up = Text(r, 11, C.dim)
    r.up:SetPoint("TOPLEFT", r.sub, "BOTTOMLEFT", 0, -2); r.up:SetPoint("RIGHT", r, "RIGHT", -8, 0)
    r.name:SetWordWrap(false); r.sub:SetWordWrap(false); r.up:SetWordWrap(false)
    r.cost = Text(r, 13, C.text, "RIGHT")
    r.cost:SetPoint("TOPRIGHT", -8, -6)
    r:SetScript("OnEnter", function(self) self:SetBackdropColor(unpack(C.rowHover)); SuitTooltip(self, self.data) end)
    r:SetScript("OnLeave", function(self) self:SetBackdropColor(unpack(C.row)); GameTooltip:Hide() end)
    r.index = i
    r:SetScript("OnClick", function(self)
      local c = self.data
      if c and IsShiftKeyDown() then
        local link = ItemLink(c.itemID)
        if link and ChatEdit_InsertLink then ChatEdit_InsertLink(link) end
        return
      end
      UI.ToggleSuitPicker(self)
    end)
    suit.rows[i] = r
  end

  -- total · batch the ones you can make · put the links in chat
  local y = -98 - #ns.Engine.SUIT_SLOTS * SUIT_ROW - 8
  suit.total = Text(suit, 14, C.text)
  suit.total:SetPoint("TOPLEFT", 18, y - 6)
  local link = Button(suit, 110, 26, "Link to chat", 12)
  link:SetPoint("TOPRIGHT", -14, y)
  link:SetScript("OnClick", function()
    local links = {}
    for _, s in ipairs(suit.result and suit.result.slots or {}) do
      local l = s.pick and ItemLink(s.pick.itemID)
      if l then links[#links + 1] = l end
    end
    -- a chat line holds 255 characters: as many links as fit; shift-click rows for the rest
    local text, shown = "", 0
    for _, l in ipairs(links) do
      if #text + #l + 1 > 250 then break end
      text = text .. (text == "" and "" or " ") .. l; shown = shown + 1
    end
    if shown == 0 then return end
    if ChatFrame_OpenChat then ChatFrame_OpenChat(text) end
    if shown < #links then ns.Print("Chat fits " .. shown .. " links at a time — shift-click a row to add the others.") end
  end)
  local batch = Button(suit, 110, 26, "Batch mine", 12)
  batch:SetPoint("RIGHT", link, "LEFT", -6, 0)
  batch:SetScript("OnClick", function()
    local n = 0
    for _, s in ipairs(suit.result and suit.result.slots or {}) do
      local c = s.pick
      if c and c.known and c.mine and not ns.Tracker.InBatch(c.spellID) then
        if ns.Tracker.ToggleBatch(c.line, c.spellID, 1) then n = n + 1 end
      end
    end
    ns.Print(n > 0 and ("Added " .. n .. " to your batch — Start » in the recipe panel.") or "Nothing new to add (only pieces this character knows can be batched).")
    if UI.Refresh and main and main:IsShown() then UI.Refresh() end
  end)
  batch:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine("Batch mine")
    GameTooltip:AddLine("Adds every piece THIS character can make to your batch. Pieces an alt knows are made on that alt.", 1, 1, 1, true)
    GameTooltip:Show()
  end)
  batch:SetScript("OnLeave", function() GameTooltip:Hide() end)
  suit.batch = batch
  suit:SetScript("OnShow", UI.RefreshSuit)
  suit:Hide() -- a new frame starts shown; the first click must open it, not close it
end

function UI.ToggleSuit()
  if not suit then BuildSuit() end
  if suit:IsShown() then suit:Hide() else suit:Show(); UI.RefreshSuit() end
end

-- how many cooldowns are ready: on its line in the menu; the Menu button gets a green edge (no number on it: Moe, 2026-12-29)
function UI.RefreshCooldownButton()
  local b = main and main.cdButton
  if not (b and ns.Cooldowns) then return end
  local ok, n = pcall(ns.Cooldowns.ReadyCount)
  n = ok and n or 0
  b:SetLabel(n > 0 and ("|cff66d17aCooldowns · " .. n .. " ready|r") or "Cooldowns")
  main.menuBtn:SetTint(n > 0 and C.good or nil)
end

-- ---------------------------------------------------------------- next milestone
-- "Leatherworking" from "Artisan Leatherworking": the chip only needs the rank's own word
local function RankWord(name) return (name or ""):match("^(%S+)") or name or "next rank" end

function UI.RefreshMilestone(prof)
  local chip = main.milestone
  chip.offer, chip.rank, chip.line = false, false, false
  if not (prof and prof.max and prof.max > 0) then chip:Hide(); return end
  chip.line = prof.line
  local okO, offer = pcall(ns.Engine.SpecOffer, prof.line)
  local okR, rank = pcall(ns.Engine.NextRank, prof.line)
  if okO and offer then
    chip.offer = offer
    chip:SetLabel("Choose a specialization ›")
    chip:SetTint(C.accent)
  elseif okR and rank then
    chip.rank = rank
    if rank.needLevel then
      chip:SetLabel("|cff9a9da4" .. RankWord(rank.name) .. " at level " .. rank.level .. "|r")
      chip:SetTint(nil)
    else
      chip:SetLabel("Train " .. RankWord(rank.name) .. (rank.cost and ("  ·  " .. ns.FormatMoney(rank.cost, true)) or ""))
      chip:SetTint(C.accent)
    end
  else
    chip:Hide(); return
  end
  chip:SetWidth(chip.label:GetStringWidth() + 20)
  chip:SetShown(not UI.bottom)
end

function UI.MilestoneTooltip(chip, row) -- row: its line in the menu (the bottom box)
  GameTooltip:SetOwner(row or chip, row and "ANCHOR_RIGHT" or "ANCHOR_BOTTOM")
  if chip.offer then
    local prof = ns.Professions.Name(chip.offer.line)
    GameTooltip:AddLine("Specialization open")
    GameTooltip:AddLine("You have the level and the " .. prof .. " skill to pick one. You can have only one of these:", 1, 1, 1, true)
    for _, sp in ipairs(chip.offer.options) do GameTooltip:AddLine("  " .. sp.short .. " — " .. (sp.summary or ""), 0.89, 0.71, 0.29, true) end
    local okR, rk = pcall(ns.Engine.NextRank, chip.offer.line)
    if okR and rk and not rk.needLevel then
      GameTooltip:AddLine("Also: train " .. (rk.name or "the next rank") .. (rk.cost and (" (" .. ns.FormatMoney(rk.cost, true) .. ")") or "") .. " to go past " .. (ns.Professions.Get(chip.offer.line).max or "") .. ".", 0.96, 0.8, 0.33, true)
    end
    GameTooltip:AddLine("Click: what each quest needs, and where to go.", 0.6, 0.6, 0.6, true)
  elseif chip.rank then
    local rk = chip.rank
    GameTooltip:AddLine("Next: " .. (rk.name or "the next rank"))
    GameTooltip:AddLine("Lets you keep going to " .. rk.cap .. ".", 1, 1, 1, true)
    if rk.level then GameTooltip:AddLine("Needs level " .. rk.level .. (rk.needLevel and " — you're not there yet." or "."), rk.needLevel and 0.92 or 0.6, rk.needLevel and 0.38 or 0.6, rk.needLevel and 0.38 or 0.6, true) end
    if rk.cost then GameTooltip:AddLine("Costs " .. ns.FormatMoney(rk.cost, true), 0.6, 0.6, 0.6, true) end
    if rk.book then GameTooltip:AddLine("Comes from a book you buy, not a trainer.", 0.6, 0.6, 0.6, true) end
    if rk.quest then GameTooltip:AddLine("Comes from a quest" .. (rk.questName and (": " .. rk.questName) or "") .. ".", 0.6, 0.6, 0.6, true) end
    for i, w in ipairs(rk.who or {}) do
      if i > 4 then break end
      GameTooltip:AddLine(w.name .. (w.zone and (" — " .. w.zone) or ""), 0.89, 0.71, 0.29)
    end
    GameTooltip:AddLine("Click: waypoint to " .. ((rk.who and rk.who[1]) and "the one who teaches it" or "your nearest trainer") .. ".", 0.6, 0.6, 0.6, true)
  end
  GameTooltip:Show()
end

-- the trainer (or teacher) for the next rank: one in the zone you're in first, else the first one listed for your side
function UI.RankWaypoint(rank)
  local here = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
  local pick
  for _, w in ipairs(rank and rank.who or {}) do
    if w.mapID and w.x then
      if w.mapID == here then pick = w; break end
      pick = pick or w
    end
  end
  if not pick then return false end
  return UI.SetWaypoint(pick.name, pick.mapID, pick.x, pick.y, pick.zone or UI.ZoneName(pick.mapID))
end

function UI.MilestoneClicked(chip)
  if chip.offer then UI.ToggleSpec(chip.offer.line)
  elseif chip.rank then
    if not UI.RankWaypoint(chip.rank) and not (chip.rank.book or chip.rank.quest) then UI.TrainerWaypoint(chip.line) end
  end
end

-- ---------------------------------------------------------------- Choose a specialization
local SPEC_W, SPEC_OPT, SPEC_ITEM = 470, 42, 30
local spec
local specSel = {} -- [profession line] = spell of the option you're looking at

local function SpecSelected(offer)
  local sel = specSel[offer.line]
  for _, sp in ipairs(offer.options) do if sp.spell == sel then return sp end end
  return offer.options[1]
end
local function SpotText(at)
  if not at then return "" end
  return at.name .. "  |cff9a9da4" .. (UI.ZoneName(at.mapID) or "") .. string.format(" %.1f, %.1f", at.x, at.y) .. "|r"
end
local function Waypoint(at) if at then UI.SetWaypoint(at.name, at.mapID, at.x, at.y, UI.ZoneName(at.mapID)) end end

local function BuildSpec()
  spec = CreateFrame("Frame", "MoeMoneyCraftsSpec", UIParent, "BackdropTemplate")
  spec:SetSize(SPEC_W, 400)
  spec:SetScale(ns.Scale())
  spec:SetFrameStrata("HIGH")
  spec:SetClampedToScreen(true)
  spec:SetMovable(true); spec:EnableMouse(true); spec:RegisterForDrag("LeftButton")
  spec:SetScript("OnDragStart", spec.StartMoving)
  spec:SetScript("OnDragStop", spec.StopMovingOrSizing)
  Paint(spec, C.bg, C.border)
  spec:SetPoint("CENTER", UIParent, "CENTER", 120, 40)
  tinsert(UISpecialFrames, "MoeMoneyCraftsSpec")
  local title = Text(spec, 17, C.accent)
  title:SetPoint("TOPLEFT", 16, -14)
  title:SetText("Choose a specialization")
  local close = Button(spec, 26, 26, "×", 16)
  close:SetPoint("TOPRIGHT", -10, -10)
  close:SetScript("OnClick", function() spec:Hide() end)
  spec.sub = Text(spec, 12, C.dim)
  spec.sub:SetPoint("TOPLEFT", 16, -36)

  spec.opts = {}
  for i = 1, 3 do
    local b = Button(spec, SPEC_W - 32, SPEC_OPT - 4, "", 13)
    b:SetPoint("TOPLEFT", 16, -58 - (i - 1) * SPEC_OPT)
    b.label:ClearAllPoints(); b.label:SetPoint("TOPLEFT", 10, -5); b.label:SetJustifyH("LEFT")
    b.sum = Text(b, 11, C.dim)
    b.sum:SetPoint("TOPLEFT", 10, -21); b.sum:SetPoint("RIGHT", -10, 0)
    b:SetScript("OnClick", function(self) specSel[spec.line] = self.sp.spell; UI.RefreshSpec() end)
    spec.opts[i] = b
  end

  -- the picked option: where to go, what to bring
  local function Line(size, color)
    local t = Text(spec, size or 12, color or C.text)
    t:SetWordWrap(true)
    return t
  end
  local function Pin()
    local b = Button(spec, 78, 22, "Waypoint", 11)
    b:SetScript("OnClick", function(self) Waypoint(self.at) end)
    return b
  end
  spec.first, spec.firstPin = Line(12, C.dim), Pin()
  spec.quest, spec.questPin = Line(13, C.text), Pin()
  spec.need = Line(12, C.dim)
  spec.items = {}
  for i = 1, 4 do
    local r = CreateFrame("Button", nil, spec, "BackdropTemplate")
    r:SetSize(SPEC_W - 32, SPEC_ITEM - 4)
    Paint(r, C.row, C.border)
    r.icon = r:CreateTexture(nil, "ARTWORK"); r.icon:SetSize(20, 20); r.icon:SetPoint("LEFT", 4, 0)
    r.name = Text(r, 12, C.text); r.name:SetPoint("LEFT", r.icon, "RIGHT", 6, 0)
    r.price = Text(r, 12, C.text, "RIGHT"); r.price:SetPoint("RIGHT", -8, 0)
    r.have = Text(r, 12, C.dim, "RIGHT"); r.have:SetPoint("RIGHT", -110, 0)
    r:SetScript("OnEnter", function(self)
      if not self.data then return end
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      GameTooltip:SetItemByID(self.data.itemID)
      local d = self.data
      if d.make then
        GameTooltip:AddLine(d.known and "Make this — click to open the recipe." or "Made by your profession — you don't know the recipe yet, so it's priced to buy.", 0.89, 0.71, 0.29, true)
      end
      if d.mail > 0 then GameTooltip:AddLine(d.mail .. " waiting in your mailbox.", 0.96, 0.8, 0.33, true) end
      GameTooltip:Show()
    end)
    r:SetScript("OnLeave", function() GameTooltip:Hide() end)
    r:SetScript("OnClick", function(self)
      local d = self.data
      if d and d.make and d.known then UI.ShowRecipe(spec.line, d.make, d.short > 0 and d.short or 1) end
    end)
    spec.items[i] = r
  end
  spec.total = Line(13, C.text)
  spec.buy = Button(spec, 150, 26, "Buy all", 12)
  spec.buy:SetTint(C.accent)
  spec.buy:SetScript("OnClick", function() UI.SpecBuyClicked() end)
  spec.note = Line(11, { 0.6, 0.6, 0.6 })
  spec:SetScript("OnShow", function() UI.RefreshSpec() end)
  spec:Hide() -- a new frame starts shown; the first click must open it, not close it
end

local function Place(w, y, x, h)
  w:ClearAllPoints(); w:SetPoint("TOPLEFT", x or 16, y)
  return y - (h or 20)
end

function UI.RefreshSpec()
  if not (spec and spec:IsShown() and spec.line) then return end
  local offer = ns.Engine.SpecOffer(spec.line)
  if not offer then spec:Hide(); return end -- you picked one (or it isn't open any more)
  local prof = ns.Professions.Name(spec.line)
  spec.sub:SetText(prof .. "  ·  you can have only one")
  local sp = SpecSelected(offer)
  for i, b in ipairs(spec.opts) do
    local o = offer.options[i]
    if o then
      b.sp = o
      b:SetLabel(o.short)
      b.sum:SetText(o.summary or "")
      b:SetTint(o == sp and C.accent or nil)
      b.label:SetTextColor(unpack(o == sp and C.accent or C.text))
      b:Show()
    else b:Hide() end
  end
  local y = -58 - #offer.options * SPEC_OPT - 8
  local plan = ns.Engine.SpecPlan(sp)
  spec.plan = plan
  -- a step before the hand-in
  if plan.first then
    spec.first:SetText("|cfff5cc55First:|r " .. plan.first.text .. (plan.first.at and (" — " .. SpotText(plan.first.at)) or "") .. ".")
    spec.first:SetWidth(SPEC_W - 32 - 90)
    spec.firstPin.at = plan.first.at
    spec.firstPin:SetShown(plan.first.at ~= nil)
    spec.firstPin:ClearAllPoints(); spec.firstPin:SetPoint("TOPRIGHT", -16, y)
    y = Place(spec.first, y, 16, math.max(26, spec.first:GetStringHeight() + 8))
    spec.first:Show()
  else spec.first:Hide(); spec.firstPin:Hide() end
  -- the hand-in (or the trainer, for a master spec)
  spec.quest:SetText((plan.train and "|cff66d17aTrain:|r " or ("|cff66d17aQuest:|r " .. plan.quest .. " — ")) .. SpotText(plan.giver))
  spec.quest:SetWidth(SPEC_W - 32 - 90)
  spec.questPin.at = plan.giver
  spec.questPin:ClearAllPoints(); spec.questPin:SetPoint("TOPRIGHT", -16, y)
  spec.questPin:SetShown(plan.giver ~= nil)
  y = Place(spec.quest, y, 16, math.max(26, spec.quest:GetStringHeight() + 8))
  local lvl = UnitLevel("player") or 0
  local skill = ns.Professions.Skill(spec.line) or 0
  local function Ok(good, t) return (good and "|cff66d17a" or "|cffeb6161") .. t .. "|r" end
  spec.need:SetText("Needs " .. Ok(lvl >= (sp.level or 0), "level " .. (sp.level or 0)) .. "  ·  "
    .. Ok(skill >= (sp.skill or 0), prof .. " " .. (sp.skill or 0))
    .. (sp.requires and ("  ·  " .. ((ns.Engine.Spec(sp.requires) or {}).name or "base spec")) or "")
    .. (plan.note and ("\n" .. plan.note) or ""))
  spec.need:SetWidth(SPEC_W - 32)
  y = Place(spec.need, y, 16, spec.need:GetStringHeight() + 10)
  -- what to bring
  for i, r in ipairs(spec.items) do
    local d = plan.items[i]
    r.data = d
    if d then
      r.icon:SetTexture(ns.GetItemIcon(d.itemID))
      r.name:SetText(ItemName(d.itemID) .. (d.make and (d.known and "  |cffe3b54amake this|r" or "  |cff9a9da4crafted|r") or ""))
      r.have:SetText((d.short == 0 and "|cff66d17a" or "|cffffffff") .. d.have .. " / " .. d.need .. "|r")
      if d.short == 0 then r.price:SetText("|cff66d17ahave them|r")
      elseif d.make and d.known then r.price:SetText("|cffe3b54amake " .. d.short .. "|r")
      elseif d.cost then r.price:SetText(ns.FormatMoney(d.cost, true) .. (d.live and "  |cff66d17alive|r" or ""))
      else r.price:SetText("|cff9a9da4not on your scan|r") end
      y = Place(r, y, 16, SPEC_ITEM)
      r:Show()
    else r:Hide() end
  end
  -- the total, and Buy all (step by step at the AH: each item is a quote, then OK)
  if plan.train then
    spec.total:SetText("Nothing to bring — talk to them and pick it.")
    spec.buy:Hide()
  elseif plan.ready then
    spec.total:SetText("|cff66d17aYou have everything — go hand it in.|r")
    spec.buy:Hide()
  else
    spec.total:SetText("Still to buy: " .. (plan.total > 0 and ns.FormatMoney(plan.total, true) or "—")
      .. (plan.unpriced and "  |cff9a9da4(some not priced)|r" or ""))
    UI.SpecBuyLabel()
    spec.buy:Show()
  end
  y = y - 4
  spec.buy:ClearAllPoints(); spec.buy:SetPoint("TOPRIGHT", -16, y + 3)
  y = Place(spec.total, y, 16, 30)
  spec.note:SetText("Picking one rules out the others. Unlearning costs gold, and you lose the recipes it taught.")
  spec.note:SetWidth(SPEC_W - 32)
  y = Place(spec.note, y, 16, spec.note:GetStringHeight() + 12)
  spec:SetHeight(-y + 8)
end

function UI.SpecBuyLabel()
  local b, plan, AH = spec.buy, spec.plan, ns.AH
  local nxt = ns.Engine.SpecNextBuy(plan)
  local p = AH.purchase
  if not AH.IsOpen() then b:SetLabel("Buy all at the AH"); b:Disable(); return end
  b:Enable()
  if p and p.stage == "confirm" and spec.buying == p.itemID then b:SetLabel("OK " .. ns.FormatMoney(p.total or 0, true))
  elseif p then b:SetLabel("…"); b:Disable()
  elseif not nxt then b:SetLabel("Nothing to buy"); b:Disable()
  elseif nxt.live then b:SetLabel("Buy " .. nxt.short .. " " .. ItemName(nxt.itemID))
  else b:SetLabel("Check " .. ItemName(nxt.itemID)) end
  b:SetWidth(math.min(260, math.max(150, b.label:GetStringWidth() + 20)))
end

function UI.SpecBuyClicked()
  local AH, plan = ns.AH, spec and spec.plan
  if not (plan and AH.IsOpen()) then return end
  local p = AH.purchase
  if p then
    if p.stage == "confirm" and spec.buying == p.itemID then AH.Confirm() end
    return
  end
  local r = ns.Engine.SpecNextBuy(plan)
  if not r then return end
  if not r.live then AH.Search({ r.itemID }, true); return end -- read the live listings first, then Buy
  spec.buying = r.itemID
  AH.StartBuy(r.itemID, r.short, r.cost)
end

function UI.ToggleSpec(line)
  if not spec then BuildSpec() end
  if spec:IsShown() and spec.line == line then spec:Hide(); return end
  spec.line = line
  spec:Show()
  UI.RefreshSpec()
end
UI.SpecFrame = function() return spec end

local function SpecSoon() if spec and spec:IsShown() then UI.RefreshSpec() end end
for _, ev in ipairs({ "LadderUpdated", "PurchaseChanged", "Purchased", "DataChanged" }) do ns.On(ev, SpecSoon) end
ns.RegisterEvent("BAG_UPDATE_DELAYED", SpecSoon)
