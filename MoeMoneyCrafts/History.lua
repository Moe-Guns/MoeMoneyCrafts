-- Moe Money Crafts — Batches: a record of your last 20 batches on this character. Each line: when it started,
-- how many recipes, made X of Y, and how it ended (Finished / Closed early / Running now). Click a line for
-- what's in it; Closed early can be brought back (only what's left), Running now goes back to the box.
local _, ns = ...
local H = {}
ns.History = H

local ROWS, ROW_H = 20, 26
local LISTW, DETW = 470, 300
local W = 16 + LISTW + 14 + DETW + 16
local DLINES = 15
local win

local function When(t)
  if not t then return "?" end
  local now = date("*t")
  local d = date("*t", t)
  local clock = date("%I:%M %p", t):gsub("^0", "")
  if d.year == now.year and d.yday == now.yday then return "Today " .. clock end
  if (d.year == now.year and d.yday == now.yday - 1) or (now.yday == 1 and d.month == 12 and d.day == 31) then return "Yesterday " .. clock end
  return date("%b %d ", t) .. clock
end
local function Totals(rec)
  local made, planned = 0, 0
  for _, x in ipairs(rec.list or {}) do made = made + (x.made or 0); planned = planned + (x.planned or 0) end
  return made, planned
end
local function Status(rec)
  local j = ns.Tracker.Job()
  if j and j.logId == rec.id then return "running" end
  if rec.status == "running" then return "closed" end -- (left running when the game closed: it can come back)
  return rec.status
end
local STATUS_TEXT = { running = "|cff66d17aRunning now|r", finished = "|cff9a9da4Finished|r", closed = "|cfff5cc55Closed early|r" }
local function RecipeName(x)
  local okR, row = pcall(ns.Engine.Row, x.line, x.spellID, 0)
  return (okR and row and ns.Engine.RecipeName(row)) or ("recipe " .. x.spellID), okR and row
end

local function Build()
  local K = ns.UI.Kit
  local C = K.C
  win = CreateFrame("Frame", "MoeMoneyCraftsHistory", UIParent, "BackdropTemplate")
  win:SetSize(W, 84 + ROWS * ROW_H)
  win:SetScale(ns.Scale())
  win:SetFrameStrata("HIGH")
  win:SetClampedToScreen(true)
  win:SetMovable(true); win:EnableMouse(true); win:RegisterForDrag("LeftButton")
  win:SetScript("OnDragStart", win.StartMoving)
  win:SetScript("OnDragStop", win.StopMovingOrSizing)
  K.Paint(win, C.bg, C.border)
  win:SetPoint("CENTER", UIParent, "CENTER", 60, 40)
  tinsert(UISpecialFrames, "MoeMoneyCraftsHistory")
  local title = K.Text(win, 17, C.accent)
  title:SetPoint("TOPLEFT", 16, -14); title:SetText("Batches")
  win.title = title
  local close = K.Button(win, 26, 26, "×", 16)
  close:SetPoint("TOPRIGHT", -10, -10)
  close:SetScript("OnClick", function() win:Hide() end)
  win.sub = K.Text(win, 12, C.dim)
  win.sub:SetPoint("TOPLEFT", 16, -38)
  win.sub:SetText("Your last 20 batches. Click one to see what's in it.")
  win.rows = {}
  for i = 1, ROWS do
    local r = CreateFrame("Button", nil, win, "BackdropTemplate")
    r:SetSize(LISTW, ROW_H - 3)
    r:SetPoint("TOPLEFT", 16, -62 - (i - 1) * ROW_H)
    K.Paint(r, C.row, C.border)
    r.when = K.Text(r, 12, C.text); r.when:SetPoint("LEFT", 6, 0); r.when:SetWidth(122)
    r.n = K.Text(r, 12, C.dim); r.n:SetPoint("LEFT", r.when, "RIGHT", 2, 0); r.n:SetWidth(72)
    r.made = K.Text(r, 12, C.text); r.made:SetPoint("LEFT", r.n, "RIGHT", 2, 0); r.made:SetWidth(100)
    r.state = K.Text(r, 12, C.text); r.state:SetPoint("LEFT", r.made, "RIGHT", 2, 0); r.state:SetWidth(84)
    r.btn = K.Button(r, 76, 19, "Bring back", 11)
    r.btn:SetPoint("RIGHT", -3, 0)
    r.btn:SetScript("OnClick", function(self)
      local rec = self:GetParent().rec
      if rec then ns.Tracker.ResumeLog(rec.id); H.Refresh() end
    end)
    r:SetScript("OnClick", function(self) if self.rec then H.sel = self.rec.id; H.Refresh() end end)
    r:Hide()
    win.rows[i] = r
  end
  -- what's in the one you clicked
  local d = CreateFrame("Frame", nil, win, "BackdropTemplate")
  d:SetPoint("TOPLEFT", 16 + LISTW + 14, -62)
  d:SetSize(DETW, ROWS * ROW_H - 3)
  K.Paint(d, C.row, C.border)
  d.head = K.Text(d, 13, C.accent); d.head:SetPoint("TOPLEFT", 10, -10); d.head:SetPoint("RIGHT", -10, 0)
  d.sub = K.Text(d, 11, C.dim); d.sub:SetPoint("TOPLEFT", d.head, "BOTTOMLEFT", 0, -4); d.sub:SetPoint("RIGHT", -10, 0)
  d.sub:SetWordWrap(true)
  d.lines = {}
  for i = 1, DLINES do
    local l = {}
    l.name = K.Text(d, 12, C.text); l.name:SetPoint("TOPLEFT", 10, -54 - (i - 1) * 22); l.name:SetWidth(170); l.name:SetWordWrap(false)
    l.made = K.Text(d, 12, C.text, "RIGHT"); l.made:SetPoint("TOPRIGHT", -84, -54 - (i - 1) * 22); l.made:SetWidth(50)
    l.earned = K.Text(d, 12, C.text, "RIGHT"); l.earned:SetPoint("TOPRIGHT", -10, -54 - (i - 1) * 22); l.earned:SetWidth(72)
    d.lines[i] = l
  end
  d.more = K.Text(d, 11, C.dim); d.more:SetPoint("TOPLEFT", 10, -54 - DLINES * 22)
  d.total = K.Text(d, 12, C.text); d.total:SetPoint("BOTTOMLEFT", 10, 10); d.total:SetPoint("RIGHT", -10, 0)
  -- the sum, under a batch with real costs (lines without a number aren't shown, the rest close up)
  d.sums = {}
  for i = 1, 5 do
    local l = {}
    l.left = K.Text(d, i == 5 and 13 or 12, C.text); l.left:SetWordWrap(false)
    l.right = K.Text(d, i == 5 and 13 or 12, C.text, "RIGHT"); l.right:SetWidth(90)
    d.sums[i] = l
  end
  d.rule = d:CreateTexture(nil, "ARTWORK"); d.rule:SetColorTexture(1, 1, 1, 0.15)
  d.rule:SetPoint("BOTTOMLEFT", 10, 30); d.rule:SetPoint("BOTTOMRIGHT", -10, 30); d.rule:SetHeight(1)
  win.detail = d
  win.empty = K.Text(win, 13, C.dim)
  win.empty:SetPoint("TOPLEFT", 26, -80)
  win:SetScript("OnShow", function() H.Refresh() end)
  win:Hide()
end

function H.Refresh()
  if not (win and win:IsShown()) then return end
  local K = ns.UI.Kit
  local log = ns.char and ns.char.batchLog or {}
  win.title:SetText("Batches — " .. (ns.char and ns.char.name or UnitName("player") or ""))
  if H.sel and not ns.Tracker.LogFind(H.sel) then H.sel = nil end
  if not H.sel and log[1] then H.sel = log[1].id end
  for i, r in ipairs(win.rows) do
    local rec = log[i]
    r.rec = rec
    if rec then
      local made, planned = Totals(rec)
      local st = Status(rec)
      r.when:SetText(When(rec.started))
      r.n:SetText(#rec.list .. (#rec.list == 1 and " recipe" or " recipes"))
      r.made:SetText("made " .. made .. " of " .. planned)
      r.state:SetText(STATUS_TEXT[st] or st)
      r.btn:SetShown(st ~= "finished")
      r.btn:SetLabel(st == "running" and "Show box" or "Bring back")
      if H.sel == rec.id then r:SetBackdropBorderColor(0.89, 0.71, 0.29, 1) else r:SetBackdropBorderColor(unpack(K.C.border)) end
      r:Show()
    else
      r:Hide()
    end
  end
  win.empty:SetText(#log == 0 and "No batches yet — Start one and it shows up here." or "")
  local d = win.detail
  local rec = H.sel and ns.Tracker.LogFind(H.sel)
  d:SetShown(rec ~= nil)
  if not rec then return end
  local made, planned = Totals(rec)
  local st = Status(rec)
  d.head:SetText(When(rec.started) .. "  ·  " .. (STATUS_TEXT[st] or st))
  d.sub:SetText("made " .. made .. " of " .. planned .. (st == "closed" and ("  ·  " .. (planned - made) .. " left") or "")
    .. (rec.ended and ("  ·  ended " .. When(rec.ended)) or "")
    .. (rec.skipped and ("  ·  " .. rec.skipped .. " not counted below (a mat has no price)") or ""))
  local real = ns.Tracker.LogReal(rec)
  for i, l in ipairs(d.lines) do
    local x = rec.list[i]
    if x then
      local name = RecipeName(x)
      local done = (x.made or 0) >= (x.planned or 0)
      l.name:SetText((done and "|cff66d17a" or "") .. name .. (done and "|r" or ""))
      l.made:SetText((x.made or 0) .. "/" .. (x.planned or 0))
      local e = x.earned or 0
      if rec.real then e = ns.Tracker.LogNet(x) end
      if e and x.used and not x.out then l.earned:SetText("|cff9a9da4used|r") -- (every one went into another recipe of the batch)
      else l.earned:SetText(e and (x.made or 0) > 0 and ((e >= 0 and "|cff66d17a" or "|cffeb6161") .. K.SignedMoney(e) .. "|r") or "") end
      l.name:Show(); l.made:Show(); l.earned:Show()
    else
      l.name:Hide(); l.made:Hide(); l.earned:Hide()
    end
  end
  d.more:SetText(#rec.list > DLINES and ("+ " .. (#rec.list - DLINES) .. " more") or "")
  local e = rec.earned or 0
  local y = 36
  local function Sum(l, left, v)
    local on = real ~= nil and (v ~= nil and math.abs(v) >= 0.5)
    l.left:SetShown(on); l.right:SetShown(on)
    if not on then return end
    l.left:ClearAllPoints(); l.left:SetPoint("BOTTOMLEFT", 10, y)
    l.right:ClearAllPoints(); l.right:SetPoint("BOTTOMRIGHT", -10, y)
    l.left:SetText(left); l.right:SetText((v < 0 and "|cffeb6161-" or "|cffffffff") .. ns.FormatMoney(math.abs(v)) .. "|r")
    y = y + 17
  end
  local s = d.sums
  Sum(s[4], "Lost deposits, station", real and -real.other)
  Sum(s[3], "Mats you already had  |cff9a9da4(AH price)|r", real and -real.had)
  Sum(s[2], "Mats you bought", real and -real.paid)
  Sum(s[1], "Sells for (after 5% cut)", real and real.sells)
  d.rule:SetShown(real ~= nil)
  s[5].left:SetShown(real ~= nil); s[5].right:SetShown(real ~= nil)
  if real then
    s[5].left:ClearAllPoints(); s[5].left:SetPoint("BOTTOMLEFT", 10, 10); s[5].left:SetText("Made you ≈")
    s[5].right:ClearAllPoints(); s[5].right:SetPoint("BOTTOMRIGHT", -10, 10)
    s[5].right:SetText((real.net >= 0 and "|cff66d17a" or "|cffeb6161") .. K.SignedMoney(real.net) .. "|r")
  end
  d.total:SetText(real and "" or rec.real and (made > 0 and "|cff9a9da4No prices for these mats yet.|r" or "|cff9a9da4Nothing made yet.|r") or made > 0 and ("Made you ≈ " .. (e >= 0 and "|cff66d17a" or "|cffeb6161") .. K.SignedMoney(e) .. "|r  |cff9a9da4(prices when crafted)|r") or "|cff9a9da4Nothing made yet.|r")
end

function H.Toggle()
  if not win then Build() end
  if win:IsShown() then win:Hide() else win:Show() end
end
