-- Moe Money Crafts — the small "current job" tracker: what you're making, the mats you still
-- need, and buy / craft buttons that light up where you are (AH, vendor, profession window).
local _, ns = ...
local T = {}
ns.Tracker = T

local K -- UI kit (colors, Paint, Text, Button…), filled at Init
local frame, rows = nil, {}
local MAXROWS = 40 -- (the batch window scrolls)
local MAXREC = 40 -- most recipes in one batch (the left side scrolls)
local WIDTH = 380
-- a batch (2+ recipes) gets the wide window: recipes on the left, the picked one's mats on the right
-- a fixed-size box; both sides scroll (mouse wheel), so a big batch never pushes Craft off the screen
local WIDE, TALL, LEFTW, RIGHTX = 800, 560, 330, 360
local RIGHTW = WIDE - RIGHTX - 20
T.sel = nil -- the recipe picked on the left (spellID), nil = All recipes

local function Job() return ns.char and ns.char.job end
local CanMakeN -- (defined below; the recipe rows' tooltips use it too)
T.Job = Job

-- ---------------------------------------------------------------- cooldowns (transmutes, Philosopher's Stone…)
-- seconds left on a craft's cooldown, or nil. What the game reports is remembered (ns.char.cd) so it still shows
-- with the profession window closed.
local function Num(v) return type(v) == "number" and not (issecretvalue and issecretvalue(v)) and v or nil end
function T.CooldownLeft(spellID)
  if not spellID then return nil end
  local left
  if C_TradeSkillUI and C_TradeSkillUI.GetRecipeCooldown then
    local ok, cd = pcall(C_TradeSkillUI.GetRecipeCooldown, spellID)
    cd = ok and Num(cd)
    if cd and cd > 0 then left = cd end
  end
  local useItem = ns.RecipeData[spellID] and ns.RecipeData[spellID].useItem
  if not left and useItem then
    -- the Salt Shaker: its cooldown is the item's (needs no profession window)
    local ok, start, dur = pcall(function()
      if C_Container and C_Container.GetItemCooldown then return C_Container.GetItemCooldown(useItem) end
      if GetItemCooldown then return GetItemCooldown(useItem) end
    end)
    start, dur = ok and Num(start), ok and Num(dur)
    if start and dur and start > 0 and dur > 2 then left = start + dur - GetTime() end
  end
  if not left then
    local ok, start, dur = pcall(function()
      if C_Spell and C_Spell.GetSpellCooldown then
        local c = C_Spell.GetSpellCooldown(spellID)
        if type(c) == "table" then return c.startTime, c.duration end
      end
      if GetSpellCooldown then return GetSpellCooldown(spellID) end
    end)
    start, dur = ok and Num(start), ok and Num(dur)
    if start and dur and start > 0 and dur > 2 then left = start + dur - GetTime() end -- (> 2: not the global cooldown)
  end
  if not ns.char then return left and left > 0 and left or nil end
  ns.char.cd = ns.char.cd or {}
  if left and left > 0 then ns.char.cd[spellID] = time() + left end
  local saved = ns.char.cd[spellID]
  if saved and saved > time() then return saved - time() end
  if saved then ns.char.cd[spellID] = nil end
  return nil
end
function T.CDText(secs)
  secs = math.max(0, secs or 0)
  if secs >= 86400 then return string.format("%dd %dh", math.floor(secs / 86400), math.floor(secs % 86400 / 3600)) end
  if secs >= 3600 then return string.format("%dh %dm", math.floor(secs / 3600), math.floor(secs % 3600 / 60)) end
  if secs >= 60 then return math.ceil(secs / 60) .. "m" end
  return "<1m"
end
-- when a cooldown the box is waiting on ends: a toast, and the box picks it back up
local cdWatch = {}
local function WatchCooldown(spellID, left, itemID)
  local ends = math.floor(time() + left)
  if cdWatch[spellID] == ends or not (C_Timer and C_Timer.After) then return end
  cdWatch[spellID] = ends
  C_Timer.After(left + 1, function()
    if cdWatch[spellID] ~= ends or T.CooldownLeft(spellID) then return end
    cdWatch[spellID] = nil
    local name = itemID and K and K.ItemName(itemID) or (ns.Engine.RecipeName({ spellID = spellID }) or "it")
    if ns.Toasts and ns.Toasts.Show then pcall(ns.Toasts.Show, itemID and ns.GetItemIcon(itemID), "Cooldown ready", "You can make " .. name .. " again.")
    else ns.Print("Cooldown ready: you can make " .. name .. " again.") end
    if T.Refresh then T.Refresh() end
  end)
end
T.WatchCooldown = WatchCooldown
-- a batch recipe that's left out for now: paused by you, or its own craft is on cooldown
local function Waiting(e) return e.paused or T.CooldownLeft(e.spellID) ~= nil end
T.Waiting = Waiting

-- ---------------------------------------------------------------- how long crafting takes
-- seconds per craft: what your own crafts took (learned from back-to-back casts, so it includes the gap
-- between them), else the game's cast time + a small gap. nil if neither is known.
function T.CraftSecs(spellID)
  local learned = ns.db and ns.db.craftSecs and ns.db.craftSecs[spellID]
  if learned then return learned, true end
  local cast = ns.Engine.CastSeconds(spellID)
  return cast and (cast + 0.3) or nil, false
end
-- "≈ 45s" / "≈ 4m" / "≈ 1h 10m"
function T.TimeText(secs)
  secs = math.floor((secs or 0) + 0.5)
  if secs < 60 then return "≈ " .. math.max(1, secs) .. "s" end
  if secs < 3600 then return "≈ " .. math.floor(secs / 60 + 0.5) .. "m" end
  return string.format("≈ %dh %dm", math.floor(secs / 3600), math.floor(secs % 3600 / 60))
end
-- "2m 31s" for the countdown
local function Clock(secs)
  secs = math.max(0, math.floor(secs + 0.5))
  if secs >= 3600 then return string.format("%dh %02dm", math.floor(secs / 3600), math.floor(secs % 3600 / 60)) end
  if secs >= 60 then return string.format("%dm %02ds", math.floor(secs / 60), secs % 60) end
  return secs .. "s"
end
-- the whole batch's crafting time (what's left, paused / on-cooldown recipes not counted); nil if unknown
local function BatchSecs(j)
  local total, known = 0, false
  for _, e in ipairs(j.list) do
    if e.qty > 0 and not Waiting(e) then
      local sec = T.CraftSecs(e.spellID)
      if sec then total = total + sec * e.qty; known = true end
    end
  end
  return known and total or nil
end
T.BatchSecs = BatchSecs
-- learn the real time per craft from back-to-back casts of the same recipe
local lastCast = {}
local function LearnCraft(spellID)
  local now = GetTime()
  local prev = lastCast[spellID]
  lastCast[spellID] = now
  if not prev then return end
  local dt = now - prev
  local cast = ns.Engine.CastSeconds(spellID) or 0
  if dt < 0.3 or dt > cast * 2 + 3 then return end -- you stopped in between: not a crafting pace
  ns.db.craftSecs = ns.db.craftSecs or {}
  local old = ns.db.craftSecs[spellID]
  ns.db.craftSecs[spellID] = old and (old * 0.8 + dt * 0.2) or dt
end
T.LearnCraft = LearnCraft
-- (No countdown on the Craft button — it sped up and slowed down and was confusing (Moe, 2026-12-12). The time
-- is a plain estimate on each recipe and in the title, and it updates as the box learns your real pace.)
function T.CountdownLabel() end

-- a job is a list of recipes (one, or a batch). j.line / j.spellID / j.qty / j.made always mirror
-- the recipe being made right now (j.cur), so everything that only knows "the job" keeps working.
local function Sync(j)
  if not j then return end
  if not j.list then j.list = { { line = j.line, spellID = j.spellID, qty = j.qty or 0, made = j.made or 0 } } end
  local idx = j.cur
  if not (idx and j.list[idx] and j.list[idx].qty > 0) then
    idx = nil
    for i, e in ipairs(j.list) do if e.qty > 0 and not Waiting(e) then idx = i break end end
    if not idx then for i, e in ipairs(j.list) do if e.qty > 0 then idx = i break end end end
  end
  j.cur = idx or #j.list
  local e = j.list[j.cur]
  if e then j.line, j.spellID, j.qty, j.made = e.line, e.spellID, e.qty, e.made or 0 end
  if j == Job() and T.LogSync then T.LogSync(j) end
end
T.Sync = Sync
local function Cur(j) Sync(j); return j and j.list[j.cur] end
local function Left(j) local n = 0; for _, e in ipairs(j.list) do n = n + math.max(0, e.qty) end return n end
-- can this recipe be crafted right now? (an item you use — the Salt Shaker — needs no profession window)
local function CanCraftNow(j)
  if not j then return false end
  local d = ns.RecipeData[j.spellID]
  if d and d.useItem then return (ns.GetItemCount(d.useItem) or 0) > 0 end
  return ns.Professions.CanCraft(j.line)
end
T.CanCraftNow = CanCraftNow
local function Paused(j) local n = 0; for _, e in ipairs(j.list) do if e.paused and e.qty > 0 then n = n + 1 end end return n end

-- a batch's crafting order: finished ones on top, then one you shift-clicked to go first, then the skill-up
-- recipes, the one that stops giving points soonest first (it turns green at the lowest skill: craft it while
-- it still pays, the higher ones keep giving points as you climb), then the rest in the order you added them
local function OrderBatch(j)
  if not (j and j.list and #j.list > 1) then return end
  local key, feeds, needs = {}, {}, {}
  for _, e in ipairs(j.list) do
    for _, r in ipairs(e.qty > 0 and not Waiting(e) and ns.RecipeData[e.spellID] and ns.RecipeData[e.spellID].reagents or {}) do needs[r.itemID] = true end
  end
  for _, e in ipairs(j.list) do
    local d = ns.RecipeData[e.spellID]
    if e.qty > 0 and d and d.output and needs[d.output.itemID] then feeds[e] = true end
  end
  for i, e in ipairs(j.list) do
    local th = ns.Thresholds[e.spellID]
    local E = ns.Engine
    local color = E.Color(e.line, e.spellID, ns.Professions.Skill(e.line) or 0)
    if e.qty <= 0 then key[e] = { 5, 0, 0, i } -- done: at the bottom, out of the way
    elseif Waiting(e) then key[e] = { 4, 0, 0, i } -- paused / on cooldown: last, out of the way
    elseif j.first == e.spellID then key[e] = { 1, 0, 0, i }
    elseif feeds[e] then key[e] = { 1.5, 0, 0, i } -- makes a mat another recipe here needs: craft it first
    elseif th and color ~= E.GREY and color ~= E.RED then key[e] = { 2, th[3] or 0, th[4] or 0, i }
    else key[e] = { 3, 0, 0, i } end
  end
  table.sort(j.list, function(a, b)
    local x, y = key[a], key[b]
    for k = 1, 4 do if x[k] ~= y[k] then return x[k] < y[k] end end
    return false
  end)
  j.cur = nil -- next up: the first unfinished one in this order (or the first one your bags can make)
end
T.OrderBatch = OrderBatch

-- the tracker holds a secure (craft) button, so it can't be hidden during combat: wait for it to end
local hideAfterCombat = false
local function SafeHide()
  if not frame then return end
  if InCombatLockdown() then hideAfterCombat = true return end
  frame:Hide()
end

-- buy vs make, one line (shown on the Make button's tooltip)
-- short money for narrow buttons: 38s, 1.2g, 45c
local function Compact(c)
  c = math.floor((c or 0) + 0.5)
  if c >= 10000 then return string.format(c >= 100000 and "%.0fg" or "%.1fg", c / 10000) end
  if c >= 100 then return math.floor(c / 100 + 0.5) .. "s" end
  return c .. "c"
end

-- live AH price vs the estimate from your last scan: nil (about the same), "up" (10%+), "way" (25%+), "down" (10%+ cheaper)
local function Drift(est, now)
  if not (est and now and est > 0) then return nil end
  local r = now / est
  if r >= 1.25 then return "way", r elseif r >= 1.10 then return "up", r elseif r <= 0.90 then return "down", r end
  return nil, r
end
T.Drift = Drift
local DRIFTCOL = { way = "|cffeb6161", up = "|cfff5cc55", down = "|cff66d17a" }

-- the estimate for a mat (from the last scan) is kept on the job while the AH is closed and frozen once live
-- prices come in, so the box can show what changed
local function EstUnit(j, m)
  j.est = j.est or {}
  if m.unit and (not m.live or j.est[m.itemID] == nil) then
    if not m.live then j.est[m.itemID] = m.unit else j.est[m.itemID] = j.est[m.itemID] or m.unit end
  end
  return j.est[m.itemID]
end
T.EstUnit = EstUnit

local function TipBuyVsMake(m)
  local d = m.makeSaves or 0
  local tt = m.makeSecs and (m.makeSecs >= 90 and (math.floor(m.makeSecs / 60 + 0.5) .. " min") or (math.ceil(m.makeSecs) .. " sec"))
  if math.abs(d) < math.max(100, 0.02 * (m.buyUnit or 0) * (m.short or 0)) then
    -- a few coppers either way isn't a reason to spend the time
    GameTooltip:AddLine("Same price either way" .. (tt and (" · buying saves ≈ " .. tt) or ""), 0.8, 0.8, 0.8, true)
  elseif d >= 0 then GameTooltip:AddLine("Making is cheaper by " .. ns.FormatMoney(d) .. (tt and (" · takes ≈ " .. tt) or ""), 0.4, 0.82, 0.48, true)
  else GameTooltip:AddLine("Buying is cheaper by " .. ns.FormatMoney(-d) .. (tt and (" · making ≈ " .. tt) or ""), 0.96, 0.8, 0.33, true) end
  if m.cd then GameTooltip:AddLine("Making it is on cooldown: " .. T.CDText(m.cd) .. ".", 0.96, 0.8, 0.33, true) end
end

-- a box you can type an amount into (−/+ still work): Enter or clicking away sets it, Esc puts it back
local function QtyBox(parent, size, w, h, getEntry)
  local box = CreateFrame("EditBox", nil, parent, "BackdropTemplate")
  box:SetSize(w, h)
  K.Paint(box, K.C.panel or { 0.1, 0.11, 0.12, 0.9 }, K.C.border)
  box:SetFont(STANDARD_TEXT_FONT, size, "")
  box:SetJustifyH("CENTER")
  box:SetAutoFocus(false)
  box:SetNumeric(true)
  box:SetMaxLetters(3)
  local function Apply(self)
    local e, n = getEntry(), tonumber(self:GetText())
    if e and n and n >= 1 then e.qty = math.min(999, n); Sync(Job()) end
    T.Refresh()
  end
  box:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
  box:SetScript("OnEditFocusLost", Apply)
  box:SetScript("OnEscapePressed", function(self) local e = getEntry(); self:SetText(e and e.qty or ""); self:ClearFocus() end)
  return box
end
-- show the amount, but never under your cursor while you're typing
local function ShowQty(box, n)
  if not (box.HasFocus and box:HasFocus()) then box:SetText(n) end
end

-- ---------------------------------------------------------------- batch history (the last 20, per character)
-- every batch gets a record when it starts: each recipe's planned / made, what the crafts made you (at the
-- prices when you made them), and how it ended — Finished, or Closed early (those can be brought back)
local LOGMAX = 20
function T.LogFind(id)
  for _, r in ipairs(ns.char and ns.char.batchLog or {}) do if r.id == id then return r end end
end
local function LogNew(j)
  ns.char.batchLog = ns.char.batchLog or {}
  local id = (ns.db.logSeq or 0) + 1
  ns.db.logSeq = id
  local rec = { id = id, started = time(), status = "running", list = {}, earned = 0 }
  table.insert(ns.char.batchLog, 1, rec)
  while #ns.char.batchLog > LOGMAX do table.remove(ns.char.batchLog) end
  j.logId = id
  return rec
end
function T.LogSync(j)
  if not (j and j.list and ns.char) then return end
  local rec = j.logId and T.LogFind(j.logId) or LogNew(j)
  local inJob = {}
  for _, e in ipairs(j.list) do
    inJob[e.spellID] = true
    local r
    for _, x in ipairs(rec.list) do if x.spellID == e.spellID then r = x end end
    if not r then r = { line = e.line, spellID = e.spellID, earned = 0 }; rec.list[#rec.list + 1] = r end
    r.made = e.made or 0
    r.planned = math.max(0, e.qty or 0) + r.made
  end
  -- taken out of the box: gone if nothing was made, otherwise kept as what you made
  for i = #rec.list, 1, -1 do
    local x = rec.list[i]
    if not inJob[x.spellID] then
      if (x.made or 0) == 0 then table.remove(rec.list, i) else x.planned = x.made end
    end
  end
  rec.status, rec.ended = "running", nil
  return rec
end
local function LogEnd(j)
  local rec = j and j.logId and T.LogFind(j.logId)
  if not rec then return end
  T.LogSync(j)
  rec.ended = time()
  rec.status = Left(j) > 0 and "closed" or "finished"
  if #rec.list == 0 then
    for i, r in ipairs(ns.char.batchLog) do if r == rec then table.remove(ns.char.batchLog, i) break end end
  end
end
local function LogCraft(j, spellID)
  local rec = j and j.logId and T.LogFind(j.logId)
  if not rec then return end
  local okR, row = pcall(ns.Engine.Row, ns.RecipeData[spellID] and ns.RecipeData[spellID].skillLine, spellID, 0)
  local p = okR and row and row.profit
  if not p then return end
  rec.earned = (rec.earned or 0) + p
  for _, x in ipairs(rec.list) do if x.spellID == spellID then x.earned = (x.earned or 0) + p end end
end
-- bring a Closed-early batch back: what's left of each recipe, what you made stays counted
function T.ResumeLog(id)
  if InCombatLockdown() then ns.Print("Can't open the box in combat — try again after.") return end
  local rec = T.LogFind(id)
  if not rec then return end
  local j = Job()
  if j and j.logId == id then ns.char.trackerMin = nil; ns.UI.HideAll(); T.Show() return end
  if j then T.Stop() end -- the one you're making is kept (Closed early) — it can come back the same way
  local list = {}
  for _, x in ipairs(rec.list) do
    list[#list + 1] = { line = x.line, spellID = x.spellID, qty = math.max(0, (x.planned or 0) - (x.made or 0)), made = x.made or 0 }
  end
  if ns.char.lastJob and ns.char.lastJob.logId == id then ns.char.lastJob = nil end
  ns.char.job = { list = list, logId = id }
  Sync(ns.char.job)
  ns.char.trackerMin = nil
  ns.UI.HideAll(); T.Show()
  if ns.History and ns.History.Refresh then ns.History.Refresh() end
end

-- ---------------------------------------------------------------- start / stop
function T.Start(line, spellID, qty)
  qty = math.max(1, qty or ns.DEFAULT_BATCH)
  local j = Job()
  -- already part of what you're making: just set its count and show the box (never wipes a batch)
  if j and spellID then
    Sync(j)
    for i, e in ipairs(j.list) do
      if e.spellID == spellID then
        e.qty = qty; j.cur = i; Sync(j)
        if ns.char then ns.char.trackerMin = nil end
        ns.UI.HideAll(); T.Show()
        return
      end
    end
  end
  -- something already running and this isn't in it: it joins that batch (starting it never wipes a batch)
  local enchantNew = ns.Enchant and line == ns.Enchant.LINE and ns.Enchant.EnchantSlot and ns.Enchant.EnchantSlot(spellID) ~= nil
  if j and line and spellID and not enchantNew and #j.list < MAXREC then
    j.list[#j.list + 1] = { line = line, spellID = spellID, qty = qty, made = 0 }
    j.cur = #j.list; Sync(j)
    if ns.char then ns.char.trackerMin = nil end
    ns.UI.HideAll(); T.Show()
    return
  end
  if j and Left(j) > 0 then T.SaveLast(j) end
  if j then LogEnd(j) end
  -- the batch you put together (+ Batch), plus this recipe if it isn't in it yet
  local list = {}
  -- an enchant is cast one at a time onto an item: it's never part of a batch
  -- (wands, rods and oils are items: they batch like any other craft)
  local enchant = ns.Enchant and line == ns.Enchant.LINE and ns.Enchant.EnchantSlot and ns.Enchant.EnchantSlot(spellID) ~= nil
  for _, e in ipairs(not enchant and ns.char.batch or {}) do list[#list + 1] = { line = e.line, spellID = e.spellID, qty = e.qty, made = 0 } end
  if line and spellID then
    local found
    for _, e in ipairs(list) do if e.spellID == spellID then found = e end end
    if found then found.qty = qty
    else list[#list + 1] = { line = line, spellID = spellID, qty = qty, made = 0 } end
  end
  if #list == 0 then return end
  if not enchant then ns.char.batch = nil end
  ns.char.job = { list = list }
  Sync(ns.char.job)
  ns.char.trackerMin = nil
  ns.UI.HideAll()
  T.Show()
end

-- a batch that closes before it's finished is kept (one), so a key / "/mmc batch" brings it back
function T.SaveLast(j)
  if not (j and j.list and ns.char) then return end
  local copy = {}
  for _, e in ipairs(j.list) do copy[#copy + 1] = { line = e.line, spellID = e.spellID, qty = e.qty, made = e.made or 0, paused = e.paused } end
  ns.char.lastJob = { list = copy, closed = time(), logId = j.logId }
end
function T.Resume()
  if InCombatLockdown() then ns.Print("Can't open the box in combat — try again after.") return end
  if not Job() and ns.char and ns.char.lastJob and ns.char.lastJob.list and #ns.char.lastJob.list > 0 then
    ns.char.job = ns.char.lastJob; ns.char.job.closed = nil
    if ns.char.job.logId and not T.LogFind(ns.char.job.logId) then ns.char.job.logId = nil end
    ns.char.lastJob = nil
    Sync(ns.char.job)
    ns.Print("Your batch is back.")
  end
  if not Job() then ns.Print("No batch to bring back.") return end
  ns.char.trackerMin = nil
  T.Show()
end
_G.MoeMoneyCrafts_Batch = function() T.Resume() end
_G["BINDING_NAME_MOEMONEYCRAFTS_BATCH"] = "Batch box: show / bring back"

function T.Stop()
  local j = Job()
  if j then LogEnd(j) end
  if j and Left(j) > 0 then
    T.SaveLast(j)
    local key = GetBindingKey and GetBindingKey("MOEMONEYCRAFTS_BATCH")
    ns.Print("Batch closed with " .. Left(j) .. " left to make. Bring it back: " .. (key and (key .. " or ") or "") .. "/mmc batch")
  end
  T.sel = nil
  if ns.char then ns.char.trackerMin = nil end
  if T.mini then T.mini:Hide() end
  if ns.BagGlow then ns.BagGlow.Set(nil) end
  ns.char.job = nil
  SafeHide()
  if ns.UI and ns.UI.Refresh then pcall(ns.UI.Refresh) end
  if ns.History and ns.History.Refresh then pcall(ns.History.Refresh) end -- the main window's bar: "Batch closed · Bring back »"
end

-- ---------------------------------------------------------------- batch
-- + Batch on a recipe: adds it to what you're making now, or (nothing started) to the batch that
-- Start » begins. Clicking it again takes it out — nothing else is touched.
function T.CanBatch(row)
  -- enchants go onto an item one at a time (never batched); Enchanting's items — wands, rods, oils — do batch
  return row and row.known and not row.noItem
    and not (ns.Enchant and row.line == ns.Enchant.LINE and ns.Enchant.EnchantSlot and ns.Enchant.EnchantSlot(row.spellID) ~= nil)
end
function T.Batch()
  local j = Job()
  if j then Sync(j); return j.list, true end
  return ns.char.batch or {}, false
end
function T.InBatch(spellID)
  local list = T.Batch()
  for i, e in ipairs(list) do if e.spellID == spellID then return i, e end end
end
local function AfterBatchChange()
  local j = Job()
  if j then
    if #j.list == 0 then T.Stop() else Sync(j); T.Refresh() end
  end
  if ns.UI.RefreshCraft then ns.UI.RefreshCraft() end
end
function T.Remove(spellID)
  local list, active = T.Batch()
  for i, e in ipairs(list) do
    if e.spellID == spellID then
      table.remove(list, i)
      local j = Job()
      if active and j then j.cur = nil end
      if not active and #list == 0 then ns.char.batch = nil end
      AfterBatchChange()
      return true
    end
  end
  return false
end
function T.ToggleBatch(line, spellID, qty)
  if T.Remove(spellID) then return false end
  local list, active = T.Batch()
  if #list >= MAXREC then ns.Print("A batch holds up to " .. MAXREC .. " recipes.") return false end
  if not active then ns.char.batch = ns.char.batch or {}; list = ns.char.batch end
  list[#list + 1] = { line = line, spellID = spellID, qty = math.max(1, qty or ns.DEFAULT_BATCH), made = 0 }
  AfterBatchChange()
  return true
end
function T.ClearBatch()
  if Job() then T.Stop() end
  ns.char.batch = nil
  if ns.UI.RefreshCraft then ns.UI.RefreshCraft() end
end

-- the item itself (stats, armor, what it gives) in a second tooltip beside the batch row's tooltip
local itemTip
function T.ShowItemTip(itemID)
  if not (itemID and GameTooltip:IsShown()) then return end
  if not itemTip then
    itemTip = CreateFrame("GameTooltip", "MoeMoneyCraftsItemTip", UIParent, "GameTooltipTemplate")
    itemTip:SetClampedToScreen(true)
  end
  itemTip:SetOwner(GameTooltip, "ANCHOR_NONE")
  itemTip:ClearAllPoints()
  local left = GameTooltip:GetLeft() or 0
  if left > 260 then itemTip:SetPoint("TOPRIGHT", GameTooltip, "TOPLEFT", -2, 0)
  else itemTip:SetPoint("TOPLEFT", GameTooltip, "BOTTOMLEFT", 0, -2) end
  itemTip:SetItemByID(itemID)
  itemTip:Show()
end
function T.HideItemTip() if itemTip then itemTip:Hide() end end

-- ---------------------------------------------------------------- needed nearby (Tanning Rack, Iron Oven, Anvil…)
-- What the batch's recipes need nearby or in your bags, one line each, at the top of the right side: whether
-- you have it, what it costs, Buy (AH / merchant), Make (if you know a recipe for it). Hovering a line lights
-- up the recipes that need it.
local NEED_MAX, NEED_H = 6, 28
-- tools that count once they're in your bags
local NEED_TOOLS = { ["Blacksmith Hammer"] = 5956, ["Arclight Spanner"] = 6219, ["Flint and Tinder"] = 4471,
  ["Philosopher's Stone"] = 9149, ["Runed Copper Rod"] = 6218, ["Runed Silver Rod"] = 6339, ["Runed Golden Rod"] = 11130,
  ["Runed Truesilver Rod"] = 11145, ["Runed Arcanite Rod"] = 16207, ["Gyromatic Micro-Adjustor"] = 10498 }
-- places in the world (nothing to buy): where to find one
local NEED_PLACES = { Anvil = "any town with a blacksmith", Forge = "any town with a blacksmith",
  ["Black Forge"] = "Blackrock Depths", ["Black Anvil"] = "Blackrock Depths", ["Arcane Forge"] = "Silvermoon / Exodar",
  ["Alchemy Lab"] = "next to an alchemy trainer", ["Cooking Fire"] = "light one: Cooking › Camping › Basic Campfire" }
-- a better tool does the job of a lesser one: any higher runed rod works where a lower one is asked for
local NEED_BETTER = {
  ["Runed Copper Rod"] = { 6339, 11130, 11145, 16207 },
  ["Runed Silver Rod"] = { 11130, 11145, 16207 },
  ["Runed Golden Rod"] = { 11145, 16207 },
  ["Runed Truesilver Rod"] = { 16207 },
}
local needNames, needScanAt = {}, nil
-- the item a requirement is, by its name (nil = a place, or not found)
function T.NeedItem(name)
  for _, st in ipairs(ns.StationData or {}) do if st.name == name and st.item then return st.item end end
  if NEED_TOOLS[name] then return NEED_TOOLS[name] end
  if NEED_PLACES[name] then return nil end
  if needNames[name] then return needNames[name] end
  -- something crafted (a camp station like an Iron Oven): find it among what recipes make, by name
  -- (a few tries a session at most: looking up thousands of item names asks the server about the ones not loaded)
  if needScanAt and (GetTime() - needScanAt < 30 or (T.needScans or 0) >= 3) then return nil end
  needScanAt = GetTime()
  T.needScans = (T.needScans or 0) + 1
  for _, d in pairs(ns.RecipeData or {}) do
    local id = d.output and d.output.itemID
    if id then
      local n = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id) or (GetItemInfo and GetItemInfo(id))
      if n then needNames[n] = needNames[n] or id end
    end
  end
  return needNames[name]
end
-- the open profession window's answer: true / false, nil = can't tell (window closed)
local function NeedMet(spellID, name)
  local f = C_TradeSkillUI and C_TradeSkillUI.GetRecipeRequirements
  local d = ns.RecipeData[spellID]
  if not (f and d and ns.Professions.CanCraft and ns.Professions.CanCraft(d.skillLine)) then return nil end
  local ok, reqs = pcall(f, spellID)
  if not (ok and type(reqs) == "table") then return nil end
  for _, r in ipairs(reqs) do if type(r) == "table" and r.name == name then return r.met and true or false end end
end
local function NeedNames(spellID)
  local req = ns.db and ns.db.recipeReq and ns.db.recipeReq[spellID]
  if type(req) == "table" and req[1] then return req end
  local st = ns.Engine.Station(spellID)
  return st and { st.name } or {}
end
-- everything the batch's recipes (still to make) need: { name, spells = { [spellID] = true }, itemID, place, met, have, ok }
function T.Needs(j)
  local out, byName = {}, {}
  for _, e in ipairs(j and j.list or {}) do
    if (e.qty or 0) > 0 then
      for _, name in ipairs(NeedNames(e.spellID)) do
        local n = byName[name]
        if not n then
          n = { name = name, spells = {} }
          byName[name] = n; out[#out + 1] = n
        end
        n.spells[e.spellID] = true
        local m = NeedMet(e.spellID, name)
        if m ~= nil then n.met = m end
      end
    end
  end
  for _, n in ipairs(out) do
    n.place = NEED_PLACES[n.name]
    n.itemID = T.NeedItem(n.name)
    n.tool = NEED_TOOLS[n.name] ~= nil
    n.have = n.itemID and (ns.GetItemCount(n.itemID) or 0) or 0
    for _, id in ipairs(NEED_BETTER[n.name] or {}) do
      local c = ns.GetItemCount(id) or 0
      if c > 0 then n.have = n.have + c; n.better = n.better or id end
    end
    n.ok = n.met == true or (n.tool and n.have > 0)
  end
  -- the ones you still need first
  table.sort(out, function(a, b) if a.ok ~= b.ok then return not a.ok end return a.name < b.name end)
  return out
end
-- what one costs: price, where ("AH" / "vendor"), and a recipe you know that makes it
function T.NeedPrice(itemID)
  if not itemID then return nil end
  if ns.Vendor.IsVendorItem(itemID) then return ns.Vendor.Price(itemID), "vendor" end
  local buyUnit, makeUnit, makeSpell = ns.Engine.MatOptions(itemID)
  local live = ns.Engine.LiveUnit(itemID)
  return live or buyUnit, "AH", makeSpell, makeUnit
end
function T.NeedBuy(n)
  if not (n and n.itemID) then return end
  local unit, where = T.NeedPrice(n.itemID)
  if where == "vendor" then
    if ns.Vendor.MerchantIndex(n.itemID) and ns.Vendor.Buy(n.itemID, 1) then ns.Print("Bought " .. K.ItemName(n.itemID) .. ".") end
    return
  end
  if not ns.AH.IsOpen() then return end
  local p = ns.AH.purchase
  if p and p.itemID == n.itemID and p.stage == "confirm" then ns.AH.Confirm() return end
  if not p then ns.AH.StartBuy(n.itemID, 1, unit) end
end
function T.NeedMake(n)
  local _, _, spell = T.NeedPrice(n and n.itemID)
  local j = Job()
  if not (spell and j) then return end
  if not T.InBatch(spell) then T.ToggleBatch(ns.RecipeData[spell].skillLine, spell, 1) end
  j = Job()
  if j then j.first = spell; Sync(j) end
  T.Refresh()
end
-- light up the batch recipes that need it (hovering its line); nil = none
function T.HighlightNeed(spells)
  for _, rr in ipairs(frame and frame.recs or {}) do
    local e = rawget(rr, "entry")
    if rr.needHl then rr.needHl:SetShown(spells ~= nil and e ~= nil and spells[e.spellID] == true) end
  end
end
local function BuildNeeds()
  local C = K.C
  local box = CreateFrame("Frame", nil, frame, "BackdropTemplate")
  K.Paint(box, { 0.14, 0.12, 0.07, 1 }, { 0.42, 0.35, 0.14, 1 })
  box.head = K.Text(box, 11, C.accent); box.head:SetPoint("TOPLEFT", 8, -6)
  box.head:SetText("NEEDED NEARBY")
  box.lines = {}
  for i = 1, NEED_MAX do
    local l = CreateFrame("Button", nil, box)
    l:SetHeight(NEED_H - 2)
    l:SetPoint("TOPLEFT", 6, -20 - (i - 1) * NEED_H); l:SetPoint("RIGHT", -6, 0)
    l.icon = l:CreateTexture(nil, "ARTWORK"); l.icon:SetSize(20, 20); l.icon:SetPoint("LEFT", 2, 0)
    l.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    l.make = K.Button(l, 52, 22, "Make", 11); l.make:SetPoint("RIGHT", 0, 0)
    l.buy = K.Button(l, 84, 22, "", 11); l.buy:SetPoint("RIGHT", l.make, "LEFT", -4, 0)
    if l.buy.SetMotionScriptsWhileDisabled then l.buy:SetMotionScriptsWhileDisabled(true) end
    l.name = K.Text(l, 12, C.text); l.name:SetPoint("LEFT", l.icon, "RIGHT", 6, 0); l.name:SetWidth(130); l.name:SetWordWrap(false)
    l.state = K.Text(l, 11, C.dim); l.state:SetPoint("LEFT", l.name, "RIGHT", 4, 0); l.state:SetPoint("RIGHT", l.buy, "LEFT", -4, 0)
    l.state:SetWordWrap(false)
    l.buy:SetScript("OnClick", function() T.NeedBuy(l.need) end)
    l.make:SetScript("OnClick", function() T.NeedMake(l.need) end)
    local function enter(self)
      local n = l.need
      if not n then return end
      T.HighlightNeed(n.spells)
      GameTooltip:SetOwner(self, "ANCHOR_LEFT")
      GameTooltip:AddLine(n.name)
      local names = {}
      for spellID in pairs(n.spells) do
        local okR, row = pcall(ns.Engine.Row, ns.RecipeData[spellID].skillLine, spellID, 0)
        names[#names + 1] = (okR and row and ns.Engine.RecipeName(row)) or tostring(spellID)
      end
      table.sort(names)
      GameTooltip:AddLine("Needed by: " .. table.concat(names, ", "), 1, 1, 1, true)
      if n.met == true then GameTooltip:AddLine("There's one nearby.", 0.4, 0.82, 0.48)
      elseif n.met == false then GameTooltip:AddLine("Not nearby.", 0.92, 0.38, 0.38)
      else GameTooltip:AddLine("Open the profession window to check if one is nearby.", 0.6, 0.6, 0.6, true) end
      if n.place then GameTooltip:AddLine("Where: " .. n.place, 0.6, 0.6, 0.6, true) end
      if n.itemID and not n.tool and n.have > 0 then GameTooltip:AddLine("You have " .. n.have .. " in your bags — place one to use it.", 0.96, 0.8, 0.33, true) end
      GameTooltip:Show()
    end
    local function leave() GameTooltip:Hide(); T.HighlightNeed(nil) end
    l:SetScript("OnEnter", enter); l:SetScript("OnLeave", leave)
    l.buy:SetScript("OnEnter", enter); l.buy:SetScript("OnLeave", leave)
    l.make:SetScript("OnEnter", enter); l.make:SetScript("OnLeave", leave)
    l:Hide()
    box.lines[i] = l
  end
  box:Hide()
  frame.needBox = box
end
-- fill the lines; returns the height the block takes (0 = nothing needed)
function T.RefreshNeeds(j)
  local box = frame and frame.needBox
  if not box then return 0 end
  local needs = T.Needs(j)
  T.needs = needs
  if #needs == 0 then box:Hide() return 0 end
  local p = ns.AH.purchase
  local search = {}
  for i, l in ipairs(box.lines) do
    local n = needs[i]
    l.need = n
    if n then
      l.icon:SetTexture(n.itemID and ns.GetItemIcon(n.itemID) or 134400)
      l.name:SetText(n.name) -- (the name the game uses for it; the item's own name may not be loaded yet)
      local st
      if n.met == true then st = "|cff66d17a✓ nearby|r"
      elseif n.tool and n.have > 0 then st = n.better and ("|cff66d17a✓ " .. K.ItemName(n.better) .. "|r") or "|cff66d17a✓ in bags|r"
      elseif n.have > 0 then st = "|cfff5cc55in bags — place it|r"
      elseif n.met == false then st = "|cffeb6161✗ not nearby|r"
      elseif n.place then st = "|cff9a9da4" .. n.place .. "|r"
      else st = "|cff9a9da4needs one nearby|r" end
      l.state:SetText(st)
      local unit, where, makeSpell, makeUnit = T.NeedPrice(n.itemID)
      local wantBuy = not n.ok and n.have == 0 and n.itemID ~= nil and not n.place
      -- runed rods bind on pickup: never on the AH (Make only)
      local bop = n.name:find("^Runed .* Rod$") ~= nil
      l.buy:SetShown(wantBuy and not bop and (unit ~= nil or where == "AH"))
      if l.buy:IsShown() then
        if where == "vendor" then
          if ns.Vendor.MerchantIndex(n.itemID) then l.buy:SetLabel("Buy " .. Compact(unit)); l.buy:Enable()
          else l.buy:SetLabel("|cff8cbfffVendor " .. Compact(unit) .. "|r"); l.buy:Disable() end
        elseif not ns.AH.IsOpen() then
          l.buy:SetLabel("|cff8a8d94AH " .. (unit and ("≈" .. Compact(unit)) or "?") .. "|r"); l.buy:Disable()
        elseif p and p.itemID == n.itemID then
          if p.stage == "confirm" then l.buy:SetLabel("Confirm " .. Compact(p.total)); l.buy:Enable()
          else l.buy:SetLabel("…"); l.buy:Disable() end
        else
          l.buy:SetLabel("Buy " .. (unit and Compact(unit) or "")); l.buy:SetEnabled(p == nil)
          search[#search + 1] = n.itemID
        end
      end
      l.make:SetShown(wantBuy and makeSpell ~= nil)
      if l.make:IsShown() then l.make:SetLabel(T.InBatch(makeSpell) and "|cff66d17aIn|r" or "Make") end
      l:Show()
    else
      l:Hide()
    end
  end
  if #search > 0 then ns.AH.Search(search) end
  local shown = math.min(#needs, NEED_MAX)
  local h = 20 + shown * NEED_H + 4
  box:SetHeight(h)
  box:Show()
  return h + 6
end

-- ---------------------------------------------------------------- what fits in your bags (mailbox / merchant)
-- Take from mail and Buy vendor mats only bring what your free bag slots can hold: mats for whole crafts, in
-- crafting order (the whole batch: first in line, then the next…; a recipe you picked: just that one), counting
-- each mat by its stack (40 thread = 2 slots) and a slot for each piece of gear you'll make, craft by craft
-- (mats leave as gear comes in), keeping 3 slots spare.
-- The reagent bag is counted apart: it only takes crafting reagents (leather, cloth, thread…), never the gear you make.
local function ReagentBagID() return Enum and Enum.BagIndex and Enum.BagIndex.ReagentBag or 5 end
function T.FreeSlots()
  local free = 0
  for bag = 0, NUM_BAG_SLOTS or 4 do
    local n, bagType
    if bag == ReagentBagID() then n = nil
    elseif C_Container and C_Container.GetContainerNumFreeSlots then n, bagType = C_Container.GetContainerNumFreeSlots(bag)
    elseif GetContainerNumFreeSlots then n, bagType = GetContainerNumFreeSlots(bag) end
    if n == nil and bag ~= ReagentBagID() and C_Container and C_Container.GetContainerNumSlots then
      -- (no free-slot call: count the empty ones)
      n = 0
      for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
        if not C_Container.GetContainerItemInfo(bag, slot) then n = n + 1 end
      end
    end
    -- profession bags (herbs, leather…) only take their own kind: not counted
    if n and (bagType == nil or bagType == 0) then free = free + n end
  end
  return free
end
-- the reagent bag: its empty slots, and how many of each item are in it now
function T.ReagentBag()
  local free, has = 0, {}
  local CC, bag = C_Container, ReagentBagID()
  if not (CC and CC.GetContainerNumSlots and CC.GetContainerItemInfo) then return 0, has end
  for slot = 1, CC.GetContainerNumSlots(bag) or 0 do
    local i = CC.GetContainerItemInfo(bag, slot)
    if i and i.itemID then has[i.itemID] = (has[i.itemID] or 0) + (i.stackCount or 1) else free = free + 1 end
  end
  return free, has
end
-- may it go in the reagent bag? (the game's own "crafting reagent" flag; not loaded yet = counted as no)
function T.IsReagent(id)
  local ok, r = pcall(function() return (select(17, ns.GetItemInfo(id))) end)
  return ok and r == true
end
local function Stack(id) return (ns.AH and ns.AH.MaxStack and ns.AH.MaxStack(id)) or 1 end
local function SlotsFor(id, have, extra)
  if extra <= 0 then return 0 end
  local st = math.max(1, Stack(id))
  return math.ceil((have + extra) / st) - math.ceil(have / st)
end
-- the entries a trip is for, in crafting order: the picked recipe, or the whole batch (skipping paused / on cooldown)
function T.FitEntries(j, only)
  if only then return { only } end
  local out = {}
  for _, e in ipairs(j and j.list or {}) do if (e.qty or 0) > 0 and not Waiting(e) then out[#out + 1] = e end end
  return out
end
-- one trip: { crafts = { [spellID] = n }, total = n, bring = { [itemID] = n }, slots = peak, free = free, all = everything fits }
-- How much room a trip takes is worked out craft by craft: mats leave your bags as you craft and what you make
-- comes in, so the most room you ever need is the busiest moment (usually the start — all the mats — or the
-- end — all the gear). That peak has to fit in your free slots minus T.KEEP_FREE spare ones.
T.KEEP_FREE = 3
local SEQ_MAX = 600
function T.FitPlan(entries, free)
  free = free or T.FreeSlots()
  local limit = free - T.KEEP_FREE
  local out = { crafts = {}, total = 0, bring = {}, free = free, slots = 0, all = true }
  -- the crafts in order, one by one
  local seq, want = {}, 0
  for _, e in ipairs(entries) do
    local d = ns.RecipeData[e.spellID]
    if d then for _ = 1, e.qty or 0 do if #seq < SEQ_MAX then seq[#seq + 1] = { e.spellID, d } end end end
    want = want + (e.qty or 0)
  end
  local have, st = {}, {}
  local function H(id) if have[id] == nil then have[id] = ns.GetItemCount(id) or 0; st[id] = math.max(1, Stack(id)) end return have[id] end
  local rFree, rHas = T.ReagentBag()
  local reagent = {}
  local function Rea(id) if reagent[id] == nil then reagent[id] = (rHas[id] or 0) > 0 or T.IsReagent(id) end return reagent[id] end
  -- the extra slots in your NORMAL bags the busiest moment of the first n crafts takes, and the mats to bring for them.
  -- Reagents fill the reagent bag first and spill over into the normal bags. A slot that empties in the reagent bag is
  -- never room for gear (it used to be counted as such: bags ran out — Moe, 2026-12-21), and the reagent bag's share is
  -- taken to be used up first, so the normal bags never have less room than this says.
  local function Peak(n)
    local tot, ids = {}, {}
    for i = 1, n do
      for _, r in ipairs(seq[i][2].reagents or {}) do
        if not tot[r.itemID] then ids[#ids + 1] = r.itemID end
        tot[r.itemID] = (tot[r.itemID] or 0) + r.quantity
      end
    end
    local inR, inN, room, used = {}, {}, rFree, 0 -- per item: in the reagent bag / the normal bags; used: normal slots
    local function Track(id)
      if inN[id] then return end
      local h = H(id)
      inR[id] = math.min(h, rHas[id] or 0)
      inN[id] = h - inR[id]
      used = used + math.ceil(inN[id] / st[id])
    end
    local function Put(id, q)
      Track(id)
      if Rea(id) then
        local have = math.ceil(inR[id] / st[id])
        local r = math.min(q, (have + room) * st[id] - inR[id])
        if r > 0 then
          inR[id] = inR[id] + r; q = q - r
          room = room - (math.ceil(inR[id] / st[id]) - have)
        end
      end
      if q > 0 then
        used = used - math.ceil(inN[id] / st[id])
        inN[id] = inN[id] + q
        used = used + math.ceil(inN[id] / st[id])
      end
    end
    local function Use(id, q)
      local r = math.min(q, inR[id])
      if r > 0 then
        local before = math.ceil(inR[id] / st[id])
        inR[id] = inR[id] - r; q = q - r
        room = room + before - math.ceil(inR[id] / st[id])
      end
      if q > 0 then
        used = used - math.ceil(inN[id] / st[id])
        inN[id] = math.max(0, inN[id] - q)
        used = used + math.ceil(inN[id] / st[id])
      end
    end
    for _, id in ipairs(ids) do Track(id) end
    for i = 1, n do local o = seq[i][2].output; if o and o.itemID then Track(o.itemID) end end
    local base = used -- what these items take up already
    for _, id in ipairs(ids) do local b = tot[id] - H(id); if b > 0 then Put(id, b) end end
    local peak = used - base
    for i = 1, n do
      local d = seq[i][2]
      for _, r in ipairs(d.reagents or {}) do Use(r.itemID, r.quantity) end
      local o = d.output
      if o and o.itemID then Put(o.itemID, o.quantity or 1) end
      if used - base > peak then peak = used - base end
    end
    return peak, tot
  end
  -- the most crafts (in order) whose busiest moment fits — more crafts never need less room, so halve the range
  local lo, hi = 0, #seq
  if limit <= 0 then hi = 0 end
  while lo < hi do
    local mid = math.floor((lo + hi + 1) / 2)
    if Peak(mid) <= limit then lo = mid else hi = mid - 1 end
  end
  local peak, tot = Peak(lo)
  for i = 1, lo do local sp = seq[i][1]; out.crafts[sp] = (out.crafts[sp] or 0) + 1 end
  out.total = lo
  out.all = lo >= want
  for id, n in pairs(tot) do local b = n - H(id); if b > 0 then out.bring[id] = b end end
  out.slots = peak
  return out
end
-- what the mailbox should hand over for this trip: { [itemID] = n }
-- a mat you make (Bolt of Linen Cloth) is brought as its own mats (Linen Cloth): { [itemID] = n }
local function ExpandMade(id, n, out, depth)
  -- what's already in the mail comes out as it is (40/50 Bolt of Woolen Cloth, 10 bought and in the mail:
  -- Take 10 did nothing, because bolts you can make were always turned into Wool Cloth — Moe, 2026-12-18)
  local inMail = math.min(n, ns.Inventory.InMail(id) or 0)
  if inMail > 0 then out[id] = (out[id] or 0) + inMail; n = n - inMail end
  if n <= 0 then return end
  local _, src = ns.Engine.MatCost(id, 0)
  local _, _, ms = ns.Engine.MatOptions(id)
  local d = ms and ns.RecipeData[ms]
  if src == "make" and d and depth < 2 then
    local yield = d.output and d.output.quantity or 1
    local crafts = math.ceil(n / math.max(1, yield))
    for _, r in ipairs(d.reagents or {}) do
      local short = r.quantity * crafts - (ns.GetItemCount(r.itemID) or 0)
      if short > 0 then ExpandMade(r.itemID, short, out, depth + 1) end
    end
  else
    out[id] = (out[id] or 0) + n
  end
end
-- how many of an item you can get here: bags + mail, + what its mats (bags + mail) make; a merchant item counts
-- as plenty (you buy it after the mailbox)
local function Reach(id, depth)
  if ns.Vendor.IsVendorItem(id) then return math.huge end
  local n = (ns.GetItemCount(id) or 0) + (ns.Inventory.InMail(id) or 0)
  local _, _, ms = ns.Engine.MatOptions(id)
  local d = ms and ns.RecipeData[ms]
  if d and depth < 2 then
    local crafts = math.huge
    for _, r in ipairs(d.reagents or {}) do crafts = math.min(crafts, math.floor(Reach(r.itemID, depth + 1) / r.quantity)) end
    if crafts < math.huge then n = n + crafts * (d.output and d.output.quantity or 1) end
  end
  return n
end
-- the mailbox trip: only crafts whose mats you can actually get here (a recipe still waiting on the auction house
-- doesn't hold the bag room the next recipe's mail could use — its Take did nothing)
local function MailEntries(j, only)
  local out = {}
  for _, e in ipairs(T.FitEntries(j, only)) do
    local d = ns.RecipeData[e.spellID]
    local c = e.qty or 0
    for _, r in ipairs(d and d.reagents or {}) do c = math.min(c, math.floor(Reach(r.itemID, 0) / r.quantity)) end
    if c > 0 then out[#out + 1] = { spellID = e.spellID, line = e.line, qty = c }
    else
      -- some of its mats are in the mail (the rest still to buy): still worth taking those
      local inMail = false
      for _, r in ipairs(d and d.reagents or {}) do
        local want = {}
        ExpandMade(r.itemID, r.quantity * (e.qty or 0), want, 0)
        for id in pairs(want) do if (ns.Inventory.InMail(id) or 0) > 0 then inMail = true end end
      end
      if inMail then out[#out + 1] = e end
    end
  end
  return out
end
function T.FitMailWant(j, only)
  local plan = T.FitPlan(MailEntries(j, only))
  local bring = {}
  for id, n in pairs(plan.bring) do ExpandMade(id, n, bring, 0) end
  local want, any = {}, false
  for id, n in pairs(bring) do
    local inMail = ns.Inventory.InMail(id) or 0
    if inMail > 0 then want[id] = math.min(n, inMail); any = true end
  end
  return any and want or {}, plan
end
-- what this merchant should sell you for this trip: { [itemID] = n }
function T.FitVendorWant(j, only)
  -- the same crafts the mailbox trip plans for (not ones still waiting on the auction house)
  local entries = MailEntries(j, only)
  if #entries == 0 then entries = T.FitEntries(j, only) end
  local plan = T.FitPlan(entries)
  -- the vendor mats of the crafts that fit — also those of a mat you make on the way (Salt for Cured Heavy Hide)
  local need = {}
  for spellID, n in pairs(plan.crafts) do T.VendorNeeds(spellID, n, need, 0) end
  local want, any = {}, false
  for id, n in pairs(need) do
    local short = n - (ns.GetItemCount(id) or 0)
    if short > 0 and ns.Vendor.MerchantIndex(id) then want[id] = short; any = true end
  end
  return any and want or {}, plan
end
-- at the mailbox or a merchant, when your bags can't hold everything: what to do, said on the box (top line)
function T.BagNote(j)
  if not (j and (ns.Inventory.mailOpen or ns.Vendor.open)) then return nil end
  local only = T.SelEntry(j)
  -- the crafts you can get mats for here (not ones still waiting on the auction house)
  local entries = MailEntries(j, only)
  if #entries == 0 then entries = T.FitEntries(j, only) end
  local left = 0
  for _, e in ipairs(entries) do left = left + (e.qty or 0) end
  if left == 0 then return nil end
  local plan = T.FitPlan(entries)
  if plan.all then return nil end
  local canNow = false
  for _, e in ipairs(entries) do if CanMakeN and CanMakeN(e) > 0 then canNow = true break end end
  if plan.total == 0 then
    if canNow then
      return "|cffeb6161Your bags are full.|r Craft what you can with the mats already in your bags, post it on the auction house, then come back here for the rest."
    end
    return "|cffeb6161Your bags are full — no room for even one craft's mats.|r Post, sell or bank some items to make room, then come back here."
  end
  return "|cfff5cc55Bags only have room for " .. plan.total .. " of " .. left .. " crafts.|r " .. (ns.Inventory.mailOpen and "Take" or "Buy")
    .. " these, craft them and post them on the auction house — then come back here for the rest."
end
-- "fits 18 crafts" / "fits all 24" / "bags full — post first"
function T.FitText(plan)
  if not plan then return "" end
  if plan.total == 0 then return "|cffeb6161bags full — post first|r" end
  return plan.all and ("fits all " .. plan.total) or ("fits " .. plan.total .. (plan.total == 1 and " craft" or " crafts"))
end
function T.BuyVendorFit(j, only)
  local got = {}
  local want, plan = T.FitVendorWant(j, only)
  for id, n in pairs(want) do
    if ns.Vendor.Buy(id, n) then got[#got + 1] = n .. " " .. K.ItemName(id) end
  end
  if #got > 0 then ns.Print("Bought " .. table.concat(got, ", ") .. " — " .. T.FitText(plan):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "") .. ".")
  elseif plan.total == 0 then ns.Print("Bags full — post what you've made first.") end
end

-- ---------------------------------------------------------------- frame
-- where it starts (until you drag it): top right, just left of the minimap, where it's easy to see
function T.DefaultPosition()
  if not frame then return end
  frame:ClearAllPoints()
  -- placed by screen position, not anchored to the minimap: the tracker holds secure buttons, and a frame
  -- they're anchored to becomes protected (the minimap couldn't be moved or hidden in combat)
  local mm = _G.Minimap
  local l, t = mm and mm.IsShown and mm:IsShown() and mm:GetLeft(), mm and mm:GetTop()
  if l and t then
    local ms, fs = mm:GetEffectiveScale() or 1, frame:GetEffectiveScale() or 1
    frame:SetPoint("TOPRIGHT", UIParent, "BOTTOMLEFT", l * ms / fs - 40, t * ms / fs + 10)
  else frame:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -230, -50) end
end

-- The box is held by its TOP-LEFT corner, where you put it. It used to be held by its right edge, so whenever
-- it changed size (one recipe ↔ a batch, the batch window's width) it grew to the left and seemed to jump or snap
-- to the right (Moe, 2026-12-14). save = remember this spot.
function T.PinTopLeft(save)
  if not frame or InCombatLockdown() then return end
  local l, t = frame:GetLeft(), frame:GetTop()
  if not (l and t) then return end
  frame:ClearAllPoints()
  frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", l, t)
  if save or (ns.db.tracker and ns.db.tracker.point ~= "TOPLEFT") then
    ns.db.tracker = { point = "TOPLEFT", relPoint = "BOTTOMLEFT", x = l, y = t }
  end
end

-- the tracker can be dragged from anywhere: buttons that only show info pass the drag to the frame,
-- and a click right after a drag is ignored so letting go doesn't also "click"
local lastDrag = 0
local function DragAnywhere(btn)
  btn:RegisterForDrag("LeftButton")
  btn:SetScript("OnDragStart", function() lastDrag = GetTime(); frame:GetScript("OnDragStart")(frame) end)
  btn:SetScript("OnDragStop", function() lastDrag = GetTime(); frame:GetScript("OnDragStop")(frame) end)
end
local function JustDragged() return GetTime() - lastDrag < 0.25 end

local function Build()
  local C = K.C
  frame = CreateFrame("Frame", "MoeMoneyCraftsTracker", UIParent, "BackdropTemplate")
  frame:HookScript("OnHide", function() if ns.BagGlow then ns.BagGlow.Set(nil) end end) -- box closed: outlines off
  frame:SetSize(WIDTH, 140)
  frame:SetScale(ns.Scale())
  frame:SetFrameStrata("MEDIUM")
  frame:SetClampedToScreen(true)
  frame:SetMovable(true)
  frame:EnableMouse(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", function(self) if not InCombatLockdown() then self:StartMoving() end end)
  frame:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    T.PinTopLeft(true)
  end)
  K.Paint(frame, { 0.07, 0.08, 0.09, 0.94 }, C.border)
  local pos = ns.db.tracker
  if pos and pos.point then frame:SetPoint(pos.point, UIParent, pos.relPoint, pos.x, pos.y)
  else T.DefaultPosition() end -- top right, just left of the minimap; drag to move
  T.PinTopLeft(false) -- (an older saved spot was its right edge: from now on it's the top-left corner)

  -- title: click to bring back the full window
  local title = CreateFrame("Button", nil, frame)
  title:SetPoint("TOPLEFT", 10, -8)
  title:SetPoint("TOPRIGHT", -38, -8)
  title:SetHeight(30)
  title.icon = title:CreateTexture(nil, "ARTWORK")
  title.icon:SetSize(28, 28); title.icon:SetPoint("LEFT")
  title.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  title.text = K.Text(title, 15, C.text)
  title.text:SetPoint("LEFT", title.icon, "RIGHT", 6, 0)
  title.text:SetPoint("RIGHT")
  DragAnywhere(title)
  -- the title only drags now: a click on it used to swap the box for the full window, which looked like the box
  -- closing on you mid-craft (Moe, 2026-12-12). The recipe's name on the right still opens the full window.
  title:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine("Drag anywhere on the box to move it.", 1, 1, 1)
    GameTooltip:Show()
  end)
  title:SetScript("OnLeave", function() GameTooltip:Hide() end)
  frame.title = title
  local close = K.Button(frame, 26, 26, "×", 16)
  close:SetPoint("TOPRIGHT", -8, -10)
  close:SetScript("OnClick", T.Stop)
  close:SetScript("OnEnter", function(self)
    local j = Job()
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine((j and j.list and #j.list > 1) and "Stop — clears the whole batch" or "Stop tracking")
    GameTooltip:Show()
  end)
  close:SetScript("OnLeave", function() GameTooltip:Hide() end)
  -- minimize: a small bar at the top of the screen; click it for the full box again
  local mini = K.Button(frame, 26, 26, "–", 16)
  mini:SetPoint("RIGHT", close, "LEFT", -4, 0)
  mini:SetScript("OnClick", function() T.Minimize() end)
  mini:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine("Minimize")
    GameTooltip:AddLine("Shrinks to a small bar at the top of the screen. Click the bar to open it again.", 1, 1, 1, true)
    GameTooltip:Show()
  end)
  mini:SetScript("OnLeave", function() GameTooltip:Hide() end)
  title:SetPoint("TOPRIGHT", -66, -8)

  -- profit line + quantity
  frame.profit = K.Text(frame, 12, C.dim)
  frame.profit:SetPoint("TOPLEFT", 12, -50)
  frame.profit:SetPoint("RIGHT", frame, "RIGHT", -112, 0)
  local minus = K.Button(frame, 26, 24, "−", 15)
  minus:SetPoint("TOPRIGHT", -84, -44)
  local qty = QtyBox(frame, 15, 34, 24, function() return Cur(Job()) end)
  qty:SetPoint("LEFT", minus, "RIGHT", 2, 0)
  local plus = K.Button(frame, 26, 24, "+", 15)
  plus:SetPoint("LEFT", qty, "RIGHT", 2, 0)
  minus:SetScript("OnClick", function() local e = Cur(Job()); if e and e.qty > 1 then e.qty = e.qty - 1; Sync(Job()); T.Refresh() end end)
  plus:SetScript("OnClick", function() local e = Cur(Job()); if e then e.qty = e.qty + 1; Sync(Job()); T.Refresh() end end)
  frame.qty, frame.minus, frame.plus = qty, minus, plus

  -- batch: one line per recipe — [icon] 3× name · −/+ · × (takes it out, nothing else)
  frame.recs = {}
  for i = 1, MAXREC do
    local rr = CreateFrame("Frame", nil, frame)
    rr:SetSize(WIDTH - 20, 26)
    rr:SetPoint("TOPLEFT", 10, -76 - (i - 1) * 28)
    rr.icon = rr:CreateTexture(nil, "ARTWORK")
    rr.icon:SetSize(20, 20); rr.icon:SetPoint("LEFT")
    rr.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    rr.del = K.Button(rr, 24, 22, "×", 14)
    rr.del:SetPoint("RIGHT")
    rr.plus = K.Button(rr, 22, 22, "+", 13)
    rr.plus:SetPoint("RIGHT", rr.del, "LEFT", -8, 0)
    rr.n = QtyBox(rr, 13, 30, 22, function() return rr.entry end)
    rr.n:SetPoint("RIGHT", rr.plus, "LEFT", -1, 0)
    rr.minus = K.Button(rr, 22, 22, "−", 13)
    rr.minus:SetPoint("RIGHT", rr.n, "LEFT", -1, 0)
    rr.btn = CreateFrame("Button", nil, rr)
    -- profit for one craft of this recipe, at the prices the box is using now (green / red)
    rr.pft = K.Text(rr, 12, C.text, "RIGHT")
    rr.pft:SetPoint("RIGHT", rr.minus, "LEFT", -6, 0); rr.pft:SetWidth(62)
    -- how long what's left of it takes (small, grey)
    rr.tm = K.Text(rr, 11, C.dim, "RIGHT") -- how long what's left of it takes: a plain estimate
    rr.tm:SetPoint("RIGHT", rr.pft, "LEFT", -2, 0); rr.tm:SetWidth(34)
    rr.selbg = rr:CreateTexture(nil, "BACKGROUND")
    rr.selbg:SetAllPoints(); rr.selbg:SetColorTexture(0.89, 0.71, 0.29, 0.24); rr.selbg:Hide()
    rr.needHl = rr:CreateTexture(nil, "BACKGROUND")
    rr.needHl:SetAllPoints(); rr.needHl:SetColorTexture(0.96, 0.8, 0.33, 0.30); rr.needHl:Hide()
    rr.bar = rr:CreateTexture(nil, "OVERLAY"); rr.bar:SetColorTexture(0.89, 0.71, 0.29, 1)
    rr.bar:SetPoint("TOPLEFT"); rr.bar:SetPoint("BOTTOMLEFT"); rr.bar:SetWidth(3); rr.bar:Hide()
    rr.btn:SetPoint("LEFT"); rr.btn:SetPoint("RIGHT", rr.tm, "LEFT", -2, 0); rr.btn:SetHeight(26)
    -- at the mailbox: take just THIS recipe's mats out of the mail
    rr.take = K.Button(rr, 66, 22, "|cfff5cc55Take|r", 12)
    rr.take:SetPoint("RIGHT", rr.minus, "LEFT", -30, 0)
    rr.take:SetScript("OnClick", function() if rr.entry then T.TakeForRecipe(rr.entry) end end)
    rr.take:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_LEFT")
      GameTooltip:AddLine("Take this recipe's mats")
      GameTooltip:AddLine("Takes only what " .. (rr.entry and rr.entry.qty or 0) .. "× this recipe still needs out of the mail — the other recipes' mats stay there.", 1, 1, 1, true)
      GameTooltip:Show()
    end)
    rr.take:SetScript("OnLeave", function() GameTooltip:Hide() end)
    rr.take:Hide()
    -- at a merchant: buy just THIS recipe's vendor mats (thread, salt, dye…), including what its made mats need
    rr.vbuy = K.Button(rr, 66, 22, "|cff8cbfffBuy|r", 12)
    rr.vbuy:SetPoint("RIGHT", rr.minus, "LEFT", -30, 0)
    rr.vbuy:SetScript("OnClick", function() if rr.entry then T.BuyVendorForRecipe(rr.entry) end end)
    rr.vbuy:SetScript("OnEnter", function(self) if rr.entry then T.RecipeVendorTip(self, rr.entry) end end)
    rr.vbuy:SetScript("OnLeave", function() GameTooltip:Hide() end)
    rr.vbuy:Hide()
    -- pause: leave this recipe for later (keeps its count; out of the order, the mats and Buy all until resumed)
    rr.pause = K.Button(rr, 22, 22, "II", 11)
    rr.pause:SetPoint("RIGHT", rr.minus, "LEFT", -4, 0)
    rr.pause:SetScript("OnClick", function()
      local e = rr.entry
      if not e then return end
      e.paused = not e.paused or nil
      local j = Job(); if j then j.cur = nil; Sync(j) end
      T.Refresh()
    end)
    rr.pause:SetScript("OnEnter", function(self)
      local e = rr.entry
      GameTooltip:SetOwner(self, "ANCHOR_TOP")
      if e and e.paused then
        GameTooltip:AddLine("Resume")
        GameTooltip:AddLine("Puts it back in the order — its mats count again.", 1, 1, 1, true)
      else
        GameTooltip:AddLine("Pause")
        GameTooltip:AddLine("Leave this one for later: it keeps its count, but it's out of the order, its mats stop counting and Buy next skips them. Click again to resume.", 1, 1, 1, true)
      end
      GameTooltip:Show()
    end)
    rr.pause:SetScript("OnLeave", function() GameTooltip:Hide() end)
    DragAnywhere(rr.btn)
    rr.name = K.Text(rr.btn, 13, C.text)
    rr.name:SetPoint("LEFT", 26, 0); rr.name:SetPoint("RIGHT")
    rr.del:SetScript("OnClick", function() if rr.entry then T.Remove(rr.entry.spellID) end end)
    rr.minus:SetScript("OnClick", function() local e = rr.entry; if e and e.qty > 1 then e.qty = e.qty - 1; Sync(Job()); T.Refresh() end end)
    rr.plus:SetScript("OnClick", function() local e = rr.entry; if e then e.qty = e.qty + 1; Sync(Job()); T.Refresh() end end)
    rr.btn:SetScript("OnClick", function()
      local e = rr.entry
      if not e or JustDragged() then return end
      local j = Job()
      if IsShiftKeyDown() and j and e.qty > 0 then
        j.first = (j.first ~= e.spellID) and e.spellID or nil
        j.cur = nil; Sync(j); T.Refresh()
        return
      end
      -- a click picks it: its mats show on the right, and Craft at the top makes it (a finished one: nothing to pick)
      if e.qty > 0 then T.Select(e.spellID) end
    end)
    rr.btn:SetScript("OnEnter", function(self)
      local e = rr.entry
      if not e then return end
      T.HighlightMats(e.spellID)
      local row = ns.Engine.Row(e.line, e.spellID, ns.Professions.Skill(e.line) or 0)
      GameTooltip:SetOwner(self, "ANCHOR_LEFT")
      GameTooltip:AddLine(ns.Engine.RecipeName(row) or "?")
      if e.qty > 0 then
        GameTooltip:AddLine(e.qty .. " to make" .. ((e.made or 0) > 0 and (" · " .. e.made .. " made") or ""), 1, 1, 1)
        local sec, learned = T.CraftSecs(e.spellID)
        if sec then
          GameTooltip:AddLine(string.format("%.1f sec each · %d left %s", sec, e.qty, T.TimeText(sec * e.qty))
            .. (learned and "  |cff9a9da4(from your crafts)|r" or "  |cff9a9da4(cast time)|r"), 0.8, 0.8, 0.8)
        end
        local can = math.min(CanMakeN(e), e.qty)
        if can > 0 then GameTooltip:AddLine("Mats in your bags for " .. can .. " — you can craft " .. (can == 1 and "it" or "them") .. " now", 0.4, 0.82, 0.48) end
      else GameTooltip:AddLine("Done — made " .. (e.made or 0), 0.4, 0.82, 0.48) end
      if row.profit then
        -- the same numbers as the item tooltip: what one craft brings in, what its mats cost now, the difference
        local live = false
        for _, m in ipairs(row.mats or {}) do if ns.Engine.MatLive(m.itemID) then live = true end end
        GameTooltip:AddDoubleLine("Sells for (after cut)", K.Money(row.value or 0), 1, 1, 1, 1, 1, 1)
        GameTooltip:AddDoubleLine("Mats" .. (live and " (live AH)" or " (last scan)"), "-" .. K.Money(row.cost or 0), 1, 1, 1, 0.92, 0.38, 0.38)
        if (row.stationEach or 0) > 0 then GameTooltip:AddDoubleLine("Rack share", "-" .. K.Money(row.stationEach), 1, 1, 1, 0.92, 0.38, 0.38) end
        local good = row.profit >= 0
        GameTooltip:AddDoubleLine("Profit each craft", K.SignedMoney(row.profit), 1, 1, 1, good and 0.4 or 0.92, good and 0.82 or 0.38, good and 0.48 or 0.38)
        if e.qty > 1 then GameTooltip:AddDoubleLine("× " .. e.qty, K.SignedMoney(row.profit * e.qty), 0.8, 0.8, 0.8, 0.8, 0.8, 0.8) end
        if not good then GameTooltip:AddLine("Loses money at these prices — × takes it out of the batch.", 0.92, 0.38, 0.38, true) end
      end
      -- on the AH now (yours + everyone's on the last scan), and how it has sold for you (Journalator)
      if row.itemID and not row.noItem then
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("On the AH / your sales", 0.89, 0.71, 0.29)
        local okS, st = pcall(ns.Sales.Stock, row.itemID)
        local info = ns.Prices.Get(row.itemID)
        GameTooltip:AddDoubleLine("Yours listed", (okS and st and st.listed or 0) .. "", 1, 1, 1, 1, 1, 1)
        GameTooltip:AddDoubleLine("Listed by everyone (last scan)", info and info.listed and (info.listed .. "") or "—", 1, 1, 1, 1, 1, 1)
        local sale = ns.Sales.Get(row.itemID)
        if sale then
          local pct = math.floor((sale.rate or 0) * 100 + 0.5)
          local rc = (sale.rate or 0) >= 0.5 and { 0.4, 0.82, 0.48 } or ((sale.rate or 0) >= 0.25 and { 0.96, 0.8, 0.33 } or { 0.92, 0.38, 0.38 })
          GameTooltip:AddDoubleLine("Sell rate", pct .. "%  (sold " .. ns.ShortNum(sale.sold) .. " of " .. ns.ShortNum(sale.sold + sale.failed) .. " posts)", 1, 1, 1, rc[1], rc[2], rc[3])
          if sale.soldValue then
            GameTooltip:AddDoubleLine("Made so far", K.Money(sale.soldValue) .. "  (" .. sale.soldCount .. " sold)", 1, 1, 1, 0.4, 0.82, 0.48)
          end
          if sale.mean then GameTooltip:AddDoubleLine("Average sale", K.Money(sale.mean), 1, 1, 1, 1, 1, 1) end
        else
          GameTooltip:AddLine("No sales on record yet.", 0.6, 0.6, 0.6)
        end
      end
      local j = Job()
      if j and j.first == e.spellID then GameTooltip:AddLine("Crafting this one first (shift-click again for the usual order).", 0.89, 0.71, 0.29, true)
      elseif e.qty > 0 then GameTooltip:AddLine("Order: the recipe that stops giving skill-ups soonest goes first. Shift-click to craft this one first.", 0.6, 0.6, 0.6, true) end
      GameTooltip:AddLine("Click: its mats on the right, Craft at the top makes it. × takes it out of the batch.", 0.6, 0.6, 0.6, true)
      GameTooltip:Show()
      if row.itemID and not row.noItem then T.ShowItemTip(row.itemID) end
    end)
    rr.btn:SetScript("OnLeave", function() GameTooltip:Hide(); T.HideItemTip(); T.HighlightMats(nil) end)
    rr.del:SetScript("OnEnter", function(self) GameTooltip:SetOwner(self, "ANCHOR_TOP"); GameTooltip:AddLine("Take it out of the batch"); GameTooltip:Show() end)
    rr.del:SetScript("OnLeave", function() GameTooltip:Hide() end)
    rr:Hide()
    frame.recs[i] = rr
  end

  -- left pane, first line: All recipes (every mat of the batch, added up)
  local all = CreateFrame("Button", nil, frame)
  all:SetSize(LEFTW, 24)
  all.selbg = all:CreateTexture(nil, "BACKGROUND")
  all.selbg:SetAllPoints(); all.selbg:SetColorTexture(0.89, 0.71, 0.29, 0.24)
  all.bar = all:CreateTexture(nil, "OVERLAY"); all.bar:SetColorTexture(0.89, 0.71, 0.29, 1)
  all.bar:SetPoint("TOPLEFT"); all.bar:SetPoint("BOTTOMLEFT"); all.bar:SetWidth(3)
  all.text = K.Text(all, 13, C.text)
  all.text:SetPoint("LEFT", 4, 0); all.text:SetPoint("RIGHT", -4, 0)
  all:SetScript("OnClick", function() T.Select(nil) end)
  all:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:AddLine("Whole batch")
    GameTooltip:AddLine("Every mat of the batch, added up — Buy next at the top buys for the whole batch.", 1, 1, 1, true)
    GameTooltip:Show()
  end)
  all:SetScript("OnLeave", function() GameTooltip:Hide() end)
  DragAnywhere(all)
  all:Hide()
  frame.allRow = all
  -- right pane header: the picked recipe — name (click: open its recipe), time · profit, Pause
  local rh = CreateFrame("Frame", nil, frame)
  rh:SetSize(RIGHTW, 40)
  rh.name = CreateFrame("Button", nil, rh)
  rh.name:SetPoint("TOPLEFT"); rh.name:SetSize(RIGHTW - 34, 20)
  rh.name.text = K.Text(rh.name, 14, C.accent)
  rh.name.text:SetPoint("LEFT"); rh.name.text:SetPoint("RIGHT")
  rh.name:SetScript("OnClick", function()
    local e = T.SelEntry(Job())
    if e and not JustDragged() then ns.UI.ShowRecipe(e.line, e.spellID, math.max(1, e.qty)) end
  end)
  rh.name:SetScript("OnEnter", function(self)
    if not T.SelEntry(Job()) then return end
    GameTooltip:SetOwner(self, "ANCHOR_TOP"); GameTooltip:AddLine("Click to open its recipe in the full window"); GameTooltip:Show()
  end)
  rh.name:SetScript("OnLeave", function() GameTooltip:Hide() end)
  rh.pause = K.Button(rh, 26, 22, "II", 11)
  rh.pause:SetPoint("TOPRIGHT")
  rh.pause:SetScript("OnClick", function()
    local e = T.SelEntry(Job())
    if not e then return end
    e.paused = not e.paused or nil
    local j = Job(); if j then j.cur = nil; Sync(j) end
    T.Refresh()
  end)
  rh.pause:SetScript("OnEnter", function(self)
    local e = T.SelEntry(Job())
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    if e and e.paused then
      GameTooltip:AddLine("Resume"); GameTooltip:AddLine("Puts it back in the order — its mats count again.", 1, 1, 1, true)
    else
      GameTooltip:AddLine("Pause"); GameTooltip:AddLine("Leave this one for later: it keeps its count, but it's out of the order, its mats stop counting and Buy next skips them. Click again to resume.", 1, 1, 1, true)
    end
    GameTooltip:Show()
  end)
  rh.pause:SetScript("OnLeave", function() GameTooltip:Hide() end)
  rh.meta = K.Text(rh, 12, C.dim)
  rh.meta:SetPoint("TOPLEFT", rh.name, "BOTTOMLEFT", 0, -1); rh.meta:SetWidth(RIGHTW - 34)
  rh.line = rh:CreateTexture(nil, "ARTWORK")
  rh.line:SetColorTexture(unpack(C.border)); rh.line:SetHeight(1)
  rh.line:SetPoint("BOTTOMLEFT", 0, -3); rh.line:SetPoint("BOTTOMRIGHT", 0, -3)
  rh:Hide()
  frame.rhead = rh
  BuildNeeds()
  -- the main Buy button, beside Craft: the next mat of what's shown (the picked recipe, or the whole batch)
  local rb = K.Button(frame, 380, 32, "Buy next", 13)
  rb.label:ClearAllPoints(); rb.label:SetPoint("LEFT", 8, 0); rb.label:SetPoint("RIGHT", -8, 0); rb.label:SetWordWrap(false)
  rb:SetTint(C.accent)
  rb:SetScript("OnClick", function(_, mouse) T.BuyAllShown(mouse) end)
  rb:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine(T.sel and "Buy next — this recipe's mats" or "Buy next — the whole batch's mats")
    GameTooltip:AddLine("At the AH: buys the lit-up mat (once for the price, once more for OK), then moves on to the next. Click another mat in the list to buy that one instead, or use its own Buy button.", 1, 1, 1, true)
    GameTooltip:AddLine("At a merchant: every vendor mat here. At the mailbox: takes them out.", 1, 1, 1, true)
    GameTooltip:AddLine("Right-click cancels a pending purchase. You can give this a key: Options > Key Bindings > Moe Money Crafts.", 0.6, 0.6, 0.6, true)
    GameTooltip:Show()
  end)
  rb:SetScript("OnLeave", function() GameTooltip:Hide() end)
  rb:Hide()
  frame.rbuy = rb
  frame.split = frame:CreateTexture(nil, "ARTWORK")
  frame.split:SetColorTexture(unpack(C.border)); frame.split:SetWidth(1); frame.split:Hide()

  -- mat rows
  for i = 1, MAXROWS do
    local r = CreateFrame("Frame", nil, frame)
    r:SetSize(WIDTH - 20, 30)
    r:SetPoint("TOPLEFT", 10, -78 - (i - 1) * 32)
    r.icon = r:CreateTexture(nil, "ARTWORK")
    r.icon:SetSize(24, 24); r.icon:SetPoint("LEFT")
    r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    r.name = K.Text(r, 13, C.text)
    r.name:SetPoint("LEFT", r.icon, "RIGHT", 7, 0)
    r.noteText = K.Text(r, 12, C.dim) -- buy-or-make verdict rows
    r.noteText:SetPoint("LEFT", 31, 0); r.noteText:SetPoint("RIGHT", -4, 0)
    r.noteText:Hide()
    r.count = K.Text(r, 13, C.text, "RIGHT")
    r.count:SetPoint("RIGHT", r, "RIGHT", -96, 0); r.count:SetWidth(70)
    r.name:SetPoint("RIGHT", r.count, "LEFT", -4, 0) -- the name gets whatever room is left
    r.buy = K.Button(r, 90, 28, "", 12)
    r.buy:SetPoint("RIGHT")
    -- Make: craft this part right here (secure, so it can open the profession / drop druid form)
    local mk = CreateFrame("Button", nil, r, "SecureActionButtonTemplate, BackdropTemplate")
    mk:SetSize(90, 28); mk:SetPoint("RIGHT")
    K.Paint(mk, C.row, C.border)
    mk.label = K.Text(mk, 12, C.text, "CENTER"); mk.label:SetPoint("CENTER")
    mk:RegisterForClicks("LeftButtonUp", "LeftButtonDown")
    mk:SetAttribute("useOnKeyDown", false)
    mk:SetScript("PostClick", function(self, _, down)
      if down then return end
      local m = r.mat
      if not (m and m.makeSpell) then return end
      if not m.make then
        -- first click on Make picks making it: its own mats show up under it
        ns.Engine.SetMatChoice(m.itemID, "make")
      elseif self.mode == "craft" and self.count and self.count > 0 and ns.Professions.CanCraft(ns.RecipeData[m.makeSpell].skillLine) then
        pcall(C_TradeSkillUI.CraftRecipe, m.makeSpell, self.count)
      elseif self.mode == "wait" then
        ns.Print("Get the mats for " .. K.ItemName(m.itemID) .. " first — they're listed under it.")
      end
      T.Refresh()
    end)
    mk:SetScript("OnEnter", function(self)
      local m = r.mat
      if not m then return end
      GameTooltip:SetOwner(self, "ANCHOR_LEFT")
      GameTooltip:AddLine("Make " .. (self.count or 1) .. "× " .. (ns.Engine.RecipeName({ spellID = m.makeSpell }) or K.ItemName(m.itemID)))
      if not m.make then GameTooltip:AddLine("Click to make it instead of buying — its mats will show under it.", 1, 1, 1, true)
      elseif self.mode == "cd" then GameTooltip:AddLine("On cooldown for " .. T.CDText(m.cd) .. " — the box goes on with the rest and tells you when it's ready. Buying it is the way around the wait.", 1, 0.8, 0.33, true)
      elseif self.mode == "wait" then GameTooltip:AddLine("Get its mats first — they're listed under it in this box.", 1, 0.8, 0.33, true)
      elseif self.mode == "craft" then GameTooltip:AddLine("Crafts it right here — it counts toward this recipe.", 1, 1, 1, true)
      else GameTooltip:AddLine("Click to open " .. (self.profName or "the profession") .. ", then click again to craft.", 1, 1, 1, true) end
      if m.dual then TipBuyVsMake(m) end
      GameTooltip:Show()
    end)
    mk:SetScript("OnLeave", function() GameTooltip:Hide() end)
    mk:Hide()
    r.make = mk
    if r.buy.SetMotionScriptsWhileDisabled then r.buy:SetMotionScriptsWhileDisabled(true) end
    r.buy:SetScript("OnClick", function(_, mouse)
      local g = rawget(r, "group")
      if g then T.BuyVendorGroup(g) else T.BuyClicked(r.mat, mouse) end
    end)
    r.buy:HookScript("OnEnter", function(self)
      local g = rawget(r, "group")
      if g then return T.VendorGroupTip(self, g) end
      local m = r.mat
      if not m then return end
      GameTooltip:SetOwner(self, "ANCHOR_LEFT")
      GameTooltip:AddLine(K.ItemName(m.itemID))
      if m.usedElsewhere then
        GameTooltip:AddLine("You have " .. m.usedElsewhere .. " more, but another line of this box already uses them — these " .. m.need .. " are on top of that.", 0.96, 0.8, 0.33, true)
      end
      if m.vendor then
        GameTooltip:AddLine("From a vendor: " .. table.concat(m.types or {}, ", "), 0.55, 0.75, 1, true)
      elseif m.avg then
        GameTooltip:AddLine(K.Money(m.avg) .. " each" .. (m.live and "" or " (estimate from your last scan — open the AH)"), 1, 1, 1)
        if m.short > 0 and m.buyCost then
          GameTooltip:AddLine((m.live and "Now " or "About ") .. K.Money(m.buyCost) .. " for the " .. m.short .. " you still need", 1, 1, 1)
        end
        local j = Job()
        local est = j and j.est and j.est[m.itemID]
        if m.live and est then
          local d, r = Drift(est, m.avg)
          local pct = r and math.floor(math.abs(r - 1) * 100 + 0.5) or 0
          GameTooltip:AddLine("Last scan: " .. K.Money(est) .. " each" .. (d == "down" and ("  ·  now " .. pct .. "% cheaper")
            or d and ("  ·  now " .. pct .. "% more") or "  ·  about the same now"),
            d == "way" and 0.92 or d == "up" and 0.96 or 0.6, d == "way" and 0.38 or d == "up" and 0.8 or 0.6, d and d ~= "down" and 0.38 or 0.6, true)
        end
      end
      if m.dual then TipBuyVsMake(m) end
      GameTooltip:AddLine("Right-click cancels a pending purchase.", 0.6, 0.6, 0.6)
      GameTooltip:Show()
    end)
    r.buy:HookScript("OnLeave", function() GameTooltip:Hide() end)
    -- shift-click the icon/name to paste it (AH search, chat)
    r.link = CreateFrame("Button", nil, r)
    r.link:SetPoint("LEFT"); r.link:SetSize(WIDTH - 20 - 96, 30)
    DragAnywhere(r.link)
    r.link:SetScript("OnClick", function()
      local m = rawget(r, "mat")
      if not m or JustDragged() then return end
      if IsShiftKeyDown() then ns.UI.ShiftLink(m.itemID) else T.PickMat(m.itemID) end
    end)
    r.link:SetScript("OnEnter", function(self)
      local rg = rawget(r, "readyg")
      if rg then
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:AddLine("Mats you have")
        for _, x in ipairs(rg) do GameTooltip:AddDoubleLine(K.ItemName(x.itemID), x.bags .. " / " .. x.need, 1, 1, 1, 0.4, 0.82, 0.48) end
        GameTooltip:Show()
        return
      end
      local m = rawget(r, "mat")
      local uses = m and T.MatUses(m.itemID)
      if not (uses and #uses > 0) then return end
      GameTooltip:SetOwner(self, "ANCHOR_LEFT")
      GameTooltip:AddLine(K.ItemName(m.itemID))
      GameTooltip:AddLine("For:", 0.89, 0.71, 0.29)
      for _, u in ipairs(uses) do GameTooltip:AddDoubleLine("  " .. u.name, u.n, 1, 1, 1, 1, 1, 1) end
      GameTooltip:Show()
    end)
    r.link:SetScript("OnLeave", function() GameTooltip:Hide() end)
    r.hl = r:CreateTexture(nil, "BACKGROUND")
    r.hl:SetAllPoints(); r.hl:SetColorTexture(0.89, 0.71, 0.29, 0.16); r.hl:Hide()
    -- the mat the main Buy button gets next: a stronger tint and a gold bar
    r.nextbg = r:CreateTexture(nil, "BACKGROUND")
    r.nextbg:SetAllPoints(); r.nextbg:SetColorTexture(0.89, 0.71, 0.29, 0.24); r.nextbg:Hide()
    r.nextbar = r:CreateTexture(nil, "OVERLAY"); r.nextbar:SetColorTexture(0.89, 0.71, 0.29, 1)
    r.nextbar:SetPoint("TOPLEFT", -4, 0); r.nextbar:SetPoint("BOTTOMLEFT", -4, 0); r.nextbar:SetWidth(3); r.nextbar:Hide()
    r:Hide()
    rows[i] = r
  end

  -- what the mats you still need will cost: estimate from the last scan, live at the AH
  frame.cost = K.Text(frame, 13, C.text)
  frame.cost:SetWordWrap(true)
  frame.status = K.Text(frame, 12, C.dim)
  frame.status:SetWordWrap(true)
  -- the batch window's step line: the order of things, and what to do now
  local sb = CreateFrame("Frame", nil, frame, "BackdropTemplate")
  sb:SetPoint("TOPLEFT", 10, -64); sb:SetPoint("TOPRIGHT", -10, -64); sb:SetHeight(52)
  K.Paint(sb, { 0.17, 0.15, 0.08, 1 }, { 0.42, 0.35, 0.14, 1 })
  sb.strip = K.Text(sb, 12, C.dim)
  sb.strip:SetPoint("TOPLEFT", 10, -8); sb.strip:SetPoint("TOPRIGHT", -10, -8)
  sb.text = K.Text(sb, 15, C.text)
  sb.text:SetWordWrap(true)
  sb.text:SetPoint("TOPLEFT", 10, -27); sb.text:SetPoint("TOPRIGHT", -10, -27)
  sb:Hide()
  frame.stepBox = sb

  -- craft / open-profession button (secure: opens the window, drops druid form)
  local b = CreateFrame("Button", nil, frame, "SecureActionButtonTemplate, BackdropTemplate")
  b:SetSize(WIDTH - 20, 32)
  K.Paint(b, C.row, C.accent)
  b.label = K.Text(b, 14, C.text, "CENTER")
  -- kept inside the button: a long recipe name is cut with "…" instead of running over the edges
  b.label:SetPoint("LEFT", 8, 0); b.label:SetPoint("RIGHT", -8, 0); b.label:SetWordWrap(false)
  b:RegisterForClicks("LeftButtonUp", "LeftButtonDown")
  b:SetAttribute("useOnKeyDown", false)
  b:SetScript("PostClick", function(self, _, down)
    if down then return end
    if ns.Enchant and ns.Enchant.WasYesPress(self) then return end -- that press said Yes to "replace?"
    if self.mode == "enchant" then -- one enchant onto your chosen item (or pick the item first)
      local j = Job()
      if j then ns.Enchant.CastOn(j.spellID) end
      C_Timer.After(0.1, T.Refresh)
      return
    end
    if self.mode == "part" then -- a part you're making for this batch (cheaper than buying): first step
      local sp, line = rawget(self, "partSpell"), rawget(self, "partLine")
      if not (sp and line and ns.Professions.CanCraft(line)) then
        ns.Print("Open " .. ((ns.Professions.Get(line) or {}).name or "the profession") .. " first, then click Make.")
      elseif self.count and self.count > 0 then
        pcall(C_TradeSkillUI.CraftRecipe, sp, self.count)
      end
      C_Timer.After(0.1, T.Refresh)
      return
    end
    if self.mode ~= "craft" then return end
    local j = Job()
    if j and ns.RecipeData[j.spellID] and ns.RecipeData[j.spellID].useItem then return end -- (the click used the item itself)
    if not (j and ns.Professions.CanCraft(j.line)) then
      -- the window closed since the button was drawn: don't start a craft that can't happen
      ns.Print("Open " .. ((ns.Professions.Get(j and j.line) or {}).name or "the profession") .. " first, then click Craft.")
      T.Refresh()
      return
    end
    if self.count and self.count > 0 then pcall(C_TradeSkillUI.CraftRecipe, j.spellID, self.count) end
  end)
  frame.craft = b
  if ns.Enchant then ns.Enchant.RegisterSecure(b) end
  -- the batch window's two scrolling sides: mouse wheel, with a thin bar that shows where you are
  local function Scroller()
    local sf = CreateFrame("ScrollFrame", nil, frame)
    local child = CreateFrame("Frame", nil, sf)
    child:SetSize(10, 10)
    sf:SetScrollChild(child)
    sf:EnableMouseWheel(true)
    sf.track = frame:CreateTexture(nil, "ARTWORK"); sf.track:SetColorTexture(unpack(C.border)); sf.track:SetWidth(4)
    sf.track:SetPoint("TOPLEFT", sf, "TOPRIGHT", 4, 0); sf.track:SetPoint("BOTTOMLEFT", sf, "BOTTOMRIGHT", 4, 0)
    sf.thumb = frame:CreateTexture(nil, "OVERLAY"); sf.thumb:SetColorTexture(unpack(C.accent)); sf.thumb:SetWidth(4)
    function sf.Update()
      local h, ch = sf:GetHeight() or 0, child:GetHeight() or 0
      local max = math.max(0, ch - h)
      local cur = math.min(sf:GetVerticalScroll() or 0, max)
      if not InCombatLockdown() then sf:SetVerticalScroll(cur) end
      if max <= 0 or h <= 0 then sf.track:Hide(); sf.thumb:Hide(); return end
      local th = math.max(20, h * h / ch)
      sf.thumb:SetHeight(th)
      sf.thumb:ClearAllPoints(); sf.thumb:SetPoint("TOPLEFT", sf, "TOPRIGHT", 4, -(h - th) * cur / max)
      sf.track:Show(); sf.thumb:Show()
    end
    sf:SetScript("OnMouseWheel", function(self, delta)
      if InCombatLockdown() then return end -- the Make buttons inside can't move in combat
      local max = math.max(0, (child:GetHeight() or 0) - (self:GetHeight() or 0))
      self:SetVerticalScroll(math.max(0, math.min(max, (self:GetVerticalScroll() or 0) - delta * 64)))
      sf.Update()
    end)
    sf:Hide(); sf.track:Hide(); sf.thumb:Hide()
    return sf, child
  end
  frame.lscroll, frame.lchild = Scroller()
  frame.rscroll, frame.rchild = Scroller()
  for _, rr in ipairs(frame.recs) do rr:SetParent(frame.lchild) end
  -- "Done (N)": every finished recipe in one line; click it and the right side lists them
  local dn = CreateFrame("Button", nil, frame.lchild)
  dn:SetSize(LEFTW, 26)
  dn.selbg = dn:CreateTexture(nil, "BACKGROUND"); dn.selbg:SetAllPoints(); dn.selbg:SetColorTexture(0.89, 0.71, 0.29, 0.24)
  dn.bar = dn:CreateTexture(nil, "OVERLAY"); dn.bar:SetColorTexture(0.89, 0.71, 0.29, 1)
  dn.bar:SetPoint("TOPLEFT"); dn.bar:SetPoint("BOTTOMLEFT"); dn.bar:SetWidth(3)
  dn.icon = dn:CreateTexture(nil, "ARTWORK"); dn.icon:SetSize(18, 18); dn.icon:SetPoint("LEFT", 2, 0)
  dn.icon:SetTexture("Interface\\RaidFrame\\ReadyCheck-Ready")
  dn.text = K.Text(dn, 13, C.text); dn.text:SetPoint("LEFT", dn.icon, "RIGHT", 6, 0); dn.text:SetPoint("RIGHT", -4, 0)
  dn:SetScript("OnClick", function() if not JustDragged() then T.Select("done") end end)
  DragAnywhere(dn)
  dn:Hide()
  frame.doneRow = dn
  frame:Hide()
end

-- ---------------------------------------------------------------- refresh
local function SetCraftButton(mode, label, count, line)
  local b = frame.craft
  if InCombatLockdown() then return end
  b.mode, b.count = mode, count
  b.label:SetText(label)
  b.mmcType = nil
  if mode == "open" then
    b:SetAttribute("type", "spell"); b:SetAttribute("spell", ns.Professions.SpellName(line))
  elseif mode == "craft" and Job() and ns.RecipeData[Job().spellID] and ns.RecipeData[Job().spellID].useItem then
    -- the Salt Shaker: the button uses the item (one use per click; it has its own cooldown)
    b:SetAttribute("type", "item"); b:SetAttribute("item", "item:" .. ns.RecipeData[Job().spellID].useItem)
  elseif mode == "craft" or mode == "enchant" or mode == "part" then
    ns.CraftSecure(b) -- leaves cat / bear / travel form (Ghost Wolf) first: Forever doesn't (Moe, 2026-11-27)
  else
    b:SetAttribute("type", nil)
  end
  b.mmcType = b:GetAttribute("type")
  if mode == "enchant" and ns.Enchant then ns.Enchant.SecureSync() end
  b:Show()
end

function T.Rows() return rows end

-- a batch as one recipe: every recipe's mats added up (so shared mats show once with the total),
-- value and deposit losses added up. Engine.Plan works on it like on any recipe (qty 1).
local function BatchRow(j)
  local byID = {}
  local row = { mats = {}, value = 0, depositLoss = 0, yield = 1 }
  for _, e in ipairs(j.list) do
    if e.qty > 0 and not Waiting(e) then
      local r = ns.Engine.Row(e.line, e.spellID, ns.Professions.Skill(e.line) or 0)
      row.value = row.value + (r.value or 0) * e.qty
      row.depositLoss = row.depositLoss + (r.depositLoss or 0) * (r.yield or 1) * e.qty
      -- station recipes in the batch share racks: their rack time adds up (Plan works out how many racks)
      if r.station and r.station.window and r.stationSecs then
        -- "good for up to N" only means something for one kind of craft; a mixed batch just counts racks
        row.perStation = (row.station == nil) and r.perStation or (row.perStation == r.perStation and r.perStation or nil)
        row.station, row.stationCost = r.station, r.stationCost
        row.stationSecs = (row.stationSecs or 0) + r.stationSecs * e.qty
      end
      for _, m in ipairs(r.mats) do
        local t = byID[m.itemID]
        if not t then
          t = { itemID = m.itemID, qty = 0, unit = m.unit, src = m.src, buyUnit = m.buyUnit, makeUnit = m.makeUnit, makeSpell = m.makeSpell }
          byID[m.itemID] = t
          row.mats[#row.mats + 1] = t
        end
        t.qty = t.qty + m.qty * e.qty
      end
    end
  end
  -- a recipe in the batch that MAKES a mat another one needs (Heavy Blasting Powder for Solid Shot): what the
  -- batch makes of it covers that much of the need — it isn't bought or made a second time
  local made = {}
  for _, e in ipairs(j.list) do
    local d = e.qty > 0 and not Waiting(e) and ns.RecipeData[e.spellID]
    if d and d.output and d.output.itemID then made[d.output.itemID] = (made[d.output.itemID] or 0) + e.qty * (d.output.quantity or 1) end
  end
  local kept = {}
  for _, t in ipairs(row.mats) do
    local m = made[t.itemID]
    if m then t.fromBatch = math.min(m, t.qty); t.qty = t.qty - t.fromBatch end
    if t.qty > 0 then kept[#kept + 1] = t end
  end
  row.mats = kept
  return row
end
T.BatchRow = BatchRow
-- how many of a recipe your bags can make right now
function CanMakeN(e)
  local r = ns.RecipeData[e.spellID]
  local n
  for _, m in ipairs(r and r.reagents or {}) do
    local k = math.floor((ns.GetItemCount(m.itemID) or 0) / m.quantity)
    n = n and math.min(n, k) or k
  end
  return n or 0
end

-- a batch recipe that needs a mat you make whose craft is on cooldown (and your bags are short): "Gold Bar (cooldown 47m)"
function T.BlockedBy(e)
  for _, r in ipairs(ns.RecipeData[e.spellID] and ns.RecipeData[e.spellID].reagents or {}) do
    if (ns.GetItemCount(r.itemID) or 0) < r.quantity * math.max(1, e.qty) then
      local _, _, makeSpell = ns.Engine.MatOptions(r.itemID)
      local _, src = ns.Engine.MatCost(r.itemID, 0)
      local cd = makeSpell and src == "make" and T.CooldownLeft(makeSpell)
      if cd then return K.ItemName(r.itemID) .. " (cooldown " .. T.CDText(cd) .. ")" end
    end
  end
end

-- what a plan's mats cost: all of them at today's prices (what you own counted at its worth), and what's still
-- to buy (or make) — "mats 32g 10c · 8g 20s to buy"
function T.MatsText(plan)
  if not (plan and plan.cost) then return "" end
  local toBuy = 0
  for _, m in ipairs(plan.mats or {}) do if (m.short or 0) > 0 then toBuy = toBuy + (m.buyCost or 0) end end
  return "mats " .. ns.FormatMoney(plan.cost, true) .. (plan.unpriced and "+" or "")
    .. (toBuy > 0 and (" · |cffffffff" .. ns.FormatMoney(toBuy, true) .. " to buy|r") or " · |cff66d17aall in hand|r")
end

-- the recipe picked on the left (and where it is in the list), or nil for All recipes
function T.SelEntry(j)
  if not (j and T.sel and j.list) then return nil end
  for i, e in ipairs(j.list) do if e.spellID == T.sel then return e, i end end
  return nil
end
function T.Select(spellID)
  T.sel = spellID
  local j = Job()
  if j then
    j.cur = nil
    local e, i = T.SelEntry(j)
    if e and e.qty > 0 and not Waiting(e) then j.cur = i end
    Sync(j)
  end
  T.Refresh()
end
-- the main Buy button beside Craft: what it does right now (AH / merchant / mailbox) for the mats shown
local function ShownMats()
  local out = {}
  for _, it in ipairs(T.shownItems or {}) do
    if it.m then out[#out + 1] = it.m end
    for _, vm in ipairs(it.vendorGroup or {}) do out[#out + 1] = vm end
  end
  return out
end
-- the mat it buys next at the AH: the one you clicked in the list, else the first one still to buy
-- (one with nothing listed is passed over)
local function NextAHMat()
  local first
  for _, m in ipairs(ShownMats()) do
    if m.short > 0 and not m.make and not m.vendor and not ((m.fromBank or 0) > 0) and not (m.live and (m.available or 0) <= 0) then
      if m.itemID == T.pick then return m end
      first = first or m
    end
  end
  return first
end
T.NextAHMat = NextAHMat
-- click a mat in the list: the main Buy button gets that one next
function T.PickMat(itemID)
  if not (ns.AH.IsOpen() and frame and frame.rbuy:IsShown()) or ns.AH.purchase then return end
  T.pick = itemID
  local m = NextAHMat()
  if not (m and m.itemID == itemID) then T.pick = nil return end
  T.BuyAllLabel()
end
-- light up what the main button is about to get; the list scrolls to it when it moves on to another mat
local function ShowNext(set, itemID)
  local at
  for i, r in ipairs(rows) do
    local m, g = rawget(r, "mat"), rawget(r, "group")
    local on = false
    if set and r:IsShown() then
      if m and set[m.itemID] and (m.short > 0 or (m.fromMail or 0) > 0) then on = true end
      for _, vm in ipairs(g or {}) do if set[vm.itemID] and vm.short > 0 then on = true end end
    end
    r.nextbg:SetShown(on); r.nextbar:SetShown(on)
    if on and not at then at = i end
  end
  T.nextItem, T.nextRow = itemID, at
end
-- (once the list is laid out) only when it moved on to another mat, so it never fights your own scrolling
local lastNext
local function ScrollToNext()
  if T.nextItem == lastNext or InCombatLockdown() then return end
  lastNext = T.nextItem
  if not (T.nextItem and T.nextRow) then return end
  local sf = frame.rscroll
  local top, h, cur = (T.nextRow - 1) * 32, sf:GetHeight() or 0, sf:GetVerticalScroll() or 0
  if h > 0 and (top < cur or top + 32 > cur + h) then sf:SetVerticalScroll(top < cur and top or top + 32 - h); sf.Update() end
end
function T.BuyAllLabel()
  local b = frame.rbuy
  b.action = nil
  if T.sel == "done" then
    ShowNext(nil)
    b.action = "clear"; b:SetLabel("Clear done"); b:Show()
    return
  end
  local mats = ShownMats()
  local vend = false
  for _, m in ipairs(mats) do if m.vendor and m.short > 0 and m.atMerchant then vend = true end end
  if ns.Inventory.mailOpen and next(T.mailWant or {}) then
    local j = Job()
    local want, plan = T.FitMailWant(j, T.SelEntry(j))
    ShowNext(want)
    b:SetLabel("|cfff5cc55Take from mail|r  |cff9a9da4(" .. T.FitText(plan) .. "|cff9a9da4)|r"); b.action = "mail"
  elseif ns.Vendor.open and vend then
    local j = Job()
    local want, plan = T.FitVendorWant(j, T.SelEntry(j))
    ShowNext(want)
    b:SetLabel("|cff8cbfffBuy vendor mats|r  |cff9a9da4(" .. T.FitText(plan) .. "|cff9a9da4)|r"); b.action = "vendor"
  elseif ns.AH.IsOpen() then
    local m, p = NextAHMat(), ns.AH.purchase
    if p then
      -- what's being bought now, wherever you clicked Buy
      ShowNext({ [p.itemID] = true }, p.itemID)
      local what = (p.qty or 1) .. " " .. K.ItemName(p.itemID)
      if p.stage == "confirm" then
        b:SetLabel((p.moved and "|cffeb6161" or "|cff66d17a") .. "OK|r — " .. what .. " for " .. ns.FormatMoney(p.total or 0, true)); b.action = "confirm"
      else b:SetLabel("|cff9a9da4" .. (p.stage == "buying" and "Buying " or "Getting the price: ") .. what .. "…|r") end
    elseif m then
      ShowNext({ [m.itemID] = true }, m.itemID)
      if m.live then
        -- the same colors as the mat's own Buy button: how far the price is from your last scan
        local d, r = Drift(EstUnit(Job(), m), m.avg)
        local pct = r and math.floor(math.abs(r - 1) * 100 + 0.5) or 0
        b:SetLabel("Buy next: " .. m.short .. " " .. K.ItemName(m.itemID) .. "  ·  " .. (DRIFTCOL[d] or "") .. ns.FormatMoney(m.buyCost or 0, true)
          .. (d and ((d == "down" and " (" or " (up ") .. pct .. (d == "down" and "% cheaper)" or "%)") .. "|r") or "")); b.action = "ah"
      else b:SetLabel("|cff9a9da4Checking " .. K.ItemName(m.itemID) .. "…|r"); b.action = "search" end
    else
      ShowNext(nil)
      b:Hide() -- nothing to buy here
      return
    end
  else
    ShowNext(nil)
    b:Hide() -- (away from the AH, a merchant and the mailbox there's nothing it could do)
    return
  end
  b:Show()
end
-- the key (Options > Key Bindings > Moe Money Crafts): the same as a click on the main button
function T.BuyKey()
  if frame and frame:IsShown() and frame.rbuy:IsShown() then T.BuyAllShown("LeftButton") end
end
_G.MoeMoneyCrafts_BuyNext = function() T.BuyKey() end
_G["BINDING_NAME_MOEMONEYCRAFTS_BUYNEXT"] = "Batch box: Buy next / OK"
function T.BuyAllShown(mouse)
  local b = frame and frame.rbuy
  if not b then return end
  if mouse == "RightButton" then if ns.AH.purchase then ns.AH.Cancel() end return end
  local a = b.action
  if a == "clear" then
    -- take the finished recipes off the list (what they made stays made)
    local j = Job()
    if j then
      for k = #j.list, 1, -1 do if j.list[k].qty <= 0 then table.remove(j.list, k) end end
      T.sel = nil; j.cur = nil; Sync(j)
    end
    T.Refresh()
  elseif a == "mail" then T.TakeFromMail()
  elseif a == "vendor" then
    local j = Job()
    T.BuyVendorFit(j, T.SelEntry(j))
  elseif a == "confirm" then ns.AH.Confirm()
  elseif a == "ah" then
    -- (a purchase that started since the button was drawn: wait until it shows the price)
    local m = not ns.AH.purchase and NextAHMat()
    if m then T.BuyClicked(m, "LeftButton") end
  elseif a == "search" then local m = NextAHMat(); if m then ns.AH.Search({ m.itemID }, true) end end
end

-- ---------------------------------------------------------------- the step line (batch window, top)
-- one line that says what to do now, and where you are in the order: Auction house > Vendor > Mail > Craft > Post.
-- A step with nothing left to do is green; the one to do now is gold.
local function StepNames(t, max)
  local out = {}
  for i = 1, math.min(#t, max) do out[i] = t[i] end
  return table.concat(out, ", ") .. (#t > max and (" and " .. (#t - max) .. " more") or "")
end
-- what to do with what you made (only worth a merchant's price: sell it there)
function T.DoneText(j)
  for _, e in ipairs(j.list) do
    local r = ns.Engine.Row(e.line, e.spellID, ns.Professions.Skill(e.line) or 0)
    if not (r and r.valueSrc == "vendor") then return "Now post them on the auction house." end
  end
  return "Now sell them to a merchant."
end
-- s: done, items (the rows shown), readyIdx, part. Returns the step number (nil = nothing to do), the text, and
-- which steps still have something to do
function T.StepFor(j, s)
  local todo = { false, false, false, true, true }
  if s.done then
    todo[4] = false
    return 5, "All made! " .. T.DoneText(j), todo
  end
  local ahListed, vendHere, bank, mail, cd = false, false, false, false, false
  local vendNames = {}
  local function Look(m)
    if (m.fromMail or 0) > 0 then mail = true end
    if (m.fromBank or 0) > 0 then bank = true end
    if m.short > 0 then
      if m.make then cd = cd or m.cd ~= nil
      elseif m.vendor then
        todo[2] = true
        if m.atMerchant then vendHere = true end
        vendNames[#vendNames + 1] = K.ItemName(m.itemID)
      else
        todo[1] = true
        if not (m.live and (m.available or 0) <= 0) then ahListed = true end
      end
    end
  end
  for _, it in ipairs(s.items) do
    if it.m then Look(it.m) end
    for _, vm in ipairs(it.vendorGroup or {}) do Look(vm) end
  end
  todo[3] = mail or bank
  local p = ns.AH.purchase
  -- where you're standing first: do everything you can there
  local bagNote = T.BagNote(j) -- (only at the mailbox or a merchant) not enough bag room: that comes first
  if bagNote then
    return ns.Inventory.mailOpen and 3 or 2, bagNote, todo
  elseif ns.Inventory.mailOpen and mail then
    return 3, "Click Take from mail. It only takes what this batch needs.", todo
  elseif ns.Inventory.bankOpen and bank then
    return 3, "Click Take on each mat that's in your bank.", todo
  elseif ns.Vendor.open and vendHere then
    return 2, "Click Buy vendor mats. It only buys what this batch needs.", todo
  elseif ns.AH.IsOpen() and p and p.stage == "confirm" then
    return 1, "Click OK to buy it at that price (right-click cancels).", todo
  elseif ns.AH.IsOpen() and todo[1] and ahListed then
    return 1, "Click Buy next, then OK. Repeat until everything is bought.", todo
  elseif s.part then
    local label = frame.craft.label:GetText() or "Make"
    return 4, frame.craft.mode == "open" and ("Click " .. label .. ", then click Make. This batch needs that part first.")
      or ("Click " .. label .. ". This batch needs that part first."), todo
  elseif s.readyIdx and (ns.AH.IsOpen() or not todo[1]) and not todo[2] and not todo[3] then
    return 4, frame.craft.mode == "open" and ("Click " .. (frame.craft.label:GetText() or "Open") .. ", then click Craft.") or "Click Craft.", todo
  end
  -- then where to go next
  local also = s.readyIdx and "  |cff9a9da4(or Craft what's ready now)|r" or ""
  if todo[1] and not ns.AH.IsOpen() then return 1, "Go to the auction house and buy the mats." .. also, todo end
  if todo[2] then return 2, "Go to a merchant that sells " .. StepNames(vendNames, 3) .. "." .. also, todo end
  if mail then return 3, "Open your mailbox to get the mats you bought." .. also, todo end
  if bank then return 3, "Go to your bank and take out the mats you have there." .. also, todo end
  if todo[1] then return 1, "The rest isn't listed on the auction house right now. Check back later." .. also, todo end
  if s.readyIdx then return 4, "Click Craft.", todo end
  if cd then return 4, "A part this batch needs is on cooldown. Craft the rest when it's ready.", todo end
  return 4, "Everything left is paused or on cooldown.", todo
end
local STEPS = { "Auction house", "Vendor", "Mail", "Craft", "Post" }
function T.ShowStep(j, s)
  local at, text, todo = T.StepFor(j, s)
  local strip = {}
  for i, name in ipairs(STEPS) do
    local col = i == at and "|cffe2b54a" or (not todo[i] and "|cff66d17a" or "|cff6a6d74")
    strip[i] = col .. i .. " " .. name .. "|r"
  end
  local box = frame.stepBox
  box.strip:SetText(table.concat(strip, "  |cff6a6d74>|r  "))
  box.text:SetText("|cffe2b54aStep " .. at .. ":|r " .. text)
  local h = 8 + 14 + 5 + math.max(17, box.text:GetStringHeight() or 17) + 8
  box:SetHeight(h)
  box:Show()
  return h
end

function T.Refresh()
  if ns.Inventory.CheckMailOpen then ns.Inventory.CheckMailOpen() end
  local j = Job()
  if not (frame and frame:IsShown() and j) then return end
  -- the box holds secure buttons: it can't resize or move in combat (refreshed when combat ends)
  if InCombatLockdown() then return end
  local C = K.C
  Sync(j)
  -- every job uses the batch window, even one recipe (the Druid's one-recipe job got the old box — Moe, 2026-12-14);
  -- only an enchant (cast onto an item, one at a time) keeps the small box with its Enchant button
  local multi = #j.list > 1 or not (ns.Enchant and ns.Enchant.EnchantSlot and ns.Enchant.EnchantSlot(j.spellID))
  -- batch: craft whichever recipe your bags can already make (first in the list), else the first unfinished
  local readyIdx, readyN
  local sel, showSel
  if multi then
    OrderBatch(j)
    local selIdx
    sel, selIdx = T.SelEntry(j)
    if T.sel ~= "done" and (not sel or sel.qty <= 0) then T.sel, sel = nil, nil end
    showSel = sel ~= nil and sel.qty > 0
    if showSel and not Waiting(sel) then
      -- you picked one: Craft at the top makes that one (when your bags hold its mats)
      j.cur = selIdx
      local n = CanMakeN(sel)
      if n > 0 then readyIdx, readyN = selIdx, math.min(n, sel.qty) end
    else
      for i, e in ipairs(j.list) do
        if e.qty > 0 and not Waiting(e) then
          local n = CanMakeN(e)
          if n > 0 then readyIdx, readyN = i, math.min(n, e.qty) break end
        end
      end
    end
    if readyIdx then j.cur = readyIdx end
    Sync(j)
  else
    T.sel = nil
  end
  local skill = ns.Professions.Skill(j.line) or 0
  local cur = ns.Engine.Row(j.line, j.spellID, skill)
  local row, plan, batchPlan
  if multi and #j.list == 1 then
    -- one recipe in the batch window: planned exactly like the single box (per craft, live, what you paid)
    row = cur
    T.inv = { spend = true }
    plan = ns.Engine.Plan(row, j.qty, ns.AH.ladders, T.inv)
    batchPlan = plan
  elseif multi then
    row = BatchRow(j)
    T.inv = { spend = true }
    plan = ns.Engine.Plan(row, 1, ns.AH.ladders, T.inv)
    batchPlan = plan
    if showSel then
      -- the right side shows just the picked recipe's mats
      row = ns.Engine.Row(sel.line, sel.spellID, ns.Professions.Skill(sel.line) or 0)
      T.inv = { spend = true }
      plan = ns.Engine.Plan(row, sel.qty, ns.AH.ladders, T.inv)
    end
  else
    row = cur
    T.inv = { spend = true }
    plan = ns.Engine.Plan(row, j.qty, ns.AH.ladders, T.inv)
  end
  T.row, T.plan, T.cur = row, plan, cur
  frame.title.icon:SetTexture(ns.Engine.RecipeIcon(cur))
  if multi and #j.list > 1 then
    local np = Paused(j)
    local bs = BatchSecs(j)
    frame.title.text:SetText("Batch  |cffffffff" .. #j.list .. (#j.list == 1 and " recipe · " or " recipes · ") .. Left(j) .. " to make|r"
      .. (bs and bs > 0 and ("  |cff9a9da4· " .. T.TimeText(bs) .. "|r") or "") .. (np > 0 and ("  |cff9a9da4(" .. np .. " paused)|r") or ""))
    frame.title.text:SetTextColor(unpack(C.accent))
    frame.profit:SetText((batchPlan.profit and K.SignedMoney(batchPlan.profit) or "—") .. " for the batch " .. (batchPlan.estimated and "|cff9a9da4(est.)|r " or "")
      .. " |cff9a9da4·|r  " .. T.MatsText(batchPlan))
  else
    local ss = T.CraftSecs(j.spellID)
    frame.title.text:SetText("Making |cffffffff" .. j.qty .. "×|r " .. (ns.Engine.RecipeName(row) or "?")
      .. ((ss and j.qty > 0) and ("  |cff9a9da4· " .. T.TimeText(ss * j.qty) .. "|r") or ""))
    frame.title.text:SetTextColor(unpack(K.DIFF[row.color] or C.text))
    -- the line follows the live listings once the AH has been read (plan); before that, your last scan (row)
    local anyLive = false
    for _, m in ipairs(plan.mats or {}) do if m.live and (m.short or 0) > 0 then anyLive = true end end
    -- once this job has seen live prices, stay on real numbers: live listings for what's left to buy,
    -- what you paid for what you bought (it doesn't fall back to the last scan after you've bought it all)
    if anyLive then j.live = true end
    local real = anyLive or j.live
    local per = (real and plan.perCraft) or row.profit
    local col = per and (per >= 0 and "|cff66d17a" or "|cffeb6161") or ""
    local src = (anyLive and "live" or (j.live and "what you paid" or "last scan")) .. (row.valueSrc == "vendor" and ", vendor" or "")
    local was = ""
    if real and row.profit and per and math.abs(per - row.profit) >= 100 then
      was = "  |cff9a9da4(was " .. K.SignedMoney(row.profit) .. ")|r"
    end
    frame.profit:SetText(col .. (per and K.SignedMoney(per) or "—") .. "|r each  |cff9a9da4(" .. src .. ")|r" .. was
      .. (multi and ("  |cff9a9da4·|r  " .. T.MatsText(plan)) or ""))
  end
  ShowQty(frame.qty, j.qty)
  frame.qty:SetShown(not multi); frame.minus:SetShown(not multi); frame.plus:SetShown(not multi)
  frame.profit:SetPoint("RIGHT", frame, "RIGHT", multi and -12 or -112, 0)
  local losers = 0 -- recipes in the batch that lose money at today's prices
  -- the left side lists what's still to make; finished recipes are one "Done (N)" line under them
  local active, doneList = {}, {}
  for _, e in ipairs(multi and j.list or {}) do
    if e.qty > 0 then active[#active + 1] = e else doneList[#doneList + 1] = e end
  end
  T.doneList = doneList
  if T.sel == "done" and #doneList == 0 then T.sel = nil end
  -- the batch's recipes, one line each; the one you can craft now is marked »
  for i, rr in ipairs(frame.recs) do
    local e = multi and active[i]
    rr.entry = e or nil
    if e then
      local er = ns.Engine.Row(e.line, e.spellID, ns.Professions.Skill(e.line) or 0)
      rr.icon:SetTexture(ns.Engine.RecipeIcon(er))
      local name = ns.Engine.RecipeName(er) or "?"
      if e.qty > 0 then
        -- a green check: your bags hold the mats for at least one of these right now
        local tick = (not Waiting(e) and CanMakeN(e) > 0) and "|TInterface\\RaidFrame\\ReadyCheck-Ready:12|t " or ""
        local cd = T.CooldownLeft(e.spellID)
        local block = (not e.paused and not cd) and T.BlockedBy(e) or nil
        if cd then WatchCooldown(e.spellID, cd, ns.RecipeData[e.spellID] and ns.RecipeData[e.spellID].output and ns.RecipeData[e.spellID].output.itemID) end
        if e.paused then
          rr.name:SetText("|cff9a9da4Paused · " .. name .. "|r")
        elseif cd then
          rr.name:SetText("|cff9a9da4" .. name .. "  · cooldown " .. T.CDText(cd) .. "|r")
        elseif block then
          rr.name:SetText(name .. "  |cff9a9da4· waits on " .. block .. "|r")
        else
          rr.name:SetText((i == j.cur and "|cffe2b54a» |r" or "") .. tick .. name)
        end
        rr.name:SetTextColor(unpack((e.paused or cd) and C.dim or K.DIFF[er.color] or C.text))
        rr.pause:Hide() -- (in the right side's header for the picked recipe)
        local sec = T.CraftSecs(e.spellID)
        rr.tm:SetText((sec and not e.paused and not cd) and (T.TimeText(sec * e.qty):gsub("≈ ", "")) or "")
        rr.pft:SetText(er.profit and ((er.profit >= 0 and "|cff66d17a+" or "|cffeb6161-") .. ns.FormatMoney(math.abs(er.profit), true) .. "|r") or "|cff9a9da4?|r")
        if er.profit and er.profit < 0 then losers = losers + 1 end
        -- (Take / vendor Buy for one recipe: pick it, then the main Buy button at the top)
        rr.take:Hide(); rr.vbuy:Hide(); rr.pft:Show()
        ShowQty(rr.n, e.qty); rr.n:Show()
      else
        rr.name:SetText("|cff66d17aDone ·|r |cff9a9da4" .. name .. "  (" .. (e.made or 0) .. " made)|r")
        rr.pft:SetText(""); rr.take:Hide(); rr.vbuy:Hide(); rr.pause:Hide(); rr.tm:SetText("")
        rr.name:SetTextColor(unpack(C.dim))
        rr.n:SetText(""); rr.n:Hide()
      end
      rr.minus:SetShown(e.qty > 0); rr.plus:SetShown(e.qty > 0)
      rr.selbg:SetShown(e.spellID == T.sel); rr.bar:SetShown(e.spellID == T.sel)
      rr:Show()
    else
      rr:Hide()
    end
  end
  if multi and losers > 0 then
    frame.profit:SetText((frame.profit:GetText() or "") .. "  |cffeb6161· " .. losers .. (losers == 1 and " loses" or " lose") .. " money|r")
  end
  local nrec = multi and math.min(#active, MAXREC) or 0
  local matTop = 78 + (nrec > 0 and (nrec * 28 + 6) or 0)
  if not InCombatLockdown() then
    frame.matTop = matTop
    for i, r in ipairs(rows) do r:ClearAllPoints(); r:SetPoint("TOPLEFT", 10, -matTop - (i - 1) * 32) end
  end
  matTop = frame.matTop or 78

  local p, need, searched = ns.AH.purchase, {}, {}
  local mailWant = {} -- mats this box is waiting on in the mailbox: { [itemID] = count }
  local costs = { total = 0, est = 0, vendor = 0 }
  local bank = false
  local shown = 0
  -- the rows: each mat, and under a part you're making, that part's own mats (indented) —
  -- so buying everything and making the parts all happens in this one box
  local items = {}
  local function AddMats(pl, depth)
    for _, m in ipairs(pl.mats) do
      m.cd = m.makeSpell and m.short > 0 and (m.make or m.dual) and T.CooldownLeft(m.makeSpell) or nil
      if m.cd then WatchCooldown(m.makeSpell, m.cd, m.itemID) end
      items[#items + 1] = { m = m, depth = depth }
      -- a part you could buy or make: say which is better for this batch, and how long making takes
      if false and m.dual and m.short > 0 and m.makeSaves then -- (the buy-or-make note is in the Buy / Make tooltips now)
        local d = m.makeSaves
        local t = m.makeSecs and (m.makeSecs >= 90 and (math.floor(m.makeSecs / 60 + 0.5) .. " min") or (math.ceil(m.makeSecs) .. " sec"))
        local txt
        if math.abs(d) < math.max(100, 0.02 * (m.buyUnit or 0) * m.short) then
          -- a few coppers either way isn't a reason to spend the time
          txt = "|cff9a9da4» Same price either way|r" .. (t and ("  ·  buying saves ≈ " .. t) or "")
        elseif d >= 0 then
          txt = "|cff66d17a» Making is cheaper|r by " .. ns.FormatMoney(d, true) .. (t and ("  ·  takes ≈ " .. t) or "")
        else
          txt = "|cfff5cc55» Buying is cheaper|r by " .. ns.FormatMoney(-d, true) .. (t and ("  ·  making ≈ " .. t) or "")
        end
        if m.cd then txt = txt .. "  ·  |cfff5cc55cooldown " .. T.CDText(m.cd) .. "|r" end
        items[#items + 1] = { note = txt, depth = depth }
      end
      if depth < 2 and m.makeSpell and m.make and m.short > 0 and not (m.fromBank > 0 and ns.Inventory.bankOpen) then
        local data = ns.RecipeData[m.makeSpell]
        local yield = data and data.output and data.output.quantity or 1
        local sub = ns.Engine.Row(data.skillLine, m.makeSpell, ns.Professions.Skill(data.skillLine) or 0)
        local crafts = math.max(1, math.ceil(m.short / yield))
        local subPlan = ns.Engine.Plan(sub, crafts, ns.AH.ladders, T.inv)
        local ready = true
        -- how many of the part your bags can make right now (some is enough to start — Moe, 2026-12-18:
        -- 40 Linen Cloth in bags made 20 bolts, but Make said "get the mats first" because 77 were needed)
        local can = crafts
        for _, sm in ipairs(subPlan.mats) do
          if sm.bags < sm.need then ready = false end
          local per = sm.need / crafts
          if per > 0 then can = math.min(can, math.floor((ns.GetItemCount(sm.itemID) or 0) / per)) end
        end
        m.partReady = ready
        m.partCan = can
        AddMats(subPlan, depth + 1)
      end
    end
  end
  AddMats(plan, 0)
  -- mats you already have in your bags: one line, "✓ 6 mats ready" (hover lists them) — only what still
  -- needs buying, making or taking gets its own row
  local readyList, rest = {}, {}
  for _, it in ipairs(items) do
    local rm = it.m
    if rm and rm.short <= 0 and (rm.fromBank or 0) == 0 and (rm.fromMail or 0) == 0 and (rm.bags or 0) >= rm.need then readyList[#readyList + 1] = rm
    else rest[#rest + 1] = it end
  end
  local readyItem, readyRows
  if multi then
    -- the batch window has room: each mat you have gets its own line (with its ✓), below the ones still to get
    if #readyList > 0 then
      readyRows = {}
      for _, rm in ipairs(readyList) do readyRows[#readyRows + 1] = { m = rm, depth = 0 } end
      items = rest
    end
  elseif #readyList >= 2 then readyItem = { readyGroup = readyList }; items = rest end
  -- vendor mats: with two or more, one line and one "Buy all" (a big batch listed every thread and dye)
  local vend, kept = {}, {}
  for _, it in ipairs(items) do
    local vm = it.m
    if vm and vm.vendor and not vm.make and not (vm.fromBank > 0 and ns.Inventory.bankOpen) and (vm.fromMail or 0) == 0 then vend[#vend + 1] = vm
    else kept[#kept + 1] = it end
  end
  if #vend >= 2 then kept[#kept + 1] = { vendorGroup = vend }; items = kept end
  if readyItem then items[#items + 1] = readyItem end
  for _, it in ipairs(readyRows or {}) do items[#items + 1] = it end
  T.shownItems = items
  for i, r in ipairs(rows) do
    local it = items[i]
    local m = it and it.m
    r.mat = m
    r.group = it and it.vendorGroup or nil
    r.readyg = it and it.readyGroup or false
    if it and it.readyGroup then
      shown = i
      r.icon:Show(); r.name:Show(); r.count:Show(); r.link:Show(); r.noteText:Hide(); r.buy:Hide()
      if not InCombatLockdown() then r.make:Hide() end
      r.icon:ClearAllPoints(); r.icon:SetPoint("LEFT", 0, 0)
      r.icon:SetTexture("Interface\\RaidFrame\\ReadyCheck-Ready")
      r.name:SetText("|cff66d17a" .. #it.readyGroup .. " mats ready|r")
      r.count:SetText("")
      r:Show()
    elseif it and it.vendorGroup then
      shown = i
      local g = it.vendorGroup
      r.icon:Show(); r.name:Show(); r.count:Show(); r.link:Show(); r.noteText:Hide()
      if not InCombatLockdown() then r.make:Hide() end
      r.icon:ClearAllPoints(); r.icon:SetPoint("LEFT", 0, 0)
      r.icon:SetTexture(ns.GetItemIcon(g[1].itemID))
      local ready, short, here, cost = 0, 0, 0, 0
      for _, vm in ipairs(g) do
        if vm.short <= 0 then ready = ready + 1
        else
          short = short + 1
          if vm.atMerchant then here = here + 1 end
          costs.any = true
          if vm.buyCost then
            cost = cost + vm.buyCost
            costs.total = costs.total + vm.buyCost; costs.est = costs.est + vm.buyCost; costs.vendor = costs.vendor + vm.buyCost
          else costs.unpriced = true end
        end
      end
      if short > 0 then need[#need + 1] = short .. (short == 1 and " vendor mat" or " vendor mats") end
      r.name:SetText("Vendor mats  |cff9a9da4(" .. #g .. ")|r")
      r.count:SetText(ready == #g and ("|cff66d17a" .. ready .. "/" .. #g .. "|r") or (ready .. "/" .. #g))
      local b = r.buy
      b:ClearAllPoints(); b:SetPoint("RIGHT"); b:SetWidth(90)
      if b.SetTint then b:SetTint(nil) end
      b.label:SetTextColor(unpack(C.text))
      if short == 0 then b:SetLabel("|TInterface\\RaidFrame\\ReadyCheck-Ready:14|t"); b:Disable()
      elseif here > 0 then b:SetLabel(here == short and "Buy all" or ("Buy " .. here .. " of " .. short)); b:Enable()
      else b:SetLabel("|cff8cbfffVendor|r" .. (cost > 0 and ("  " .. Compact(cost)) or "")); b:Disable() end
      b:Show()
      r:Show()
    elseif it and it.note then
      shown = i
      r.icon:Hide(); r.name:Hide(); r.count:Hide(); r.buy:Hide(); r.link:Hide()
      if not InCombatLockdown() then r.make:Hide() end
      r.noteText:ClearAllPoints(); r.noteText:SetPoint("LEFT", 31 + it.depth * 18, 0); r.noteText:SetPoint("RIGHT", -4, 0)
      r.noteText:SetText(it.note); r.noteText:Show()
      r:Show()
    elseif m then
      r.icon:Show(); r.name:Show(); r.count:Show(); r.link:Show(); r.noteText:Hide()
      shown = i
      r.icon:ClearAllPoints(); r.icon:SetPoint("LEFT", it.depth * 18, 0)
      r.icon:SetTexture(ns.GetItemIcon(m.itemID))
      r.name:SetText(K.ItemName(m.itemID))
      local inBags = m.bags >= m.need
      r.count:SetText((inBags and "|cff66d17a" or "") .. m.bags .. "/" .. m.need .. (inBags and "|r" or "")
        .. (m.have > m.bags and (" |cff8cbfff+" .. (m.have - m.bags) .. "b|r") or "")
        .. ((m.fromMail or 0) > 0 and (" |cfff5cc55+" .. m.fromMail .. "m|r") or "")
        .. ((m.usedElsewhere and not inBags) and (" |cff9a9da4(" .. m.usedElsewhere .. " used)|r") or ""))
      -- waiting in the mail: Take pulls it, even while the bag/mail counts are mid-update after the last take
      -- (for a moment a taken stack is in neither, and the mat looked short — that stopped Take part way)
      if (m.fromMail or 0) > 0 then mailWant[m.itemID] = (mailWant[m.itemID] or 0) + m.fromMail end
      local b = r.buy
      b.label:SetTextColor(unpack(C.text))
      local est = (not m.vendor and not m.make) and EstUnit(j, m) or nil
      if m.short > 0 and not m.make and not (m.fromBank > 0 and ns.Inventory.bankOpen) then
        costs.any = true
        local now = m.buyCost or (est and est * m.short)
        -- not enough listed right now: the rest is priced at the estimate and the total says so
        if m.live and not m.estLive and (m.available or 0) < m.short then
          costs.notEnough = true
          now = (m.buyCost or 0) + (est or 0) * (m.short - (m.available or 0))
        end
        if now then costs.total = costs.total + now else costs.unpriced = true end
        if est then costs.est = costs.est + est * m.short end
        if m.vendor then costs.est = costs.est + (m.buyCost or 0); costs.vendor = costs.vendor + (m.buyCost or 0) end
        if not (m.live or m.vendor) then costs.estimated = true end
      end
      -- two buttons side by side ([Buy] [Make]) leave less room: shorter prices on the Buy button
      local narrow = m.makeSpell ~= nil and m.short > 0 and m.dual and not (m.fromBank > 0 and ns.Inventory.bankOpen)
      local Price = function(c) return narrow and Compact(c) or ns.FormatMoney(c or 0, true) end
      if m.fromBank > 0 and ns.Inventory.bankOpen then
        need[#need + 1] = m.fromBank .. " " .. K.ItemName(m.itemID) .. " (bank)"
        bank = true
        b:SetLabel("|cff8cbfffTake " .. m.fromBank .. "|r"); b:Enable()
      elseif m.short <= 0 and m.fromBank > 0 then
        need[#need + 1] = m.fromBank .. " " .. K.ItemName(m.itemID) .. " (bank)"
        bank = true
        b:SetLabel("|cff8cbfffBank|r"); b:Disable()
      elseif m.short <= 0 and (m.fromMail or 0) > 0 then
        need[#need + 1] = m.fromMail .. " " .. K.ItemName(m.itemID) .. " (mailbox)"
        -- at the mailbox: Take pulls every mat this box is waiting on out of the mail
        if ns.Inventory.mailOpen then b:SetLabel("|cfff5cc55Take " .. m.fromMail .. "|r"); b:Enable()
        else b:SetLabel("|cfff5cc55In mailbox|r"); b:Disable() end
      elseif m.short <= 0 then
        b:SetLabel("|TInterface\\RaidFrame\\ReadyCheck-Ready:14|t"); b:Disable()
      elseif m.make then
        need[#need + 1] = m.short .. " " .. K.ItemName(m.itemID) .. (m.cd and (" (make · cooldown " .. T.CDText(m.cd) .. ")") or " (make)")
        b:SetLabel("|cff9a9da4Buy|r"); b:Enable() -- (shown only when you could buy it instead)
      elseif m.vendor then
        need[#need + 1] = m.short .. " " .. K.ItemName(m.itemID) .. " (vendor)"
        if m.atMerchant then b:SetLabel("Buy " .. m.short); b:Enable()
        else b:SetLabel("|cff8cbfffVendor|r" .. (m.buyCost and ("  " .. Compact(m.buyCost)) or "")); b:Disable() end
      elseif ns.AH.IsOpen() then
        need[#need + 1] = m.short .. " " .. K.ItemName(m.itemID)
        if p and p.itemID == m.itemID then
          if p.stage == "confirm" then b:SetLabel((p.moved and "|cffeb6161" or "") .. "OK " .. Price(p.total) .. (p.moved and "|r" or "")); b:Enable()
          else b:SetLabel("…"); b:Disable() end
        elseif m.live and (m.available or 0) > 0 then
          local d = Drift(est, m.avg)
          b:SetLabel((DRIFTCOL[d] or "") .. "Buy " .. Price(m.buyCost) .. (d and "|r" or "")); b:Enable()
        elseif m.live then
          b:SetLabel("None"); b:Disable()
        else
          b:SetLabel("…"); b:Disable(); searched[#searched + 1] = m.itemID
        end
      else
        need[#need + 1] = m.short .. " " .. K.ItemName(m.itemID) .. " (AH)"
        -- next to a Make button there's only room for the price
        b:SetLabel(m.buyCost and ((narrow and "≈" or "AH  ≈") .. Compact(m.buyCost)) or (narrow and "?" or "AH  ?")); b:Disable()
      end
      -- Make (craft the part here): for parts you make, or could make instead of buying
      local yield = m.makeSpell and ns.RecipeData[m.makeSpell] and ns.RecipeData[m.makeSpell].output and ns.RecipeData[m.makeSpell].output.quantity or 1
      local showMake = m.makeSpell ~= nil and m.short > 0 and (m.make or m.dual) and not (m.fromBank > 0 and ns.Inventory.bankOpen)
      if not InCombatLockdown() then
        local mk = r.make
        if showMake then
          local partLine = ns.RecipeData[m.makeSpell].skillLine
          mk.count = math.max(1, math.ceil(m.short / yield))
          if m.make and m.partCan and m.partCan > 0 then mk.count = math.min(mk.count, m.partCan) end -- what your bags can make now
          mk.profName = (ns.Professions.Get(partLine) or { name = ns.Professions.Name(partLine) }).name
          if m.cd then
            mk.mode = "cd" -- on cooldown: nothing to click until it's ready
            mk:SetAttribute("type", nil)
          elseif ns.Professions.CanCraft(partLine) and m.make and m.partReady == false and not ((m.partCan or 0) > 0) then
            mk.mode = "wait" -- its own mats (listed under it) aren't all in your bags yet
            mk:SetAttribute("type", nil)
          elseif ns.Professions.CanCraft(partLine) then
            mk.mode = "craft"
            ns.CraftSecure(mk)
          else
            mk.mode = "open"
            mk:SetAttribute("type", "spell"); mk:SetAttribute("spell", ns.Professions.SpellName(partLine))
          end
          local both = m.dual
          local col = (not m.make) and "|cff9a9da4" or (mk.mode == "wait" and "|cff9a9da4" or "|cff66d17a")
          if mk.mode == "cd" then mk.label:SetText("|cff9a9da4CD " .. T.CDText(m.cd) .. "|r")
          else mk.label:SetText(col .. "Make" .. ((not both and mk.mode == "craft") and (" " .. mk.count) or "") .. "|r") end
          mk:SetBackdropBorderColor(unpack(m.make and C.accent or C.border))
          mk:SetWidth(both and 58 or 90)
          mk:Show()
          b:ClearAllPoints(); b:SetPoint("RIGHT", -62, 0)
          b:SetWidth(58)
          if b.SetTint then b:SetTint((not m.make) and C.accent or nil) end
          b:SetShown(both)
          r.count:ClearAllPoints(); r.count:SetPoint("RIGHT", r, "RIGHT", both and -126 or -96, 0)
        else
          r.count:ClearAllPoints(); r.count:SetPoint("RIGHT", r, "RIGHT", -96, 0)
          mk:Hide()
          b:ClearAllPoints(); b:SetPoint("RIGHT"); b:SetWidth(90)
          if b.SetTint then b:SetTint(nil) end
          b:Show()
        end
      end
      r:Show()
    else
      r:Hide()
    end
  end
  if #searched > 0 then ns.AH.Search(searched) end
  T.mailWant = mailWant
  -- outline these in your bags: green = have all of it, gold = still need more
  local bagMarks = {}
  for _, it in ipairs(items) do
    local ms = it.vendorGroup or it.readyGroup or (it.m and { it.m }) or {}
    for _, mm in ipairs(ms) do
      if mm.need and mm.need > 0 then
        local st = (mm.bags or 0) >= mm.need and "ready" or "need"
        if bagMarks[mm.itemID] ~= "need" then bagMarks[mm.itemID] = st end
      end
    end
  end
  if ns.BagGlow then ns.BagGlow.Set(next(bagMarks) and bagMarks or nil) end

  local y = -matTop - shown * 32 - 4
  frame.cost:ClearAllPoints()
  if costs.any and j.qty > 0 then
    local txt
    if costs.estimated then
      txt = "Mats to buy: |cffffffff≈ " .. ns.FormatMoney(costs.total, true) .. "|r" .. (costs.unpriced and " + unpriced" or "") .. "  |cff9a9da4(last scan)|r"
    else
      local d, r = Drift(costs.est, costs.total)
      local pct = r and math.floor(math.abs(r - 1) * 100 + 0.5) or 0
      txt = "Mats to buy: " .. (DRIFTCOL[d] or "|cffffffff") .. ns.FormatMoney(costs.total, true) .. "|r"
        .. (d == "down" and ("  |cff66d17a" .. pct .. "% cheaper than your last scan|r")
          or d and ("  " .. DRIFTCOL[d] .. "up " .. pct .. "% since your last scan|r")
          or "  |cff9a9da4(live)|r")
        .. (costs.notEnough and "  |cffeb6161· not enough listed|r" or "")
    end
    if costs.vendor > 0 then txt = txt .. "\n|cff8cbfffincl. " .. ns.FormatMoney(costs.vendor, true) .. " of vendor mats|r" end
    if plan.cost and plan.cost > 0 then txt = txt .. "\n|cff9a9da4All mats at today's prices: " .. ns.FormatMoney(plan.cost, true) .. "|r" end
    if plan.stations then txt = txt .. "\n" .. T.StationLine(plan) end
    frame.cost:SetText(txt)
    frame.cost:SetPoint("TOPLEFT", 10, y); frame.cost:SetPoint("TOPRIGHT", -10, y)
    frame.cost:Show()
    y = y - math.max(16, frame.cost:GetStringHeight() or 16) - 4
  elseif plan.cost and plan.cost > 0 and j.qty > 0 then
    -- nothing left to buy: still say what the mats are worth (what this batch costs you)
    frame.cost:SetText("|cff66d17aAll mats in hand|r  |cff9a9da4· worth " .. ns.FormatMoney(plan.cost, true) .. " at today's prices|r"
      .. (plan.stations and ("\n" .. T.StationLine(plan)) or ""))
    frame.cost:SetPoint("TOPLEFT", 10, y); frame.cost:SetPoint("TOPRIGHT", -10, y)
    frame.cost:Show()
    y = y - math.max(16, frame.cost:GetStringHeight() or 16) - 4
  elseif plan.stations and j.qty > 0 then
    frame.cost:SetText(T.StationLine(plan))
    frame.cost:SetPoint("TOPLEFT", 10, y); frame.cost:SetPoint("TOPRIGHT", -10, y)
    frame.cost:Show()
    y = y - math.max(16, frame.cost:GetStringHeight() or 16) - 4
  else
    frame.cost:Hide()
  end
  frame.status:ClearAllPoints()
  frame.status:SetPoint("TOPLEFT", 10, y); frame.status:SetPoint("TOPRIGHT", -10, y)
  local ready = #need == 0
  local height
  -- a part you're making (cheaper than buying) whose own mats are in your bags: make it first, so the
  -- mats for everything else are in hand before the batch starts (the deepest part first)
  local part
  for _, it in ipairs(items) do
    local pm = it.m
    if pm and pm.make and pm.short > 0 and pm.makeSpell and (pm.partReady == true or (pm.partCan or 0) > 0) and not pm.cd and ns.RecipeData[pm.makeSpell]
      and not (pm.fromBank > 0 and ns.Inventory.bankOpen) and (not part or it.depth > part.depth) then
      part = { m = pm, depth = it.depth }
    end
  end
  local done0 = multi and Left(j) <= 0 or (not multi and j.qty <= 0)
  if part and not done0 then
    local pm = part.m
    local data = ns.RecipeData[pm.makeSpell]
    local yield = data.output and data.output.quantity or 1
    local n = math.max(1, math.ceil(pm.short / yield))
    if pm.partReady ~= true and (pm.partCan or 0) > 0 then n = math.min(n, pm.partCan) end -- some now, the rest after
    local pline = data.skillLine
    local pname = K.ItemName(pm.itemID)
    local rest = {}
    local mine = pm.short .. " " .. pname .. " (make)"
    for _, t in ipairs(need) do if t ~= mine then rest[#rest + 1] = t end end
    local saves = (pm.makeSaves and pm.makeSaves > 0) and (", saves " .. ns.FormatMoney(pm.makeSaves, true)) or ""
    local makeN = math.min(pm.short, n * yield)
    frame.status:SetText((multi and "|cff66d17aReady to make: " or "|cff66d17aFirst: make ") .. makeN .. (makeN < pm.short and (" of " .. pm.short) or "") .. " " .. pname .. "|r  |cff9a9da4(its mats are in your bags" .. saves .. ")|r"
      .. (#rest > 0 and ("\nThen still need: " .. table.concat(rest, ", ") .. ".") or "\nThen the rest."))
    local sh = math.max(16, frame.status:GetStringHeight() or 16)
    frame.craft:ClearAllPoints(); frame.craft:SetPoint("TOPLEFT", 10, y - sh - 6)
    if ns.Professions.CanCraft(pline) then
      SetCraftButton("part", "Make " .. n .. " " .. pname, n)
      frame.craft.partSpell, frame.craft.partLine = pm.makeSpell, pline
    else
      SetCraftButton("open", "Open " .. (ns.Professions.Get(pline) or { name = ns.Professions.Name(pline) }).name, 0, pline)
    end
    height = -y + sh + 6 + 32 + 10
  elseif multi then
    local done = Left(j) <= 0
    local where
    -- (what to do about it is said on the step line above: T.ShowStep)
    if done then where = ""
    elseif ready then where = "|cff66d17aYou have everything.|r"
    else
      where = "Still need: " .. table.concat(need, ", ") .. "."
    end
    frame.status:SetText(where)
    local sh = math.max(16, frame.status:GetStringHeight() or 16)
    if readyIdx and not done then
      -- craft the one your bags can make now (the rest can still be on the way)
      local name = ns.Engine.RecipeName(cur) or "?"
      frame.craft:ClearAllPoints(); frame.craft:SetPoint("TOPLEFT", 10, y - sh - 6)
      if CanCraftNow(j) then SetCraftButton("craft", "Craft " .. readyN .. " " .. name, readyN)
      else
        -- the button only opens the profession; which recipe comes next is said on the line above
        SetCraftButton("open", "Open " .. (ns.Professions.Get(j.line) or { name = "profession" }).name, 0, j.line)
        frame.status:SetText(where .. "  |cff9a9da4Next: " .. name .. "|r")
        sh = math.max(16, frame.status:GetStringHeight() or 16)
        frame.craft:ClearAllPoints(); frame.craft:SetPoint("TOPLEFT", 10, y - sh - 6)
      end
      height = -y + sh + 6 + 32 + 10
    else
      if not InCombatLockdown() then frame.craft:Hide() end
      height = -y + sh + 12
    end
  elseif j.qty <= 0 then
    frame.status:SetText("|cff66d17aDone!|r")
    if not InCombatLockdown() then frame.craft:Hide() end
    height = -y + 28
  elseif ready then
    frame.status:SetText("|cff66d17aYou have everything.|r")
    local canMake = j.qty
    for _, m in ipairs(row.mats) do canMake = math.min(canMake, math.floor((ns.GetItemCount(m.itemID) or 0) / m.qty)) end
    local sh = math.max(16, frame.status:GetStringHeight() or 16)
    frame.craft:ClearAllPoints(); frame.craft:SetPoint("TOPLEFT", 10, y - sh - 6)
    local enchantText = ns.Enchant and ns.Enchant.ButtonText(j.spellID)
    if enchantText and ns.Professions.CanCraft(j.line) then
      -- an enchant goes onto an item: pick it once, then every click (or your practise key) enchants it again
      local text, ready = ns.Enchant.ButtonText(j.spellID)
      SetCraftButton("enchant", (ready and not ns.Enchant.pendingYes) and (text .. "  ·  " .. j.qty .. " left") or text, 1)
      frame.status:SetText(ns.Enchant.pendingYes and "|cfff5cc55The game asks before replacing — press once more for Yes.|r"
        or ready and "|cff66d17aOne click (or your practise key) per enchant. When it asks to replace, press again for Yes.|r"
        or (ns.Enchant.Picking() and "|cff8cbfffOpen your bags (B) or character panel (C) and click it.|r"
          or "|cff8cbfffPick the item once — after that it's one click per enchant.|r"))
    elseif CanCraftNow(j) then SetCraftButton("craft", "Craft " .. canMake, canMake)
    else SetCraftButton("open", "Open " .. (ns.Professions.Get(j.line) or { name = "profession" }).name .. " to craft", 0, j.line) end
    height = -y + sh + 6 + 32 + 10
  else
    local onlyBank = true
    local onlyMail = true
    for _, n in ipairs(need) do if not n:find("%(bank%)$") then onlyBank = false end; if not n:find("%(mailbox%)$") then onlyMail = false end end
    local where = "Still need: " .. table.concat(need, ", ") .. "."
    if onlyMail then where = (ns.Inventory.mailOpen and "|cfff5cc55Mailbox open — click Take to pull the mats out:|r " or "|cfff5cc55Bought — waiting in your mailbox:|r ") .. table.concat(need, ", "):gsub(" %(mailbox%)", "") .. (ns.Inventory.mailOpen and "." or ". Take it out, then craft.") end
    if onlyMail then -- (said above)
    elseif onlyBank and ns.Inventory.bankOpen then where = "|cff8cbfffBank open — click Take on each.|r"
    elseif onlyBank then where = "|cff8cbfffTake from your bank:|r " .. table.concat(need, ", "):gsub(" %(bank%)", "") .. "."
    elseif ns.AH.IsOpen() then where = (multi and "Buy next gets the lit-up mat — or click Buy on any mat." or "Click Buy for each.") .. (bank and "  Then get the bank items out." or "")
    elseif ns.Vendor.open then where = "This merchant doesn't have the rest." end
    if ns.Inventory.mailOpen and next(mailWant) and not where:find("Mailbox open", 1, true) then
      where = "|cfff5cc55Mailbox open — click Take to pull the mats out.|r  " .. where
    end
    -- mats for some of them already in your bags: craft those now, keep collecting the rest
    local now = math.min(CanMakeN({ spellID = j.spellID }), j.qty)
    if now > 0 and not (ns.Enchant and ns.Enchant.ButtonText(j.spellID)) then
      frame.status:SetText("|cff66d17aMats for " .. now .. " in your bags.|r  " .. where)
      local sh = math.max(16, frame.status:GetStringHeight() or 16)
      frame.craft:ClearAllPoints(); frame.craft:SetPoint("TOPLEFT", 10, y - sh - 6)
      if CanCraftNow(j) then SetCraftButton("craft", "Craft " .. now, now)
      else SetCraftButton("open", "Open " .. (ns.Professions.Get(j.line) or { name = "profession" }).name .. " to craft " .. now, 0, j.line) end
      height = -y + sh + 6 + 32 + 10
    else
      frame.status:SetText(where)
      if not InCombatLockdown() then frame.craft:Hide() end
      height = -y + 12 + math.max(18, frame.status:GetStringHeight() or 0)
    end
  end
  if multi then
    -- the wide window: title + profit, then what's next and Craft (always in sight), then the two sides
    frame:SetWidth(WIDE)
    -- the step line first (what to do now), then what's still needed
    local y0 = -64 - T.ShowStep(j, { done = done0, items = items, readyIdx = readyIdx, part = part and not done0 }) - 8
    frame.status:ClearAllPoints(); frame.status:SetPoint("TOPLEFT", 10, y0); frame.status:SetPoint("TOPRIGHT", -10, y0)
    local sh = math.max(16, frame.status:GetStringHeight() or 16)
    local yy = y0 - sh - 6
    -- the two main buttons share a line: Buy next on the left, Craft on the right (alone: Craft gets the whole line)
    T.BuyAllLabel()
    local buyOn, craftOn = frame.rbuy:IsShown(), frame.craft:IsShown()
    local half = math.floor((WIDE - 28) / 2)
    if buyOn then frame.rbuy:ClearAllPoints(); frame.rbuy:SetPoint("TOPLEFT", 10, yy); frame.rbuy:SetWidth(half) end
    if craftOn then
      frame.craft:ClearAllPoints(); frame.craft:SetPoint("TOPLEFT", buyOn and (18 + half) or 10, yy)
      frame.craft:SetWidth(buyOn and half or (WIDE - 20))
    end
    if buyOn or craftOn then yy = yy - 32 - 8 end
    local top = yy
    -- needed nearby (top of the right side): the window grows by what it takes
    local needH = T.RefreshNeeds(j)
    local bottom = -(TALL + needH - 12)
    -- left: All recipes (fixed), then each recipe in a scroll area
    local all = frame.allRow
    all.text:SetText("Whole batch  |cff9a9da4· every mat|r")
    all.selbg:SetShown(T.sel == nil); all.bar:SetShown(T.sel == nil)
    all:ClearAllPoints(); all:SetPoint("TOPLEFT", 10, top); all:Show()
    local ls, lc = frame.lscroll, frame.lchild
    ls:ClearAllPoints(); ls:SetPoint("TOPLEFT", 10, top - 28); ls:SetSize(LEFTW, math.max(28, top - 28 - bottom)); ls:Show()
    lc:SetSize(LEFTW, math.max(1, nrec * 28))
    for i, rr in ipairs(frame.recs) do
      rr:ClearAllPoints(); rr:SetWidth(LEFTW); rr:SetPoint("TOPLEFT", lc, "TOPLEFT", 0, -(i - 1) * 28)
    end
    local dn = frame.doneRow
    if #doneList > 0 then
      local made = 0
      for _, e in ipairs(doneList) do made = made + (e.made or 0) end
      dn.text:SetText("|cff66d17aDone|r  |cff9a9da4(" .. #doneList .. (#doneList == 1 and " recipe" or " recipes") .. " · " .. made .. " made)|r")
      dn.selbg:SetShown(T.sel == "done"); dn.bar:SetShown(T.sel == "done")
      dn:ClearAllPoints(); dn:SetPoint("TOPLEFT", lc, "TOPLEFT", 0, -nrec * 28); dn:Show()
      lc:SetSize(LEFTW, (nrec + 1) * 28)
    else
      dn:Hide()
    end
    ls.Update()
    -- right: the picked recipe (or All) as a header, its mats in a scroll area, then the cost at the bottom
    local rh = frame.rhead
    if T.sel == "done" then
      -- the right side lists the finished recipes instead of mats
      local made = 0
      for i, r in ipairs(rows) do
        local e = doneList[i]
        r.mat, r.group, r.readyg = nil, nil, false
        if e then
          local er = ns.Engine.Row(e.line, e.spellID, ns.Professions.Skill(e.line) or 0)
          made = made + (e.made or 0)
          r.icon:ClearAllPoints(); r.icon:SetPoint("LEFT", 0, 0); r.icon:SetTexture(ns.Engine.RecipeIcon(er))
          r.name:SetText(ns.Engine.RecipeName(er) or "?")
          r.count:SetText("|cff66d17a" .. (e.made or 0) .. " made|r")
          r.icon:Show(); r.name:Show(); r.count:Show(); r.noteText:Hide(); r.buy:Hide(); r.hl:Hide()
          if not InCombatLockdown() then r.make:Hide() end
          r:Show()
        else
          r:Hide()
        end
      end
      shown = #doneList
      T.shownItems = {}
      frame.cost:SetText("|cff66d17a" .. made .. " made|r across " .. #doneList .. (#doneList == 1 and " recipe" or " recipes") .. ".")
      frame.cost:Show()
    end
    if T.sel == "done" then
      rh.name.text:SetText("Done")
      rh.meta:SetText("finished in this batch")
      rh.pause:Hide()
    elseif showSel then
      local er = ns.Engine.Row(sel.line, sel.spellID, ns.Professions.Skill(sel.line) or 0)
      local sec = T.CraftSecs(sel.spellID)
      rh.name.text:SetText((ns.Engine.RecipeName(er) or "?") .. "  |cffffffff×" .. sel.qty .. "|r")
      rh.meta:SetText((sec and (T.TimeText(sec * sel.qty) .. "  ·  ") or "") .. (er.profit and ((er.profit >= 0 and "|cff66d17a+" or "|cffeb6161-") .. ns.FormatMoney(math.abs(er.profit), true) .. "|r each") or "")
        .. "  ·  " .. T.MatsText(plan))
      rh.pause:SetLabel(sel.paused and "|cff66d17a>|r" or "II"); rh.pause:Show()
    else
      local bs = BatchSecs(j)
      rh.name.text:SetText("Whole batch")
      rh.meta:SetText((bs and bs > 0) and (T.TimeText(bs) .. " for the batch") or "every mat of the batch")
      rh.pause:Hide()
    end
    rh:ClearAllPoints(); rh:SetPoint("TOPLEFT", RIGHTX, top); rh:Show()
    if needH > 0 then
      frame.needBox:ClearAllPoints(); frame.needBox:SetPoint("TOPLEFT", RIGHTX, top - 44); frame.needBox:SetWidth(RIGHTW)
    end
    -- footer (bottom of the right side): what the mats still cost
    if shown == 0 then frame.cost:SetText("|cff66d17aNothing to get for this one.|r"); frame.cost:Show() end
    local fy = bottom
    if frame.cost:IsShown() then
      frame.cost:ClearAllPoints(); frame.cost:SetPoint("BOTTOMLEFT", frame, "TOPLEFT", RIGHTX, fy); frame.cost:SetWidth(RIGHTW)
      fy = fy + math.max(16, frame.cost:GetStringHeight() or 16) + 4
    end
    local rs, rc = frame.rscroll, frame.rchild
    rs:ClearAllPoints(); rs:SetPoint("TOPLEFT", RIGHTX, top - 44 - needH); rs:SetSize(RIGHTW, math.max(32, (top - 44 - needH) - fy - 4)); rs:Show()
    rc:SetSize(RIGHTW, math.max(1, shown * 32))
    for i, r in ipairs(rows) do
      r:SetParent(rc)
      r:ClearAllPoints(); r:SetWidth(RIGHTW); r.link:SetWidth(RIGHTW - 96); r:SetPoint("TOPLEFT", rc, "TOPLEFT", 0, -(i - 1) * 32)
    end
    rs.Update()
    ScrollToNext()
    frame.split:ClearAllPoints(); frame.split:SetPoint("TOPLEFT", RIGHTX - 10, top); frame.split:SetHeight(math.max(1, top - bottom)); frame.split:Show()
    frame:SetHeight(TALL + needH)
  else
    frame:SetWidth(WIDTH)
    frame.stepBox:Hide()
    frame.allRow:Hide(); frame.rhead:Hide(); frame.rbuy:Hide(); frame.split:Hide()
    if frame.needBox then frame.needBox:Hide() end
    frame.lscroll:Hide(); frame.rscroll:Hide(); frame.doneRow:Hide()
    for _, sf in ipairs({ frame.lscroll, frame.rscroll }) do sf.track:Hide(); sf.thumb:Hide() end
    for i, r in ipairs(rows) do
      -- back on the box itself (after a batch they sat in the right side's scroll area)
      r:SetParent(frame); r:SetWidth(WIDTH - 20); r.link:SetWidth(WIDTH - 20 - 96)
      r.nextbg:Hide(); r.nextbar:Hide()
      r:ClearAllPoints(); r:SetPoint("TOPLEFT", frame, "TOPLEFT", 10, -matTop - (i - 1) * 32)
    end
    frame.craft:SetWidth(WIDTH - 20)
    frame:SetHeight(height)
  end
end

-- at the mailbox: take out every mat this box is waiting on (one attachment at a time, never COD)
-- which batch recipes use a mat, and how many each needs: { { name, n } }
function T.MatUses(itemID)
  local j = Job()
  local out = {}
  for _, e in ipairs(j and j.list or {}) do
    if e.qty > 0 then
      for _, r in ipairs(ns.RecipeData[e.spellID] and ns.RecipeData[e.spellID].reagents or {}) do
        if r.itemID == itemID then
          out[#out + 1] = { name = ns.Engine.RecipeName(ns.Engine.Row(e.line, e.spellID, 0)) or "?", n = r.quantity * e.qty }
        end
      end
    end
  end
  return out
end
-- light up the mat rows a recipe uses (hovering its line); nil = none
function T.HighlightMats(spellID)
  local set = {}
  for _, r in ipairs(spellID and ns.RecipeData[spellID] and ns.RecipeData[spellID].reagents or {}) do set[r.itemID] = true end
  for _, r in ipairs(rows) do
    local m = rawget(r, "mat")
    if r.hl then r.hl:SetShown(m ~= nil and set[m.itemID] == true) end
  end
end
-- what one batch recipe still needs from the mail: { [itemID] = n } (its own need minus what's in your bags), nil if nothing
function T.RecipeMailWant(e)
  local want, any = {}, false
  for _, r in ipairs(ns.RecipeData[e.spellID] and ns.RecipeData[e.spellID].reagents or {}) do
    local short = r.quantity * e.qty - (ns.GetItemCount(r.itemID) or 0)
    local inMail = ns.Inventory.InMail(r.itemID) or 0
    if short > 0 and inMail > 0 then want[r.itemID] = math.min(short, inMail); any = true end
  end
  return any and want or nil
end
function T.TakeForRecipe(e)
  -- worked out again before every take (the bags fill as it goes), only what fits
  if ns.CrateMail then ns.CrateMail.Take(function()
    if T.FreeSlots() <= 0 then return {} end
    return (T.FitMailWant(Job(), e))
  end) end
end

-- one batch recipe's vendor mats that THIS merchant sells and your bags are short of: { [itemID] = n }, nil if none.
-- A mat you make (Cured Heavy Hide) counts its own vendor mats (Salt) for the ones you still have to make.
local function VendorNeeds(spellID, crafts, want, depth)
  local d = ns.RecipeData[spellID]
  if not d or depth > 2 or crafts <= 0 then return end
  for _, r in ipairs(d.reagents or {}) do
    local need = r.quantity * crafts
    local _, src = ns.Engine.MatCost(r.itemID, 0)
    local _, _, makeSpell = ns.Engine.MatOptions(r.itemID)
    if src == "vendor" or ns.Vendor.IsVendorItem(r.itemID) then
      want[r.itemID] = (want[r.itemID] or 0) + need
    elseif src == "make" and makeSpell and ns.RecipeData[makeSpell] then
      local short = need - (ns.GetItemCount(r.itemID) or 0)
      local out = ns.RecipeData[makeSpell].output
      local per = type(out) == "table" and out.quantity or 1
      if short > 0 then VendorNeeds(makeSpell, math.ceil(short / math.max(1, per)), want, depth + 1) end
    end
  end
end
T.VendorNeeds = VendorNeeds
function T.RecipeVendorWant(e)
  if not (e and e.qty and e.qty > 0 and ns.Vendor.open) then return nil end
  local want = {}
  VendorNeeds(e.spellID, e.qty, want, 0)
  local out, any = {}, false
  for id, n in pairs(want) do
    local short = n - (ns.GetItemCount(id) or 0)
    if short > 0 and ns.Vendor.MerchantIndex(id) then out[id] = short; any = true end
  end
  return any and out or nil
end
function T.RecipeVendorTip(owner, e)
  GameTooltip:SetOwner(owner, "ANCHOR_LEFT")
  GameTooltip:AddLine("Buy this recipe's vendor mats")
  local total = 0
  for id, n in pairs(T.RecipeVendorWant(e) or {}) do
    local unit = ns.Vendor.Price(id)
    total = total + (unit or 0) * n
    GameTooltip:AddDoubleLine(n .. "× " .. K.ItemName(id), unit and K.Money(unit * n) or "?", 1, 1, 1, 0.8, 0.8, 0.8)
  end
  if total > 0 then GameTooltip:AddDoubleLine("Total", K.Money(total), 1, 1, 1, 1, 1, 1) end
  GameTooltip:AddLine("Only what " .. e.qty .. "× this recipe still needs — the other recipes' mats aren't bought. Vendor mats at the bottom still buys for the whole batch.", 0.6, 0.6, 0.6, true)
  GameTooltip:Show()
end
function T.BuyVendorForRecipe(e)
  T.BuyVendorFit(Job(), e) -- only what fits in your bags
end

function T.TakeFromMail()
  -- worked out fresh before every take (what's in your bags now and how much room is left), so it stops once
  -- this trip's crafts are covered or your bags are full
  local j = Job()
  local only = T.SelEntry(j)
  local _, plan = T.FitMailWant(j, only)
  if plan.total == 0 then ns.Print("Bags full — post what you've made first.") return end
  if ns.CrateMail then ns.CrateMail.Take(function()
    if T.FreeSlots() <= 0 then return {} end
    return (T.FitMailWant(Job(), T.SelEntry(Job())))
  end) end
end

-- the grouped vendor mats: what each is, how many you have / need, its price, and whether this merchant sells it
function T.VendorGroupTip(owner, g)
  GameTooltip:SetOwner(owner, "ANCHOR_LEFT")
  GameTooltip:AddLine("Vendor mats")
  for _, m in ipairs(g) do
    local done = m.short <= 0
    GameTooltip:AddDoubleLine((done and "|cff66d17a" or "") .. K.ItemName(m.itemID) .. "  " .. m.bags .. "/" .. m.need .. (done and "|r" or ""),
      done and "have them" or ((m.buyCost and K.Money(m.buyCost) or "?") .. (m.atMerchant and "  |cff66d17ahere|r" or "")),
      1, 1, 1, 0.8, 0.8, 0.8)
  end
  local any = false
  for _, m in ipairs(g) do if m.short > 0 and m.atMerchant then any = true end end
  GameTooltip:AddLine(any and "Click: buys everything this merchant has, in one go." or "Open a merchant that sells them (Trade Goods / your profession's supplier), then click Buy all.", 0.6, 0.6, 0.6, true)
  GameTooltip:Show()
end
function T.BuyVendorGroup(g)
  do local j = Job(); T.BuyVendorFit(j, T.SelEntry(j)); return end
  local got, missing = {}, {}
  for _, m in ipairs(g) do
    if m.short > 0 then
      if m.atMerchant and ns.Vendor.Buy(m.itemID, m.short) then got[#got + 1] = m.short .. " " .. K.ItemName(m.itemID)
      else missing[#missing + 1] = K.ItemName(m.itemID) end
    end
  end
  if #got > 0 then ns.Print("Bought " .. table.concat(got, ", ") .. ".") end
  if #missing > 0 then ns.Print("This merchant doesn't sell: " .. table.concat(missing, ", ") .. ".") end
end

-- "Needs a Tanning Rack nearby · 1 rack (good for up to 34) · 9s 40c (in the profit)"
function T.StationLine(plan)
  local st = plan.station
  return "|cfff5cc55Needs a " .. st.name .. " nearby|r  ·  " .. plan.stations .. (plan.stations == 1 and " rack" or " racks")
    .. (plan.perStation and (" (good for up to " .. plan.perStation .. " each)") or "")
    .. (plan.stationCost and ("  ·  " .. ns.FormatMoney(plan.stationCost, true) .. " in the profit") or "")
end

function T.BuyClicked(m, mouse)
  if not m then return end
  local p = ns.AH.purchase
  if mouse == "RightButton" then if p then ns.AH.Cancel() end return end
  if m.short <= 0 and (m.fromMail or 0) > 0 and ns.Inventory.mailOpen then T.TakeFromMail() return end
  if m.fromBank > 0 and ns.Inventory.bankOpen then
    local got = ns.Inventory.TakeFromBank(m.itemID, m.fromBank)
    if got > 0 then ns.Print("Took " .. got .. " " .. K.ItemName(m.itemID) .. " from the bank.") end
    return
  end
  if m.make then
    -- you'd picked Make: Buy switches this mat to buying (the AH lookup starts; click Buy again to purchase)
    ns.Engine.SetMatChoice(m.itemID, "buy")
    if ns.AH.IsOpen() then ns.AH.Search({ m.itemID }) end
    T.Refresh()
    return
  end
  if m.vendor then
    -- only what fits in your bags for this trip
    local j = Job()
    local fit = j and select(1, T.FitVendorWant(j, T.SelEntry(j)))
    local n = fit and math.min(m.short, fit[m.itemID] or 0) or m.short
    if n <= 0 then ns.Print("Bags full — post what you've made first.") return end
    if ns.Vendor.Buy(m.itemID, n) then ns.Print("Bought " .. n .. " " .. K.ItemName(m.itemID) .. ".") end
    return
  end
  if p and p.itemID == m.itemID and p.stage == "confirm" then ns.AH.Confirm() return end
  if not p then ns.AH.StartBuy(m.itemID, m.short, m.buyCost) end
end

ns.On("SizeChanged", function() if frame then frame:SetScale(ns.Scale()) end end)

function T.Show()
  if not frame then Build() end
  if not Job() or InCombatLockdown() then return end
  if ns.char and ns.char.trackerMin then T.ShowMini(); return end -- you minimized it: the small bar
  hideAfterCombat = false
  if T.mini then T.mini:Hide() end
  frame:Show()
  T.PinTopLeft(false) -- (a spot saved by its right edge becomes its top-left corner once the box is up)
  T.Refresh()
end

-- ---------------------------------------------------------------- price jumped at the AH: an alert on top of the box
-- what one craft of each batch recipe would make if this mat cost `unit` each (direct use, or inside a part you make)
local function ProfitAt(itemID, unit)
  local j, out = Job(), {}
  for _, e in ipairs(j and j.list or {}) do
    if e.qty > 0 and not e.paused then
      local row = ns.Engine.Row(e.line, e.spellID, ns.Professions.Skill(e.line) or 0)
      local extra, uses = 0, false
      for _, m in ipairs(row.mats or {}) do
        if m.itemID == itemID then
          extra = extra + (unit - (m.unit or unit)) * m.qty; uses = true
        elseif m.src == "make" and m.makeSpell and ns.RecipeData[m.makeSpell] then
          -- a part you make (Solid Blasting Powder from Solid Stone): its share of the price change
          local d = ns.RecipeData[m.makeSpell]
          local per = (d.output and d.output.quantity) or 1
          for _, sr in ipairs(d.reagents or {}) do
            if sr.itemID == itemID then
              local cur = ns.Engine.MatCost(itemID, 1)
              extra = extra + (unit - (cur or unit)) * sr.quantity / per * m.qty; uses = true
            end
          end
        end
      end
      if uses and row.profit then
        out[#out + 1] = { name = ns.Engine.RecipeName(row) or "?", was = row.profit, now = row.profit - extra }
      end
    end
  end
  return out
end
T.ProfitAt = ProfitAt
local alert
local function BuildAlert()
  local C = K.C
  alert = CreateFrame("Frame", "MoeMoneyCraftsPriceAlert", frame, "BackdropTemplate")
  alert:SetPoint("BOTTOMLEFT", frame, "TOPLEFT", 0, 4); alert:SetPoint("BOTTOMRIGHT", frame, "TOPRIGHT", 0, 4)
  alert:SetHeight(70)
  K.Paint(alert, { 0.20, 0.09, 0.07, 0.96 }, C.bad)
  alert.title = K.Text(alert, 13, { 1, 0.6, 0.55 })
  alert.title:SetPoint("TOPLEFT", 10, -8); alert.title:SetPoint("RIGHT", -40, 0)
  alert.body = K.Text(alert, 12, C.text)
  alert.body:SetPoint("TOPLEFT", alert.title, "BOTTOMLEFT", 0, -4); alert.body:SetPoint("RIGHT", -180, 0)
  alert.body:SetWordWrap(true)
  alert.close = K.Button(alert, 24, 22, "×", 14)
  alert.close:SetPoint("TOPRIGHT", -8, -6)
  alert.close:SetScript("OnClick", function() alert.info = nil; alert:Hide() end)
  alert.buy = K.Button(alert, 160, 26, "", 12)
  alert.buy:SetPoint("BOTTOMRIGHT", -10, 8)
  alert.buy:SetTint(C.accent)
  alert.buy:SetScript("OnClick", function() T.AlertBuy() end)
  alert:Hide()
end
function T.AlertLabel()
  if not (alert and alert.info) then return end
  local i, p = alert.info, ns.AH.purchase
  if p and p.itemID == i.itemID and p.stage == "confirm" then alert.buy:SetLabel("OK " .. ns.FormatMoney(p.total or 0, true)); alert.buy:Enable()
  elseif p then alert.buy:SetLabel("…"); alert.buy:Disable()
  elseif not ns.AH.IsOpen() then alert.buy:SetLabel("|cff9a9da4AH closed|r"); alert.buy:Disable()
  else alert.buy:SetLabel("Buy " .. i.qty .. " at " .. ns.FormatMoney(i.now, true)); alert.buy:Enable() end
end
-- the AH quoted more than 10% over the plan (AH.lua stopped the purchase): show it here. false = box not up (chat instead)
function T.PriceAlert(info)
  if not (frame and frame:IsShown() and Job() and info and info.itemID) then return false end
  if not alert then BuildAlert() end
  alert.info = info
  local pct = math.floor((info.now / info.planned - 1) * 100 + 0.5)
  alert.title:SetText("Price jumped " .. pct .. "%: " .. info.qty .. " " .. K.ItemName(info.itemID) .. " — planned " .. ns.FormatMoney(info.planned, true) .. ", now " .. ns.FormatMoney(info.now, true))
  local unit = info.now / math.max(1, info.qty)
  local lines = {}
  for _, x in ipairs(ProfitAt(info.itemID, unit)) do
    local good = x.now >= 0
    lines[#lines + 1] = x.name .. ": " .. (good and "|cff66d17a" or "|cffeb6161") .. K.SignedMoney(x.now) .. "|r each at this price  |cff9a9da4(was " .. K.SignedMoney(x.was) .. ")|r"
    if #lines >= 3 then break end
  end
  alert.body:SetText(#lines > 0 and table.concat(lines, "\n") or "Nothing bought. Click Buy to get it at the new price, or × to skip it.")
  alert:SetHeight(34 + math.max(16, alert.body:GetStringHeight() or 16) + 8)
  T.AlertLabel()
  alert:Show()
  return true
end
function T.AlertBuy()
  local i = alert and alert.info
  if not (i and ns.AH.IsOpen()) then return end
  local p = ns.AH.purchase
  if p and p.itemID == i.itemID and p.stage == "confirm" then ns.AH.Confirm() return end
  if p then return end
  -- the new total is the plan now: the quote that follows is the price you just saw, then OK buys it
  ns.AH.StartBuy(i.itemID, i.qty, i.now)
end
ns.On("PurchaseChanged", function() if alert and alert:IsShown() then T.AlertLabel() end end)
ns.On("Purchased", function(itemID) if alert and alert.info and alert.info.itemID == itemID then alert.info = nil; alert:Hide() end end)
ns.On("AHChanged", function(open) if alert and alert:IsShown() then if not open then alert.info = nil; alert:Hide() else T.AlertLabel() end end end)

-- ---------------------------------------------------------------- minimized: a small bar at the top of the screen
local function BuildMini()
  local C = K.C
  local m = CreateFrame("Button", "MoeMoneyCraftsTrackerMini", UIParent, "BackdropTemplate")
  m:SetSize(300, 28)
  m:SetScale(ns.Scale())
  m:SetFrameStrata("MEDIUM")
  m:SetClampedToScreen(true)
  m:SetMovable(true)
  m:RegisterForDrag("LeftButton")
  K.Paint(m, { 0.07, 0.08, 0.09, 0.94 }, C.accent)
  m.icon = m:CreateTexture(nil, "ARTWORK")
  m.icon:SetSize(20, 20); m.icon:SetPoint("LEFT", 6, 0); m.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  m.text = K.Text(m, 13, C.text)
  m.text:SetPoint("LEFT", m.icon, "RIGHT", 6, 0); m.text:SetPoint("RIGHT", -8, 0)
  local dragged = 0
  m:SetScript("OnDragStart", function(self) self:StartMoving() end)
  m:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing(); dragged = GetTime()
    local p, _, rp, x, y = self:GetPoint()
    ns.db.trackerMini = { point = p, relPoint = rp, x = x, y = y }
  end)
  m:SetScript("OnClick", function() if GetTime() - dragged > 0.25 then T.Restore() end end)
  m:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:AddLine("Moe Money Crafts")
    GameTooltip:AddLine("Click to open the box again. Drag to move.", 1, 1, 1, true)
    GameTooltip:Show()
  end)
  m:SetScript("OnLeave", function() GameTooltip:Hide() end)
  local pos = ns.db.trackerMini
  if pos and pos.point then m:SetPoint(pos.point, UIParent, pos.relPoint, pos.x, pos.y)
  else m:SetPoint("TOP", UIParent, "TOP", 0, -60) end -- top of the screen, middle
  m:Hide()
  T.mini = m
end
function T.UpdateMini()
  local m, j = T.mini, Job()
  if not (m and m:IsShown() and j) then return end
  Sync(j)
  -- every job uses the batch window, even one recipe (the Druid's one-recipe job got the old box — Moe, 2026-12-14);
  -- only an enchant (cast onto an item, one at a time) keeps the small box with its Enchant button
  local multi = #j.list > 1 or not (ns.Enchant and ns.Enchant.EnchantSlot and ns.Enchant.EnchantSlot(j.spellID))
  local cur = ns.Engine.Row(j.line, j.spellID, ns.Professions.Skill(j.line) or 0)
  m.icon:SetTexture(ns.Engine.RecipeIcon(cur))
  if multi then
    local bs = BatchSecs(j)
    m.text:SetText("|cffe2b54aMoe Money Batch|r  ·  " .. Left(j) .. " to make" .. ((bs and bs > 0) and ("  ·  " .. T.TimeText(bs)) or ""))
  else
    m.text:SetText("|cffe2b54aMoe Money Crafts|r  ·  " .. math.max(0, j.qty or 0) .. "× " .. (ns.Engine.RecipeName(cur) or "?"))
  end
  m:SetWidth(math.min(420, math.max(220, (m.text:GetStringWidth() or 200) + 44)))
end
function T.ShowMini()
  if not T.mini then BuildMini() end
  if frame and frame:IsShown() then frame:Hide() end
  T.mini:Show()
  T.UpdateMini()
end
function T.Minimize()
  if InCombatLockdown() then ns.Print("Can't minimize in combat — try again after.") return end
  ns.char.trackerMin = true
  T.ShowMini()
end
function T.Restore()
  if InCombatLockdown() then ns.Print("Can't open the box in combat — try again after.") return end
  ns.char.trackerMin = nil
  if T.mini then T.mini:Hide() end
  T.Show()
end

-- ---------------------------------------------------------------- live updates
local refreshSoon = ns.Debounce(0.2, function() T.Refresh() end)
ns.On("Init", function()
  K = ns.UI.Kit
  if Job() then C_Timer.After(1, T.Show) end
end)
for _, name in ipairs({ "DataChanged", "LadderUpdated", "PurchaseChanged", "AHChanged", "EnchantChanged" }) do
  ns.On(name, function() if frame and frame:IsShown() then refreshSoon() end end)
end
ns.RegisterEvent("BAG_UPDATE_DELAYED", function() if frame and frame:IsShown() then refreshSoon() end; T.UpdateMini() end)
ns.RegisterEvent("UNIT_SPELLCAST_SUCCEEDED", function(_, unit, _, spellID)
  local j = Job()
  if unit ~= "player" or not j then return end
  Sync(j)
  local hit
  for _, e in ipairs(j.list) do if e.spellID == spellID and e.qty > 0 then hit = e break end end
  if not hit then return end
  hit.qty = hit.qty - 1
  hit.made = (hit.made or 0) + 1
  LearnCraft(spellID)
  Sync(j)
  LogCraft(j, spellID)
  if ns.History and ns.History.Refresh then pcall(ns.History.Refresh) end
  if Left(j) <= 0 then
    local made = 0
    for _, e in ipairs(j.list) do made = made + (e.made or 0) end
    ns.Print("Done — made " .. made .. ". " .. T.DoneText(j))
    C_Timer.After(4, function() if Job() == j and Left(j) <= 0 then T.Stop() end end)
  end
  refreshSoon()
  T.UpdateMini()
end)
-- when the job's profession window opens, jump it to the recipe
-- (tried a few times: Naowh resets its selection while it finishes opening)
local function JumpToJob()
  local j = Job()
  if not (j and j.qty > 0) then return end
  if ns.Professions.openLine ~= j.line and ns.Professions.ScanOpenProfession then ns.Professions.ScanOpenProfession() end
  if ns.Professions.openLine ~= j.line then return end
  local row = ns.Engine.Row(j.line, j.spellID, ns.Professions.Skill(j.line) or 0)
  if row.known then ns.UI.JumpToRecipe(row, true) end
end
ns.RegisterEvent("TRADE_SKILL_SHOW", function()
  for _, delay in ipairs({ 0.3, 0.8, 1.5, 2.5 }) do C_Timer.After(delay, JumpToJob) end
  C_Timer.After(0.8, function() if frame and frame:IsShown() then T.Refresh() end end)
end)

ns.RegisterEvent("PLAYER_REGEN_ENABLED", function()
  if hideAfterCombat then hideAfterCombat = false; if frame and not Job() then frame:Hide() end end
  if frame and frame:IsShown() then T.Refresh() end
end)

-- ================================================================ the Disenchant box (2026-11-24)
-- What you bought from the Disenchant deals list, start to finish: at the AH it's counted on the panel;
-- close the AH and this box stays on screen; at the mailbox it takes out ONLY those items (never other
-- mail); then "Disenchant next" (button or key) disenchants one per press, and the box keeps score:
-- what the mats you got are worth vs what the math expected vs what you paid.
-- ns.char.deList = { items = { { id, paid, value, state = "mail"|"bags"|"done", got, gotMats } } }
local D = {}
ns.DEBox = D
D.MAXLINES = 12
D.SPELL = 13262 -- Disenchant
D.pending = {} -- [itemID] = deal row, while a Buy from the Disenchant list is in progress
local box

local function List()
  ns.char.deList = ns.char.deList or { items = {} }
  return ns.char.deList
end
D.List = List
function D.Open() -- items not disenchanted yet
  local n = 0
  for _, e in ipairs(List().items) do if e.state ~= "done" then n = n + 1 end end
  return n
end
-- totals: bought, expected, paid, and (for the ones done) what they really gave
function D.Totals()
  local t = { n = 0, open = 0, paid = 0, value = 0, done = 0, got = 0, doneValue = 0, donePaid = 0 }
  for _, e in ipairs(List().items) do
    t.n, t.paid, t.value = t.n + 1, t.paid + (e.paid or 0), t.value + (e.value or 0)
    if e.state == "done" then
      t.done, t.got, t.doneValue, t.donePaid = t.done + 1, t.got + (e.got or 0), t.doneValue + (e.value or 0), t.donePaid + (e.paid or 0)
    else t.open = t.open + 1 end
  end
  return t
end
function D.Add(itemID, paid, value)
  table.insert(List().items, { id = itemID, paid = paid or 0, value = value or 0, state = "mail", at = time() })
  D.boughtThisVisit = true
  ns.Fire("DEListChanged")
end
function D.Clear()
  ns.char.deList = nil
  ns.Fire("DEListChanged")
end
-- the Buy on a Disenchant deals row: remember which deal it was, so the purchase lands on the list
ns.On("Purchased", function(itemID, p)
  local d = itemID and D.pending[itemID]
  if not d then return end
  D.pending[itemID] = nil
  D.Add(itemID, p and p.total or d.price, d.value)
end)
ns.On("PurchaseChanged", function()
  -- a purchase that was dropped (error, no answer) leaves nothing pending
  if not ns.AH.purchase then for id in pairs(D.pending) do if not ns.AH.ladders[id] then D.pending[id] = nil end end end
end)

-- where each item is: in your bags up to how many you carry, the rest still in the mailbox
local function Place()
  local seen = {}
  for _, e in ipairs(List().items) do
    if e.state ~= "done" then
      seen[e.id] = (seen[e.id] or 0) + 1
      e.state = seen[e.id] <= (ns.GetItemCount(e.id) or 0) and "bags" or "mail"
    end
  end
end
-- the next item to disenchant: bag and slot of one you bought
local CC = C_Container or {}
local function NextInBags()
  for _, e in ipairs(List().items) do
    if e.state == "bags" then
      for bag = 0, NUM_BAG_SLOTS or 4 do
        for slot = 1, (CC.GetContainerNumSlots and CC.GetContainerNumSlots(bag)) or 0 do
          local info = CC.GetContainerItemInfo and CC.GetContainerItemInfo(bag, slot)
          if info and info.itemID == e.id and not info.isLocked then return e, bag, slot end
        end
      end
    end
  end
end
D.NextInBags = NextInBags

-- ---------------------------------------------------------------- mailbox: take out only what you bought
local taking = false
function D.TakeFromMail()
  if taking or not (ns.Inventory.mailOpen and GetInboxNumItems and GetInboxItem and TakeInboxItem) then return end
  Place()
  local want = {}
  for _, e in ipairs(List().items) do if e.state == "mail" then want[e.id] = (want[e.id] or 0) + 1 end end
  if not next(want) then return end
  for i = 1, GetInboxNumItems() or 0 do
    local cod = GetInboxHeaderInfo and select(6, GetInboxHeaderInfo(i)) or 0
    if (cod or 0) == 0 then
      for a = 1, (ATTACHMENTS_MAX_RECEIVE or 16) do
        local _, itemID = GetInboxItem(i, a)
        if itemID and (want[itemID] or 0) > 0 then
          taking = true
          TakeInboxItem(i, a)
          -- one at a time: the inbox changes after each take; carry on when it has
          C_Timer.After(0.6, function() taking = false; D.TakeFromMail() end)
          return
        end
      end
    end
  end
end
ns.RegisterEvent("MAIL_SHOW", function() C_Timer.After(0.6, function() if D.Open() > 0 then D.Show(); D.TakeFromMail() end end) end)
ns.RegisterEvent("MAIL_INBOX_UPDATE", function() if D.Open() > 0 and not taking then C_Timer.After(0.3, D.TakeFromMail) end end)

-- ---------------------------------------------------------------- disenchanting + keeping score
D.casting = nil
local function MatWorth(itemID, qty)
  local p = ns.Prices.Get(itemID)
  local price = p and math.min(p.sell, p.usualLow or p.sell) or 0
  return qty * price * ns.AH_CUT
end
ns.RegisterEvent("UNIT_SPELLCAST_SUCCEEDED", function(_, unit, _, spellID)
  if unit ~= "player" or spellID ~= D.SPELL or not D.casting then return end
  local e = D.casting
  e.state, e.got, e.gotMats, e.doneAt = "done", 0, {}, time()
  D.lastDone = e
  ns.Fire("DEListChanged")
end)
-- what it gave: read the loot window that opens right after
ns.RegisterEvent("LOOT_OPENED", function()
  local e = D.lastDone
  if not (e and e.doneAt and time() - e.doneAt <= 3 and GetNumLootItems) then return end
  D.lastDone = nil
  local got = 0
  for i = 1, GetNumLootItems() or 0 do
    local link = GetLootSlotLink and GetLootSlotLink(i)
    local id = link and tonumber(link:match("item:(%d+)"))
    local qty = select(3, GetLootSlotInfo(i)) or 1
    if id then
      e.gotMats[#e.gotMats + 1] = { id = id, n = qty }
      got = got + MatWorth(id, qty)
    end
  end
  e.got = math.floor(got + 0.5)
  ns.Fire("DEListChanged")
end)

-- ---------------------------------------------------------------- the box
local function Build()
  local K = ns.UI.Kit
  local C = K.C
  box = CreateFrame("Frame", "MoeMoneyCraftsDisenchant", UIParent, "BackdropTemplate")
  box:SetSize(320, 140)
  box:SetScale(ns.Scale())
  box:SetFrameStrata("MEDIUM")
  box:SetClampedToScreen(true)
  box:SetMovable(true); box:EnableMouse(true); box:RegisterForDrag("LeftButton")
  box:SetScript("OnDragStart", box.StartMoving)
  box:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    local p, _, rp, x, y = self:GetPoint()
    ns.db.deBox = { p, rp, x, y }
  end)
  K.Paint(box, { 0.07, 0.08, 0.09, 0.94 }, C.border)
  local pos = ns.db.deBox
  if pos then box:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4]) else box:SetPoint("RIGHT", UIParent, "RIGHT", -260, 60) end
  box.title = K.Text(box, 14, C.accent)
  box.title:SetPoint("TOPLEFT", 10, -9)
  local close = K.Button(box, 24, 22, "×", 14)
  close:SetPoint("TOPRIGHT", -6, -6)
  close:SetScript("OnClick", function()
    if D.Open() == 0 then D.Clear() end -- all done: the list is finished
    D.Hide()
  end)
  close:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine(D.Open() == 0 and "Done — close and clear the list" or "Hide (the list stays; it comes back at the mailbox)")
    GameTooltip:Show()
  end)
  close:SetScript("OnLeave", function() GameTooltip:Hide() end)
  box.lines = {}
  for i = 1, D.MAXLINES do
    local l = CreateFrame("Frame", nil, box)
    l:SetSize(300, 20)
    l:SetPoint("TOPLEFT", 10, -34 - (i - 1) * 21)
    l.icon = l:CreateTexture(nil, "ARTWORK"); l.icon:SetSize(18, 18); l.icon:SetPoint("LEFT")
    l.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    l.state = K.Text(l, 12, C.dim, "RIGHT"); l.state:SetPoint("RIGHT")
    l.name = K.Text(l, 12, C.text); l.name:SetPoint("LEFT", l.icon, "RIGHT", 6, 0); l.name:SetPoint("RIGHT", l.state, "LEFT", -6, 0)
    l:Hide()
    box.lines[i] = l
  end
  box.score = K.Text(box, 12, C.text); box.score:SetWordWrap(true)
  box.status = K.Text(box, 12, C.dim); box.status:SetWordWrap(true)
  -- Disenchant next: a secure spell button aimed at the next item you bought (one item per press)
  local b = CreateFrame("Button", "MoeMoneyCraftsDisenchantButton", box, "SecureActionButtonTemplate, BackdropTemplate")
  b:SetSize(300, 30)
  K.Paint(b, C.row, C.accent)
  b.label = K.Text(b, 13, C.text, "CENTER"); b.label:SetPoint("LEFT", 8, 0); b.label:SetPoint("RIGHT", -8, 0); b.label:SetWordWrap(false)
  b:RegisterForClicks("AnyUp")
  b:SetScript("PreClick", function() D.casting = D.aim end)
  b:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:AddLine("Disenchant the next item you bought")
    GameTooltip:AddLine("One per press. Bind a key: Esc › Options › Key Bindings › Moe Money Crafts › Disenchant next.", 1, 1, 1, true)
    GameTooltip:Show()
  end)
  b:SetScript("OnLeave", function() GameTooltip:Hide() end)
  box.de = b
  box:Hide()
end
-- the key (Key Bindings › Moe Money Crafts): a tiny always-there copy of the button
local key = CreateFrame("Button", "MoeMoneyCraftsDisenchantKey", UIParent, "SecureActionButtonTemplate")
key:SetSize(1, 1); key:SetPoint("TOPLEFT", UIParent, "TOPLEFT", -10, 10); key:SetAlpha(0)
key:RegisterForClicks("AnyUp")
key:SetScript("PreClick", function() D.casting = D.aim end)
_G["BINDING_NAME_CLICK MoeMoneyCraftsDisenchantKey:LeftButton"] = "Disenchant next (bought from Disenchant deals)"

local function SpellName() return (GetSpellInfo and GetSpellInfo(D.SPELL)) or (C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(D.SPELL)) or "Disenchant" end
local function Aim(bag, slot)
  if InCombatLockdown() then return end
  for _, b in ipairs({ box and box.de, key }) do
    if b then
      if bag then
        b:SetAttribute("type", "spell"); b:SetAttribute("spell", SpellName())
        b:SetAttribute("target-bag", bag); b:SetAttribute("target-slot", slot)
      else
        b:SetAttribute("type", nil)
      end
    end
  end
end

function D.Refresh()
  if not box or InCombatLockdown() then return end
  local K = ns.UI.Kit
  local C = K.C
  Place()
  local items = List().items
  local t = D.Totals()
  box.title:SetText("Disenchant  |cffffffff" .. t.open .. " to go|r" .. (t.done > 0 and ("  |cff9a9da4· " .. t.done .. " done|r") or ""))
  local y = -34
  for i, l in ipairs(box.lines) do
    local e = items[i]
    if e then
      l.icon:SetTexture(ns.GetItemIcon(e.id))
      l.name:SetText(K.ItemName(e.id))
      local q = select(3, ns.GetItemInfo(e.id))
      local qc = q and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q]
      if qc and e.state ~= "done" then l.name:SetTextColor(qc.r, qc.g, qc.b) else l.name:SetTextColor(unpack(C.dim)) end
      if e.state == "done" then
        local d = (e.got or 0) - (e.paid or 0)
        l.state:SetText(e.got and ((d >= 0 and "|cff66d17a+" or "|cffeb6161-") .. ns.FormatMoney(math.abs(d), true) .. "|r") or "|cff9a9da4done|r")
      elseif e.state == "bags" then l.state:SetText("|cff66d17ain bags|r")
      else l.state:SetText("|cfff5cc55in mailbox|r") end
      l:Show()
      y = -34 - i * 21
    else
      l:Hide()
    end
  end
  if #items > D.MAXLINES then y = y - 2 end
  -- score: what the done ones really gave vs what the math expected vs what you paid
  box.score:ClearAllPoints(); box.score:SetPoint("TOPLEFT", 10, y - 4); box.score:SetPoint("TOPRIGHT", -10, y - 4)
  if t.done > 0 then
    local net = t.got - t.donePaid
    box.score:SetText("Got " .. ns.FormatMoney(t.got, true) .. " of mats · expected " .. ns.FormatMoney(t.doneValue, true)
      .. " · paid " .. ns.FormatMoney(t.donePaid, true) .. "  →  " .. (net >= 0 and "|cff66d17a+" or "|cffeb6161-") .. ns.FormatMoney(math.abs(net), true) .. "|r")
  else
    box.score:SetText("Expected " .. ns.FormatMoney(t.value, true) .. " of mats for " .. ns.FormatMoney(t.paid, true) .. " paid  →  |cff66d17a+"
      .. ns.FormatMoney(math.max(0, t.value - t.paid), true) .. "|r")
  end
  y = y - 4 - math.max(16, box.score:GetStringHeight() or 16) - 4
  -- next step + the button
  local e, bag, slot = NextInBags()
  D.aim = e
  Aim(bag, slot)
  local status
  if t.open == 0 then status = "|cff66d17aAll done.|r Sell the mats at the auction house. × clears the list."
  elseif e and not ns.Sales.EnchantingSkill() then status = "|cffeb6161This character can't disenchant (no Enchanting).|r"
  elseif e then status = "Press |cffffffffDisenchant|r (or your key) — one item per press."
  elseif ns.Inventory.mailOpen then status = "Taking your items out of the mailbox…"
  else status = "Next: go to your |cffffffffmailbox|r — your items are waiting there." end
  box.status:ClearAllPoints(); box.status:SetPoint("TOPLEFT", 10, y); box.status:SetPoint("TOPRIGHT", -10, y)
  box.status:SetText(status)
  y = y - math.max(16, box.status:GetStringHeight() or 16) - 6
  local b = box.de
  b:ClearAllPoints(); b:SetPoint("TOPLEFT", 10, y)
  if e then
    b.label:SetText("Disenchant " .. K.ItemName(e.id))
    b:Show()
    y = y - 30 - 8
  else
    b:Hide()
  end
  box:SetHeight(-y + 4)
end

function D.Show()
  if InCombatLockdown() then return end
  if #List().items == 0 then return end
  if not box then Build() end
  box:SetScale(ns.Scale())
  box:Show()
  D.Refresh()
end
function D.Hide() if box and not InCombatLockdown() then box:Hide() end end
function D.IsShown() return box ~= nil and box:IsShown() end

local soon = ns.Debounce(0.2, function() if D.IsShown() then D.Refresh() end end)
for _, ev in ipairs({ "DEListChanged", "DataChanged" }) do ns.On(ev, function() soon() end) end
ns.RegisterEvent("BAG_UPDATE_DELAYED", function() soon() end)
ns.RegisterEvent("PLAYER_REGEN_ENABLED", function() if D.IsShown() then D.Refresh() end end)
-- closing the auction house after buying: the box takes over (it never pops up while you're still buying)
ns.RegisterEvent("AUCTION_HOUSE_SHOW", function() D.boughtThisVisit = false end)
ns.RegisterEvent("AUCTION_HOUSE_CLOSED", function()
  if D.boughtThisVisit and D.Open() > 0 then D.Show() end
  D.boughtThisVisit = false
end)
ns.On("SizeChanged", function() if box then box:SetScale(ns.Scale()) end end)

-- ---------------------------------------------------------------- mailbox: take crate items
-- At the mailbox, a "Take crate items" button beside the inbox: one click takes out your Waylaid Crates and
-- whatever fills them (the cheapest bundle for each kind of crate, up to what's still missing from your
-- bags) — one attachment at a time, never anything with cash on delivery.
local CM = {}
ns.CrateMail = CM
local mailBtn, cmTaking = nil, false
-- what to take: { [itemID] = how many more you want in your bags } (math.huge for the crates themselves)
function CM.Wanted()
  local data = ns.Engine.CrateData and ns.Engine.CrateData()
  if not data then return {} end
  local want = {}
  for crateID in pairs(data) do want[crateID] = math.huge end
  local ok, crates = pcall(ns.Engine.Crates)
  for _, c in ipairs(ok and crates or {}) do
    local b = c.best
    if b and b.need > b.bags then want[b.itemID] = (want[b.itemID] or 0) + (b.need - b.bags) end
  end
  return want
end
-- the inbox attachments worth taking: { {mail, slot, itemID, count}, ... }
function CM.Matches(wantFn)
  if not (ns.Inventory.mailOpen and GetInboxNumItems and GetInboxItem) then return {} end
  local want, out = (wantFn or CM.Wanted)(), {}
  local left = {}
  for id, n in pairs(want) do left[id] = n end
  for i = 1, GetInboxNumItems() or 0 do
    local cod = GetInboxHeaderInfo and select(6, GetInboxHeaderInfo(i)) or 0
    if (cod or 0) == 0 then
      for a = 1, (ATTACHMENTS_MAX_RECEIVE or 16) do
        local _, itemID, _, count = GetInboxItem(i, a)
        if itemID and (left[itemID] or 0) > 0 then
          out[#out + 1] = { mail = i, slot = a, itemID = itemID, count = count or 1 }
          left[itemID] = left[itemID] - (count or 1)
        end
      end
    end
  end
  return out
end
-- wantFn: what to take (default: crate items); asked again before every take, so it stops once you have enough
function CM.Take(wantFn)
  if cmTaking or not TakeInboxItem then return end
  local m = CM.Matches(wantFn)[1]
  if not m then CM.Refresh(); return end
  cmTaking = true
  TakeInboxItem(m.mail, m.slot)
  -- one at a time: the inbox changes after each take; carry on when it has
  C_Timer.After(0.6, function() cmTaking = false; CM.Take(wantFn) end)
end
function CM.Refresh()
  if not ns.Inventory.mailOpen then if mailBtn then mailBtn:Hide() end return end
  local n = #CM.Matches()
  if n == 0 then if mailBtn then mailBtn:Hide() end return end
  if not mailBtn then
    K = K or ns.UI.Kit
    mailBtn = K.Button(UIParent, 170, 28, "", 12)
    mailBtn:SetScript("OnClick", function() CM.Take() end) -- crate items
    mailBtn:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      GameTooltip:AddLine("Take crate items")
      GameTooltip:AddLine("Takes your Waylaid Crates and what fills them (the cheapest bundle for each crate, only as many as your bags are missing) out of the mail. Never anything with cash on delivery.", 1, 1, 1, true)
      for _, m in ipairs(CM.Matches()) do GameTooltip:AddLine("  " .. m.count .. "× " .. K.ItemName(m.itemID), 0.8, 0.8, 0.8) end
      GameTooltip:Show()
    end)
    mailBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
  end
  local anchor = _G.MailFrame or _G.InboxFrame
  -- on the mail window itself, so it closes with it (some ways of leaving the mailbox never say so)
  if anchor and mailBtn:GetParent() ~= anchor then mailBtn:SetParent(anchor); mailBtn:SetFrameStrata("HIGH") end
  mailBtn:ClearAllPoints()
  if anchor then mailBtn:SetPoint("TOPLEFT", anchor, "TOPRIGHT", 6, -60) else mailBtn:SetPoint("CENTER", UIParent, "CENTER", 0, 200) end
  mailBtn:SetLabel("|cffe2b54aTake crate items|r (" .. n .. ")")
  mailBtn:Show()
end
ns.RegisterEvent("MAIL_SHOW", function() C_Timer.After(0.7, CM.Refresh) end)
ns.RegisterEvent("MAIL_INBOX_UPDATE", function() if not cmTaking then C_Timer.After(0.3, CM.Refresh) end end)
ns.RegisterEvent("MAIL_CLOSED", function() if mailBtn then mailBtn:Hide() end; C_Timer.After(0.5, function() if mailBtn and not ns.Inventory.mailOpen then mailBtn:Hide() end end) end)

-- ---------------------------------------------------------------- bank: take crate items
-- At the bank, the same idea: "Take crate items" moves your Waylaid Crates and what fills them (cheapest bundle,
-- only what your bags are missing) from the bank to your bags.
local bankBtn, bankTaking = nil, false
function CM.BankWanted()
  local ok, crates = pcall(ns.Engine.Crates)
  local out = {}
  if not (ok and ns.Inventory.bankOpen) then return out end
  for _, c in ipairs(crates) do
    if (c.inBank or 0) > 0 then out[#out + 1] = { itemID = c.crateID, count = c.inBank } end
    local b = c.best
    if b and b.bank > 0 and b.need > b.bags then out[#out + 1] = { itemID = b.itemID, count = math.min(b.bank, b.need - b.bags) } end
  end
  return out
end
function CM.TakeBank()
  if bankTaking then return end
  local list = CM.BankWanted()
  if #list == 0 then CM.RefreshBank(); return end
  bankTaking = true
  local i = 0
  local function nextOne()
    i = i + 1
    local w = list[i]
    if not w then bankTaking = false; CM.RefreshBank(); return end
    ns.Inventory.TakeFromBank(w.itemID, w.count)
    C_Timer.After(0.4, nextOne) -- let the bags settle before the next item
  end
  nextOne()
end
function CM.RefreshBank()
  if not ns.Inventory.bankOpen then if bankBtn then bankBtn:Hide() end return end
  local list = CM.BankWanted()
  if #list == 0 then if bankBtn then bankBtn:Hide() end return end
  if not bankBtn then
    K = K or ns.UI.Kit
    bankBtn = K.Button(UIParent, 170, 28, "", 12)
    bankBtn:SetScript("OnClick", function() CM.TakeBank() end)
    bankBtn:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      GameTooltip:AddLine("Take crate items")
      GameTooltip:AddLine("Moves your Waylaid Crates and what fills them (the cheapest bundle, only as many as your bags are missing) from the bank to your bags.", 1, 1, 1, true)
      for _, w in ipairs(CM.BankWanted()) do GameTooltip:AddLine("  " .. w.count .. "× " .. K.ItemName(w.itemID), 0.8, 0.8, 0.8) end
      GameTooltip:Show()
    end)
    bankBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
  end
  local anchor = _G.BankFrame
  bankBtn:ClearAllPoints()
  if anchor then bankBtn:SetPoint("TOPLEFT", anchor, "TOPRIGHT", 6, -60) else bankBtn:SetPoint("CENTER", UIParent, "CENTER", 0, 200) end
  local n = 0
  for _, w in ipairs(list) do n = n + 1 end
  bankBtn:SetLabel("|cffe2b54aTake crate items|r (" .. n .. ")")
  bankBtn:Show()
end
ns.RegisterEvent("BANKFRAME_OPENED", function() C_Timer.After(0.5, CM.RefreshBank) end)
ns.RegisterEvent("BANKFRAME_CLOSED", function() if bankBtn then bankBtn:Hide() end end)
ns.RegisterEvent("BAG_UPDATE_DELAYED", function() if ns.Inventory.bankOpen and not bankTaking then CM.RefreshBank() end end)

-- ---------------------------------------------------------------- bag outlines
-- While the Making box is open, every bag slot that holds a mat for it gets an outline: green when you have
-- all you need of that mat, gold when you still need more. Works with any bag add-on that builds its slots
-- like the game's own (default bags, Bagnon, AdiBags, ArkInventory, ElvUI…) plus a few common ways other
-- add-ons keep the item on a slot (Baganator). Only looks: it never clicks or moves anything.
local BG = {}
ns.BagGlow = BG
local marks -- { [itemID] = "ready" | "need" } or nil
local glows = setmetatable({}, { __mode = "k" }) -- button -> its outline textures
local COLORS = { ready = { 0.35, 0.9, 0.45, 0.95 }, need = { 1, 0.78, 0.2, 0.95 } }

-- which item a slot button shows (nil if none), and whether it's a bag slot at all
local function ButtonItem(f)
  local info = rawget(f, "info")
  if type(info) == "table" and info.itemID then return info.itemID, true end -- Bagnon / BagBrother
  local bgr = rawget(f, "BGR")
  if type(bgr) == "table" and bgr.itemID then return bgr.itemID, true end -- Baganator
  local bag
  local okB, b = pcall(function() return f.GetBagID and f:GetBagID() end)
  if okB and type(b) == "number" then bag = b end
  if bag == nil and type(rawget(f, "bag")) == "number" then bag = rawget(f, "bag") end
  if bag == nil then
    local name = f.GetName and f:GetName()
    if name and name:match("^ContainerFrame%d+Item%d+$") then
      local p = f:GetParent()
      bag = p and p.GetID and p:GetID()
    end
  end
  if bag == nil then return nil end
  local slot = f.GetID and f:GetID()
  if not (slot and slot > 0) then return nil end
  local okI, id = pcall(C_Container.GetContainerItemID or function(bg, sl)
    local i = C_Container.GetContainerItemInfo(bg, sl); return i and i.itemID end, bag, slot)
  return okI and id or nil, true
end

local function Outline(f, color)
  local g = glows[f]
  if not g then
    g = {}
    for i = 1, 4 do g[i] = f:CreateTexture(nil, "OVERLAY", nil, 7) end
    g[1]:SetPoint("TOPLEFT", f, "TOPLEFT", -1, 1); g[1]:SetPoint("TOPRIGHT", f, "TOPRIGHT", 1, 1); g[1]:SetHeight(2)
    g[2]:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", -1, -1); g[2]:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", 1, -1); g[2]:SetHeight(2)
    g[3]:SetPoint("TOPLEFT", f, "TOPLEFT", -1, 1); g[3]:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", -1, -1); g[3]:SetWidth(2)
    g[4]:SetPoint("TOPRIGHT", f, "TOPRIGHT", 1, 1); g[4]:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", 1, -1); g[4]:SetWidth(2)
    glows[f] = g
  end
  for i = 1, 4 do
    if color then g[i]:SetColorTexture(unpack(color)); g[i]:Show() else g[i]:Hide() end
  end
  g.state = color and (color == COLORS.ready and "ready" or "need") or nil
end
-- which outline a button has now ("ready" / "need" / nil)
function BG.Outlined(f) local g = glows[f]; return g and g.state or nil end

-- some of the game's own frames answer with "secret" values (protected UI); testing one is an error, so each
-- frame is looked at inside pcall and anything secret or forbidden is skipped
local secret = issecretvalue or function() return false end
local function IsButton(f)
  if f.IsForbidden and f:IsForbidden() then return false end
  if not (f.IsObjectType and f.IsVisible) then return false end
  local b = f:IsObjectType("Button")
  return not secret(b) and b and true or false
end
local function SlotItem(f)
  if not IsButton(f) then return nil end
  local vis = f:IsVisible()
  if secret(vis) or not vis then return nil end
  local id = ButtonItem(f)
  if secret(id) then return nil end
  return id
end
local function IsSlot(f)
  if not IsButton(f) then return false end
  local _, slot = ButtonItem(f)
  return slot == true
end

-- The bag slots found so far. Finding them means looking at every frame of the interface (tens of thousands with
-- many add-ons), which used to happen every second and on every refresh of the box. Now that search runs in small
-- slices, a fraction of a millisecond per screen frame, and only the slots it found are checked for mats.
local slots = setmetatable({}, { __mode = "k" })
BG.SLICE = 250 -- frames looked at per screen frame
BG.REST = 2    -- seconds between two searches (a bag opened for the first time makes new slots)
local cursor, searching, restUntil = nil, false, 0
-- look at up to n more frames; true when the search has been through all of them
function BG.Search(n)
  if not EnumerateFrames then return true end
  if not searching then searching = true; cursor = EnumerateFrames() end
  local found = false
  while cursor and n > 0 do
    local f = cursor
    if not slots[f] then
      local ok, is = pcall(IsSlot, f)
      if ok and is then slots[f] = true; found = true end
    end
    cursor = EnumerateFrames(f)
    n = n - 1
  end
  if found then BG.Scan() end
  if not cursor then searching = false return true end
  return false
end

function BG.Scan()
  if InCombatLockdown() then return end
  local seen = {}
  if marks and next(marks) then
    for f in pairs(slots) do
      local ok, id = pcall(SlotItem, f)
      local state = ok and id and marks[id]
      if state then Outline(f, COLORS[state]); seen[f] = true end
    end
  end
  for f in pairs(glows) do if not seen[f] then Outline(f, nil) end end
end
-- the Making box tells us its mats; nil clears every outline
function BG.Set(m)
  marks = m
  BG.Scan()
end
BG.Marks = function() return marks end

-- bag windows open and close without telling anyone: check the known slots every second while there's something to
-- mark, and keep looking for new ones a slice at a time
local ticker = CreateFrame("Frame")
local acc = 0
ticker:SetScript("OnUpdate", function(_, elapsed)
  if not marks or InCombatLockdown() then return end
  if searching or GetTime() >= restUntil then
    if BG.Search(BG.SLICE) then restUntil = GetTime() + BG.REST end
  end
  acc = acc + elapsed
  if acc < 1 then return end
  acc = 0
  BG.Scan()
end)
