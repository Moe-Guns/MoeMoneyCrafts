-- Moe Money Crafts — Stock: what you've crafted and still have, one profession at a time: where it is, how many sold this
-- week and what each makes. Only what the character you're on can make (all of them together got too long); the counts still
-- include what your other characters hold and sold. Top movers = what to make more of, Slow sellers = what isn't selling.
-- A window of its own that you drag where you want it (Moe, 2026-12-29).
local _, ns = ...
local St = {}
ns.StockWindow = St

St.LOW_DAYS = 3 -- a mover with less than this left counts as running low
local CACHE = 20
local cache, win

-- one item this character can make: { id, name, st, week, pct, row, line, sale, mover, low = a top mover that pays now and
--   is running low or sold out }; nil for the rest, and for what was used up and never sold
local function Entry(id)
  local S, E = ns.Sales, ns.Engine
  local spellID, line, known = ns.Tooltip.PickRecipe(id)
  if not (spellID and known) then return nil end
  local e = { id = id, line = line, name = ns.GetItemInfo(id) or nil, st = S.Stock(id), sale = S.Get(id) or nil }
  e.mover = E.IsMover(e.sale)
  if e.st.total <= 0 and not e.mover and not (e.sale and (e.sale.sold or 0) > 0) then return nil end
  local rec = S.Recent(id)
  e.week = rec and rec.soldWeek or 0
  e.pct, e.pctSold, e.pctAll = S.WeekSuccess(id)
  e.everPct, e.everAll = S.SuccessRate(e.sale) -- (all time: every sale Journalator has recorded)
  e.everSold = e.sale and e.sale.sold or 0
  local ok, row = pcall(E.Row, line, spellID, ns.Professions.Skill(line) or 0)
  if ok then e.row = row end
  local pays = e.row and e.row.profit and e.row.profit > 0
  e.low = e.mover and pays and e.week > 0 and e.st.total / (e.week / 7) < St.LOW_DAYS or false
  return e
end

-- the profession shown: the one clicked last on this character, else the first
function St.Line()
  local list = ns.Professions.List()
  for _, p in ipairs(list) do if p.line == ns.char.stockLine then return p.line end end
  return list[1] and list[1].line
end

-- the order of each tab: the heading you clicked last there (kept between visits), else what sold most this week first
-- (Slow sellers: lowest success first). (Moe, 2026-12-29)
local VALUE = {
  item = function(e) return e.name end,
  stock = function(e) return e.st.total end,
  where = function(e) return e.st.listed or 0 end,
  sold = function(e) return e.week end,
  success = function(e) return e.pct end,
  eversold = function(e) return e.everSold end,
  eversuccess = function(e) return e.everPct end,
  profit = function(e) return e.row and e.row.profit end,
}
-- -> what it sorts by, true for lowest first
function St.SortOf(tab)
  local s = ns.db.stockSort and ns.db.stockSort[tab]
  if s and VALUE[s.key] then return s.key, s.up and true or false end
  if tab == "slow" then return "success", true end
  return "sold", false
end
function St.Sort(list, tab)
  local key, up = St.SortOf(tab)
  local value = VALUE[key]
  local behind = (key == "eversold" or key == "eversuccess") and "everAll" or "pctAll"
  table.sort(list, function(a, b)
    local x, y = value(a), value(b)
    if x ~= y then
      if x == nil or y == nil then return y == nil end -- (nothing to go by: last, either way)
      if up then return x < y end
      return x > y
    end
    -- the same: the one with more behind it first (100% of 40 before 100% of 1)
    if (a[behind] or 0) ~= (b[behind] or 0) then return (a[behind] or 0) > (b[behind] or 0) end
    return a.id < b.id
  end)
end
function St.ClickSort(key)
  local lists = St.Lists()
  local tab = lists[ns.db.stockTab or "all"] and ns.db.stockTab or "all"
  local was, up = St.SortOf(tab)
  ns.db.stockSort = ns.db.stockSort or {}
  if was == key then up = not up else up = key == "item" end -- (names start at A, numbers at the highest)
  ns.db.stockSort[tab] = { key = key, up = up }
  cache.views = {}
  win.scroll:SetVerticalScroll(0)
  St.Refresh()
end

-- one profession's { all, movers, slow, out = { none left, and it has sold on the AH before } }, and low = { the movers to
-- restock, all of this character's professions }
function St.Lists(fresh, line)
  if not cache or fresh or GetTime() - cache.at >= CACHE then
    cache = { at = GetTime(), items = {}, low = {}, views = {} }
    for id in pairs(ns.db.craftLog or {}) do
      local e = Entry(id)
      if e then
        cache.items[#cache.items + 1] = e
        if e.low then cache.low[#cache.low + 1] = e end
      end
    end
    table.sort(cache.low, function(a, b) if a.week ~= b.week then return a.week > b.week end return a.id < b.id end)
  end
  line = line or St.Line() or 0
  local out = cache.views[line]
  if out then return out end
  out = { all = {}, movers = {}, slow = {}, out = {}, low = cache.low }
  for _, e in ipairs(cache.items) do
    if e.line == line then
      if e.st.total > 0 then
        out.all[#out.all + 1] = e
        if e.sale and (e.sale.failed or 0) > 0 then out.slow[#out.slow + 1] = e end -- (the Slow sellers tab's rule)
      elseif e.sale and (e.sale.sold or 0) > 0 then out.out[#out.out + 1] = e end
      if e.mover then out.movers[#out.movers + 1] = e end -- (the Profit tab's rule; sold out ones too)
    end
  end
  for _, tab in ipairs({ "all", "out", "movers", "slow" }) do St.Sort(out[tab], tab) end
  cache.views[line] = out
  return out
end
function St.Forget() cache = nil end
ns.On("DataChanged", function(what) if what == "prices" then St.Forget() end end) -- (its "to restock" goes by the prices)

-- "3 listed · 1 mail"; too many places for the column: "3 listed · 11 more" (the item's tooltip has them all)
local WHERE_FITS = 22
function St.Where(st)
  local bits, first = {}, nil
  for _, k in ipairs({ { "listed", "listed" }, { "mail", "mail" }, { "bags", "bags" }, { "bank", "bank" }, { "alts", "other characters" } }) do
    local n = st[k[1]] or 0
    if n > 0 then bits[#bits + 1] = ns.ShortNum(n) .. " " .. k[2]; first = first or n end
  end
  if #bits == 0 then return "none" end
  local text = table.concat(bits, " · ")
  if #bits > 1 and #(text:gsub("·", ".")) > WHERE_FITS then text = bits[1] .. " · " .. ns.ShortNum(st.total - first) .. " more" end
  return text
end
-- "15 of 20": how many sold, of the ones that sold or came back; this week, or (ever) all time
function St.SoldText(e, ever)
  local pct, sold, all = e.pct, e.pctSold or e.week, e.pctAll
  if ever then pct, sold, all = e.everPct, e.everSold, e.everAll end
  if pct then return ns.ShortNum(sold) .. "|cff9a9da4 of " .. ns.ShortNum(all) .. "|r" end
  return sold > 0 and ns.ShortNum(sold) or "|cff9a9da40|r"
end
-- the success rate that goes with it: "75%", colored like the Slow sellers cards
function St.SuccessText(e, ever)
  local pct = e.pct
  if ever then pct = e.everPct end
  if not pct then return "|cff9a9da4–|r" end
  local col = pct < 25 and "eb6161" or pct < 50 and "f5cc55" or "66d17a"
  return "|cff" .. col .. pct .. "%|r"
end

-- ---------------------------------------------------------------- the window
local W, ROW_H, SHOWN = 1054, 30, 12
local TOP = 150
-- heading, from the left, width, side, what it sorts by, its name in the tooltip. Numbers end under each other; the widths hold the longest text of each
-- (nothing cut off with "...": Moe, 2026-12-29)
local COLS = {
  { "Item", 34, 214, "LEFT", "item" }, { "In stock", 252, 56, "RIGHT", "stock" }, { "Where", 326, 154, "LEFT", "where" },
  { "Sold", 490, 84, "RIGHT", "sold", "Sold this week" }, { "Success", 584, 56, "RIGHT", "success", "Success this week" },
  { "Sold", 664, 88, "RIGHT", "eversold", "Sold all time" }, { "Success", 762, 56, "RIGHT", "eversuccess", "Success all time" },
  { "Profit", 836, 88, "RIGHT", "profit" },
}
-- this week and all time side by side: a slow week doesn't hide that something sells (Moe, 2026-12-29)
local GROUPS = { { "This week", 485, 652 }, { "All time", 652, 828 } }
local LINES = { 485, 652, 828 } -- (thin lines between them)
St.COLS = COLS
local TABS = { { "all", "All stock" }, { "out", "Sold out" }, { "movers", "Top movers" }, { "slow", "Slow sellers" } }
local EMPTY = {
  all = "Nothing you've crafted is in stock.",
  movers = "No top movers here yet: an item needs 20+ sales, or 3+ and at least half of what you posted.",
  slow = "Nothing in stock has expired on you.",
  out = "Nothing you sell is sold out.",
}

-- it's wide: bigger text never makes it wider than the screen
local function Scale()
  local w = UIParent:GetWidth() or 0
  return math.min(ns.Scale(), ((w >= 800 and w or 1365) - 16) / W)
end
local function Place()
  local p, sc = ns.db.stockPos, Scale()
  win:SetScale(sc)
  win:ClearAllPoints()
  if p then win:SetPoint("CENTER", UIParent, "BOTTOMLEFT", p.x / sc, p.y / sc)
  else win:SetPoint("CENTER", UIParent, "CENTER", 0, 80) end
end

-- the item itself: the game's own tooltip (stats, level, quality) with our price and sales lines under it. It stands
-- beside the window, on the side with more room, so the list stays readable (Moe, 2026-12-29). The game puts what you're
-- wearing next to it, over the list: here that shows only while Shift is held.
local overRow, hooked
local function NoCompare(tip) if overRow and overRow:IsVisible() and not IsShiftKeyDown() then tip:Hide() end end
local function ItemTip(owner, e)
  overRow = owner
  if not hooked then
    hooked = true
    for _, tip in ipairs({ _G.ShoppingTooltip1 or false, _G.ShoppingTooltip2 or false }) do
      if tip then tip:HookScript("OnShow", NoCompare) end
    end
  end
  GameTooltip:SetOwner(owner, "ANCHOR_NONE")
  GameTooltip:ClearAllPoints()
  local sc = win:GetScale() or 1
  local left, right = (win:GetLeft() or 0) * sc, (UIParent:GetWidth() or 0) - (win:GetRight() or 0) * sc
  if left > right then GameTooltip:SetPoint("TOPRIGHT", win, "TOPLEFT", -6, 0)
  else GameTooltip:SetPoint("TOPLEFT", win, "TOPRIGHT", 6, 0) end
  GameTooltip:SetItemByID(e.id)
  GameTooltip:Show()
end

local function NewRow(i)
  local K = ns.UI.Kit
  local C = K.C
  local r = CreateFrame("Button", nil, win.child, "BackdropTemplate")
  r:SetSize(W - 40, ROW_H - 3)
  r:SetPoint("TOPLEFT", 0, -(i - 1) * ROW_H)
  K.Paint(r, C.row, C.border)
  r.icon = r:CreateTexture(nil, "ARTWORK"); r.icon:SetSize(21, 21); r.icon:SetPoint("LEFT", 5, 0); r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  r.cells = {}
  for c, col in ipairs(COLS) do
    local t = K.Text(r, 12, C.text, col[4])
    t:SetPoint("LEFT", col[2], 0); t:SetWidth(col[3]); t:SetWordWrap(false)
    r.cells[c] = t
  end
  for _, x in ipairs(LINES) do
    local l = r:CreateTexture(nil, "ARTWORK"); l:SetColorTexture(0.29, 0.31, 0.35, 1); l:SetWidth(1)
    l:SetPoint("TOPLEFT", x, 0); l:SetPoint("BOTTOMLEFT", x, 0)
  end
  r.btn = K.Button(r, 72, 21, "+ Batch", 11)
  r.btn:SetPoint("RIGHT", -4, 0)
  r.btn:SetScript("OnClick", function()
    local e = r.e
    if not (e and e.row and ns.Tracker.CanBatch(e.row)) then return end
    ns.Tracker.ToggleBatch(e.row.line, e.row.spellID, ns.DEFAULT_BATCH)
    St.Refresh()
    if ns.UI.IsShown() then ns.UI.Refresh() end
  end)
  r.btn:SetScript("OnEnter", function(self)
    local e = r.e
    if not e then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    if e.row and ns.Tracker.InBatch(e.row.spellID) then
      GameTooltip:AddLine("In the batch")
      GameTooltip:AddLine("Click to take it out.", 1, 1, 1, true)
    else
      GameTooltip:AddLine("Add to the batch")
      GameTooltip:AddLine("Set how many in the batch.", 1, 1, 1, true)
    end
    GameTooltip:Show()
  end)
  r.btn:SetScript("OnLeave", function() GameTooltip:Hide() end)
  r:SetScript("OnEnter", function(self) self:SetBackdropColor(unpack(C.rowHover)); if self.e then ItemTip(self, self.e) end end)
  r:SetScript("OnLeave", function(self) self:SetBackdropColor(unpack(C.row)); overRow = nil; GameTooltip:Hide() end)
  r:SetScript("OnClick", function(self)
    local e = self.e
    if e and e.row and ns.Professions.Get(e.row.line) then GameTooltip:Hide(); ns.UI.ShowRecipe(e.row.line, e.row.spellID) end
  end)
  win.rows[i] = r
  return r
end

local function Thumb()
  local h, ch = win.scroll:GetHeight() or 0, win.child:GetHeight() or 0
  local max = math.max(0, ch - h)
  local cur = math.min(win.scroll:GetVerticalScroll() or 0, max)
  win.scroll:SetVerticalScroll(cur)
  win.track:SetShown(max > 0); win.thumb:SetShown(max > 0)
  if max <= 0 or h <= 0 then return end
  local th = math.max(20, h * h / ch)
  win.thumb:SetHeight(th)
  win.thumb:ClearAllPoints(); win.thumb:SetPoint("TOPLEFT", win.scroll, "TOPRIGHT", 6, -(h - th) * cur / max)
end

local function Build()
  local K = ns.UI.Kit
  local C = K.C
  win = CreateFrame("Frame", "MoeMoneyCraftsStock", UIParent, "BackdropTemplate")
  win:SetSize(W, TOP + SHOWN * ROW_H + 30)
  win:SetFrameStrata("DIALOG") -- (in front of the box at the bottom and the batch across the top)
  win:SetClampedToScreen(true)
  win:SetMovable(true); win:EnableMouse(true); win:RegisterForDrag("LeftButton")
  win:SetScript("OnDragStart", win.StartMoving)
  win:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    local x, y = self:GetCenter()
    local sc = Scale()
    if x and y then ns.db.stockPos = { x = x * sc, y = y * sc }; Place() end
  end)
  K.Paint(win, C.bg, C.border)
  tinsert(UISpecialFrames, "MoeMoneyCraftsStock")
  local title = K.Text(win, 17, C.accent); title:SetPoint("TOPLEFT", 16, -14); title:SetText("Stock")
  local close = K.Button(win, 26, 26, "×", 16)
  close:SetPoint("TOPRIGHT", -10, -10); close:SetScript("OnClick", function() win:Hide() end)
  win.close = close
  -- how the numbers get up to date: the game only tells about auctions and mail when you're there (Moe, 2026-12-29)
  local band = CreateFrame("Frame", nil, win, "BackdropTemplate")
  band:SetPoint("TOPLEFT", 16, -44); band:SetSize(W - 40, 28)
  K.Paint(band, { 0.20, 0.16, 0.07, 1 }, C.accent)
  band.text = K.Text(band, 14, C.accent, "CENTER"); band.text:SetPoint("CENTER")
  band.text:SetText("For the latest numbers:  |cffffffffopen the auction house, then empty your mailbox.|r")
  win.band = band
  win.profs = {} -- (the profession tabs beside the title: made in Profs)
  win.tabs = {}
  local x = 16
  for i, t in ipairs(TABS) do
    local b = CreateFrame("Button", nil, win)
    b.key = t[1]
    b.label = K.Text(b, 14, C.dim); b.label:SetPoint("LEFT"); b.label:SetText(t[2])
    local tw = ({ 62, 60, 84, 86 })[i]
    b:SetSize(tw, 24)
    b:SetPoint("TOPLEFT", x, -78)
    b.line = b:CreateTexture(nil, "ARTWORK"); b.line:SetColorTexture(unpack(C.accent)); b.line:SetHeight(2)
    b.line:SetPoint("BOTTOMLEFT"); b.line:SetPoint("BOTTOMRIGHT")
    b:SetScript("OnClick", function(self) ns.db.stockTab = self.key; win.scroll:SetVerticalScroll(0); St.Refresh() end)
    win.tabs[i] = b
    x = x + tw + 18
  end
  -- the batch from here too, without the crafting window open: same buttons as under the recipe list (Moe, 2026-12-29)
  win.go = K.Button(win, 140, 26, "Start batch »", 13)
  win.go:SetPoint("TOPRIGHT", -24, -77); win.go:SetTint(C.accent)
  win.go:SetScript("OnClick", function(self)
    if InCombatLockdown() then ns.Print("Can't open the box in combat — try again after.") return end
    local mode = self.mode
    win:Hide() -- (it would lie over the batch window)
    if mode == "last" then ns.UI.HideAll(); ns.Tracker.Resume()
    elseif mode == "active" then ns.UI.HideAll(); ns.char.trackerMin = nil; ns.Tracker.Show()
    elseif mode == "new" then ns.Tracker.Start() end
  end)
  win.goText = K.Text(win, 12, C.warn, "RIGHT"); win.goText:SetPoint("RIGHT", win.go, "LEFT", -10, 0)
  -- the headings: click one to sort by it, again to turn it around; hover says so
  win.heads = {}
  for _, g in ipairs(GROUPS) do
    local t = K.Text(win, 12, C.accent, "CENTER")
    t:SetPoint("TOPLEFT", 16 + g[2], -107); t:SetWidth(g[3] - g[2]); t:SetText(g[1])
    local l = win:CreateTexture(nil, "ARTWORK"); l:SetColorTexture(0.29, 0.31, 0.35, 1); l:SetHeight(1)
    l:SetPoint("TOPLEFT", 16 + g[2] + 8, -123); l:SetWidth(g[3] - g[2] - 16)
  end
  local function Head(c, fill)
    local col = COLS[c]
    local h = CreateFrame("Button", nil, win)
    h:SetPoint("TOPLEFT", 16 + col[2], -124); h:SetSize(col[3], 20)
    h.label = K.Text(h, 11, C.dim, col[4]); h.label:SetPoint("LEFT"); h.label:SetWidth(col[3]); h.label:SetText(col[1])
    h.arrow = h:CreateTexture(nil, "OVERLAY"); h.arrow:SetTexture("Interface\\Buttons\\UI-SortArrow"); h.arrow:SetSize(9, 8)
    h.arrow:SetVertexColor(unpack(C.accent))
    if col[4] == "RIGHT" then h.arrow:SetPoint("LEFT", h, "RIGHT", 1, 0)
    else h.arrow:SetPoint("LEFT", (h.label:GetStringWidth() or 0) + 4, 0) end
    h:SetScript("OnClick", function() St.ClickSort(col[5]) end)
    h:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_TOP")
      GameTooltip:AddLine(col[6] or col[1])
      if fill then fill() end
      GameTooltip:AddLine("Click to sort by this" .. (col[5] == "where" and " (most listed first)" or "") .. ". Click again to turn the order around.", 0.6, 0.6, 0.6, true)
      GameTooltip:Show()
    end)
    h:SetScript("OnLeave", function() GameTooltip:Hide() end)
    win.heads[c] = h
  end
  local function Week()
    GameTooltip:AddLine("The last 7 days on the auction house. \"15 of 20\": 15 sold, and the other 5 expired or were cancelled. That's 75% success.", 1, 1, 1, true)
    GameTooltip:AddLine("Both count once you've taken them out of the mail. What's still listed doesn't count yet.", 0.6, 0.6, 0.6, true)
    GameTooltip:AddLine("Green: half or more sold. Yellow: under half. Red: under a quarter.", 0.6, 0.6, 0.6, true)
  end
  local function Ever()
    GameTooltip:AddLine("Every auction Journalator has recorded since you installed it. \"48 of 60\": 48 sold, and the other 12 expired or were cancelled. That's 80% success.", 1, 1, 1, true)
    GameTooltip:AddLine("Green: half or more sold. Yellow: under half. Red: under a quarter.", 0.6, 0.6, 0.6, true)
  end
  for c in ipairs(COLS) do Head(c, (c == 4 or c == 5) and Week or (c == 6 or c == 7) and Ever or nil) end
  win.scroll = CreateFrame("ScrollFrame", nil, win)
  win.scroll:SetPoint("TOPLEFT", 16, -TOP + 4)
  win.scroll:SetSize(W - 40, SHOWN * ROW_H)
  win.child = CreateFrame("Frame", nil, win.scroll); win.child:SetSize(W - 40, 10)
  win.scroll:SetScrollChild(win.child)
  win.scroll:EnableMouseWheel(true)
  win.scroll:SetScript("OnMouseWheel", function(self, delta)
    local max = math.max(0, (win.child:GetHeight() or 0) - (self:GetHeight() or 0))
    self:SetVerticalScroll(math.max(0, math.min(max, (self:GetVerticalScroll() or 0) - delta * ROW_H * 2)))
    Thumb()
  end)
  win.track = win:CreateTexture(nil, "ARTWORK"); win.track:SetColorTexture(unpack(C.border)); win.track:SetWidth(4)
  win.track:SetPoint("TOPLEFT", win.scroll, "TOPRIGHT", 6, 0); win.track:SetPoint("BOTTOMLEFT", win.scroll, "BOTTOMRIGHT", 6, 0)
  win.thumb = win:CreateTexture(nil, "OVERLAY"); win.thumb:SetColorTexture(unpack(C.accent)); win.thumb:SetWidth(4)
  win.empty = K.Text(win, 13, C.dim); win.empty:SetPoint("TOP", win.scroll, "TOP", 0, -30)
  win.foot = K.Text(win, 11, C.dim); win.foot:SetPoint("BOTTOMLEFT", 16, 9)
  win.foot:SetText("Click a row to open the recipe.")
  win.rows = {}
  win:SetScript("OnShow", function() Place(); St.Refresh(true) end)
  win:Hide()
end

-- a button per profession beside the title; the one shown is lit
local function Profs(line)
  local K = ns.UI.Kit
  local C = K.C
  local list = ns.Professions.List()
  local x = 82
  for i, p in ipairs(list) do
    local b = win.profs[i]
    if not b then
      b = K.Button(win, 100, 26, "", 12)
      b.icon = b:CreateTexture(nil, "ARTWORK"); b.icon:SetSize(18, 18); b.icon:SetPoint("LEFT", 5, 0); b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
      b.name = K.Text(b, 12, C.dim); b.name:SetPoint("LEFT", 28, 0)
      b:SetScript("OnClick", function(self) ns.char.stockLine = self.line; win.scroll:SetVerticalScroll(0); St.Refresh() end)
      win.profs[i] = b
    end
    b.line = p.line
    b.icon:SetTexture(p.icon); b.name:SetText(p.name)
    local w = 28 + math.max(40, b.name:GetStringWidth() or 0) + 10
    b:SetWidth(w)
    b:ClearAllPoints(); b:SetPoint("TOPLEFT", x, -10)
    x = x + w + 6
    local on = p.line == line
    b.name:SetTextColor(unpack(on and C.text or C.dim))
    b:SetTint(on and C.accent or nil)
    b.icon:SetDesaturated(not on)
    b:Show()
  end
  for i = #list + 1, #win.profs do win.profs[i]:Hide() end
end

-- what the batch button does now: start what's picked, show the one being made, or bring back one closed too early
local function Go()
  local list, active = ns.Tracker.Batch()
  local last = ns.char.lastJob
  local mode = active and "active" or #list > 0 and "new" or last and last.list and #last.list > 0 and "last" or nil
  win.go.mode = mode
  win.go:SetShown(mode ~= nil)
  if not mode then win.goText:SetText("") return end
  if mode == "last" then list = last.list end
  local n = 0
  for _, e in ipairs(list) do n = n + math.max(0, e.qty) end
  win.go:SetLabel(mode == "new" and "Start batch »" or mode == "active" and "Show batch »" or "Bring back »")
  win.goText:SetText((mode == "last" and "Batch closed: " or mode == "active" and "Making " or "") .. "|cffffffff" .. #list .. (#list == 1 and " recipe" or " recipes")
    .. " · " .. n .. (mode == "last" and " left|r" or " to make|r"))
end
function St.BatchChanged() St.Refresh() end

function St.Refresh(fresh)
  if not (win and win:IsShown()) then return end
  local K = ns.UI.Kit
  local C = K.C
  local line = St.Line()
  local lists = St.Lists(fresh, line)
  local tab = lists[ns.db.stockTab or "all"] and ns.db.stockTab or "all"
  Profs(line)
  Go()
  for _, b in ipairs(win.tabs) do
    b.label:SetTextColor(unpack(b.key == tab and C.text or C.dim)); b.line:SetShown(b.key == tab)
  end
  local key, up = St.SortOf(tab)
  for c, h in ipairs(win.heads) do
    local on = COLS[c][5] == key
    h.label:SetTextColor(unpack(on and C.text or C.dim)); h.arrow:SetShown(on)
    if up then h.arrow:SetTexCoord(0, 0.5625, 1, 0) else h.arrow:SetTexCoord(0, 0.5625, 0, 1) end
  end
  local list = lists[tab]
  for i, e in ipairs(list) do
    local r = win.rows[i] or NewRow(i)
    r.e = e
    local profit = e.row and e.row.profit
    r.icon:SetTexture(e.row and ns.Engine.RecipeIcon(e.row) or nil)
    r.cells[1]:SetText(K.ItemName(e.id))
    r.cells[2]:SetText(e.st.total > 0 and ns.ShortNum(e.st.total) or "|cffeb61610|r")
    r.cells[3]:SetText("|cff9a9da4" .. St.Where(e.st) .. "|r")
    r.cells[4]:SetText(St.SoldText(e))
    r.cells[5]:SetText(St.SuccessText(e))
    r.cells[6]:SetText(St.SoldText(e, true))
    r.cells[7]:SetText(St.SuccessText(e, true))
    r.cells[8]:SetText(profit and ((profit > 0 and "|cff66d17a" or "|cffeb6161") .. K.SignedMoney(profit) .. "|r") or "|cff9a9da4no price|r")
    local can = e.row and ns.Tracker.CanBatch(e.row)
    r.btn:SetShown(can and true or false)
    if can then
      local inIt = ns.Tracker.InBatch(e.row.spellID)
      r.btn:SetLabel(inIt and "|cff66d17aIn batch|r" or "+ Batch")
      r.btn:SetTint(inIt and C.good or nil)
    end
    r:Show()
  end
  for i = #list + 1, #win.rows do win.rows[i].e = nil; win.rows[i]:Hide() end
  win.empty:SetText(#list > 0 and "" or not line and "No crafting profession on this character."
    or not ns.Professions.Scanned(line) and ("Open your " .. ns.Professions.Name(line) .. " window once so I know your recipes.")
    or EMPTY[tab])
  win.child:SetHeight(math.max(1, #list * ROW_H))
  Thumb()
end

function St.Toggle()
  if not win then Build() end
  if win:IsShown() then win:Hide() else win:Show() end
end
function St.ResetPlace() ns.db.stockPos = nil; if win then Place() end end

-- the button in the main window: how many top movers are running low
function St.ButtonLabel(short)
  if not ns.Sales.HistoryReady(time() - 7 * 86400) then return "Stock", 0 end -- (the count comes with the sales)
  local n = #St.Lists().low
  if n == 0 then return "Stock", n end
  return short and ("Stock  |cfff5cc55" .. n .. "|r") or ("Stock  |cfff5cc55" .. n .. " to restock|r"), n
end
function St.ButtonTip(owner)
  local K = ns.UI.Kit
  ns.UI.Tip(owner, "ANCHOR_BOTTOM")
  GameTooltip:AddLine("Stock")
  GameTooltip:AddLine("What you've crafted and still have, where it is and how it sells, for the professions on this character.", 1, 1, 1, true)
  GameTooltip:AddLine("What your other characters hold counts too, as of their last visit.", 0.6, 0.6, 0.6, true)
  local low = St.Lists().low
  if #low > 0 then
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("Top movers running low", 0.89, 0.71, 0.29)
    for i = 1, math.min(8, #low) do
      local n = low[i].st.total
      GameTooltip:AddDoubleLine(K.ItemName(low[i].id), n > 0 and (ns.ShortNum(n) .. " in stock") or "|cffeb6161Sold out|r", 1, 1, 1, 1, 1, 1)
    end
    if #low > 8 then GameTooltip:AddLine("+ " .. (#low - 8) .. " more", 0.6, 0.6, 0.6) end
  end
  GameTooltip:Show()
end

local waiting
local function Soon()
  if waiting or not (win and win:IsShown()) then return end
  waiting = true
  C_Timer.After(0.5, function() waiting = false; St.Refresh(true) end)
end
ns.On("DataChanged", Soon)
ns.RegisterEvent("BAG_UPDATE_DELAYED", Soon)
