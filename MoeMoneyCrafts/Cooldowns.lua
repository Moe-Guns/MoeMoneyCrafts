-- Moe Money Crafts — profession cooldowns (transmutes, Mooncloth, the Salt Shaker) on all your characters:
-- when each is ready again, what one use makes you, a note when one comes off cooldown, and + Batch.
local _, ns = ...
local CD = {}
ns.Cooldowns = CD

local function Now() return time() end
local function Chars()
  local out, realm = {}, GetRealmName and GetRealmName() or nil
  for guid, ch in pairs(ns.db and ns.db.characters or {}) do
    if not ch.realm or ch.realm == "" or not realm or ch.realm == realm then out[#out + 1] = { guid = guid, ch = ch } end
  end
  return out
end

-- the Salt Shaker counts as "known" for a leatherworker at 250+ who owns one (bags or bank)
function CD.SyncKnown()
  if not (ns.char and ns.char.known and ns.ItemCrafts) then return end
  local changed = false
  for spellID, ic in pairs(ns.ItemCrafts) do
    local set = ns.char.known[ic.line]
    if set then -- (only once that profession's window has been read)
      local ok = (ns.Professions.Skill(ic.line) or 0) >= ic.skill and (ns.Inventory.Have(ic.item) or 0) > 0
      if ok and set[spellID] == nil then set[spellID] = 3; changed = true
      elseif not ok and set[spellID] ~= nil then set[spellID] = nil; changed = true end
    end
  end
  if changed then ns.Fire("DataChanged", "recipes") end
end

-- after a cooldown craft: when it's ready again (the game's own number replaces this as soon as it's readable)
function CD.Crafted(spellID)
  local h = ns.CooldownCrafts and ns.CooldownCrafts[spellID]
  if not (h and ns.char) then return end
  ns.char.cd = ns.char.cd or {}
  ns.char.cd[spellID] = Now() + h * 3600
  C_Timer.After(2, function() if ns.Tracker and ns.Tracker.CooldownLeft then ns.Tracker.CooldownLeft(spellID) end end)
end

-- read every cooldown craft this character knows from the game (profession window open, spell / item cooldowns),
-- so the time left is known — and remembered for when the window is closed
function CD.ScanMine()
  if not (ns.char and ns.char.known and ns.Tracker and ns.Tracker.CooldownLeft) then return end
  for spellID in pairs(ns.CooldownCrafts or {}) do
    local d = ns.RecipeData[spellID]
    local set = d and ns.char.known[d.skillLine]
    if set and set[spellID] ~= nil then pcall(ns.Tracker.CooldownLeft, spellID) end
  end
end
function CD.ReadyCount()
  local n = 0
  for _, r in ipairs(CD.List()) do if not r.left then n = n + 1 end end
  return n
end

-- every cooldown craft each of your characters knows: { name, guid, mine, spellID, line, left (nil = ready) }
function CD.List()
  local out = {}
  for _, c in ipairs(Chars()) do
    local mine = c.guid == ns.playerGUID
    for spellID in pairs(ns.CooldownCrafts or {}) do
      local d = ns.RecipeData[spellID]
      local set = d and c.ch.known and c.ch.known[d.skillLine]
      if set and set[spellID] ~= nil then
        local left
        if mine and ns.Tracker and ns.Tracker.CooldownLeft then left = ns.Tracker.CooldownLeft(spellID)
        else
          local e = c.ch.cd and c.ch.cd[spellID]
          left = e and e > Now() and (e - Now()) or nil
        end
        out[#out + 1] = { name = c.ch.name or "?", guid = c.guid, mine = mine, spellID = spellID, line = d.skillLine, left = left }
      end
    end
  end
  table.sort(out, function(a, b)
    if (a.left == nil) ~= (b.left == nil) then return a.left == nil end -- ready first
    if (a.left or 0) ~= (b.left or 0) then return (a.left or 0) < (b.left or 0) end
    return a.name < b.name
  end)
  return out
end

local function CraftName(spellID)
  if spellID == 19566 then return "Salt Shaker" end
  local n = GetSpellInfo and GetSpellInfo(spellID) or (C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(spellID))
  return n or ns.Engine.RecipeName({ spellID = spellID }) or "?"
end
CD.CraftName = CraftName

-- ---------------------------------------------------------------- "it's ready again" notes
local told = {}
local function CheckReady(login)
  if not ns.char then return end
  local ready = {}
  for _, r in ipairs(CD.List()) do
    if not r.left then
      local key = r.guid .. ":" .. r.spellID
      if not told[key] then
        told[key] = true
        ready[#ready + 1] = r
      end
    else
      told[r.guid .. ":" .. r.spellID] = nil
    end
  end
  if #ready == 0 then return end
  local bits = {}
  for _, r in ipairs(ready) do bits[#bits + 1] = CraftName(r.spellID) .. (r.mine and "" or (" (" .. r.name .. ")")) end
  ns.Print("|cff66d17aCooldown ready:|r " .. table.concat(bits, ", ") .. "  |cff9a9da4— /mmc cd|r")
  if ns.Toasts and ns.Toasts.Show then
    pcall(ns.Toasts.Show, 134939, login and "Cooldowns ready" or "Cooldown ready", table.concat(bits, ", "))
  end
  if ns.UI and ns.UI.RefreshCooldownButton then pcall(ns.UI.RefreshCooldownButton) end
end

ns.RegisterEvent("UNIT_SPELLCAST_SUCCEEDED", function(_, unit, _, spellID)
  if unit == "player" and ns.CooldownCrafts and ns.CooldownCrafts[spellID] then CD.Crafted(spellID); if CD.Refresh then CD.Refresh() end end
end)
local syncSoon = ns.Debounce(1, function() CD.SyncKnown() end)
ns.RegisterEvent("BAG_UPDATE_DELAYED", function() syncSoon() end)
ns.On("DataChanged", function(what) if what == "recipes" then syncSoon() end end)
-- the game tells us about cooldowns when the profession window is up, and when a spell / item cooldown changes
local scanSoon = ns.Debounce(1, function() CD.ScanMine(); if CD.Refresh then CD.Refresh() end; if ns.UI and ns.UI.RefreshCooldownButton then pcall(ns.UI.RefreshCooldownButton) end end)
for _, ev in ipairs({ "TRADE_SKILL_SHOW", "TRADE_SKILL_LIST_UPDATE", "SPELL_UPDATE_COOLDOWN", "BAG_UPDATE_COOLDOWN" }) do
  ns.RegisterEvent(ev, function() scanSoon() end)
end
ns.On("Init", function()
  C_Timer.After(5, function()
    CD.SyncKnown()
    CD.ScanMine()
    -- what came off cooldown while you were away (on any character): once, in chat
    pcall(CheckReady, true)
    if C_Timer.NewTicker then C_Timer.NewTicker(30, function()
      pcall(CheckReady, false); if CD.Refresh then CD.Refresh() end
      if ns.UI and ns.UI.RefreshCooldownButton then pcall(ns.UI.RefreshCooldownButton) end
    end) end
  end)
end)

-- another character's batch (saved with that character; it's waiting there when you log in to them)
function CD.QueuedFor(guid, spellID)
  local ch = ns.db and ns.db.characters and ns.db.characters[guid]
  for i, e in ipairs(ch and ch.batch or {}) do if e.spellID == spellID then return i end end
end
function CD.QueueFor(guid, line, spellID)
  local ch = ns.db and ns.db.characters and ns.db.characters[guid]
  if not ch then return end
  local i = CD.QueuedFor(guid, spellID)
  if i then
    table.remove(ch.batch, i)
    if #ch.batch == 0 then ch.batch = nil end
  else
    ch.batch = ch.batch or {}
    ch.batch[#ch.batch + 1] = { line = line, spellID = spellID, qty = 1, made = 0 }
    ns.Print(CraftName(spellID) .. " added to " .. (ch.name or "that character") .. "'s batch — it's there when you log in.")
  end
end

-- ---------------------------------------------------------------- the Cooldowns window
local win
local ROWS, ROW_H, W = 14, 30, 600
local function Build()
  local K = ns.UI.Kit
  local C = K.C
  win = CreateFrame("Frame", "MoeMoneyCraftsCooldowns", UIParent, "BackdropTemplate")
  win:SetSize(W, 90 + ROWS * ROW_H)
  win:SetScale(ns.Scale())
  win:SetFrameStrata("HIGH")
  win:SetClampedToScreen(true)
  win:SetMovable(true); win:EnableMouse(true); win:RegisterForDrag("LeftButton")
  win:SetScript("OnDragStart", win.StartMoving)
  win:SetScript("OnDragStop", win.StopMovingOrSizing)
  K.Paint(win, C.bg, C.border)
  win:SetPoint("CENTER", UIParent, "CENTER", 100, 60)
  tinsert(UISpecialFrames, "MoeMoneyCraftsCooldowns")
  local title = K.Text(win, 17, C.accent)
  title:SetPoint("TOPLEFT", 16, -14); title:SetText("Cooldowns")
  local close = K.Button(win, 26, 26, "×", 16)
  close:SetPoint("TOPRIGHT", -10, -10)
  close:SetScript("OnClick", function() win:Hide() end)
  win.sub = K.Text(win, 12, C.dim)
  win.sub:SetPoint("TOPLEFT", 16, -36); win.sub:SetPoint("RIGHT", -16, 0); win.sub:SetWordWrap(true)
  win.sub:SetText("Transmutes, Mooncloth and the Salt Shaker on all your characters: when each is ready, and what one use makes now.")
  win.rows = {}
  for i = 1, ROWS do
    local r = CreateFrame("Frame", nil, win, "BackdropTemplate")
    r:SetSize(W - 32, ROW_H - 4)
    r:SetPoint("TOPLEFT", 16, -64 - (i - 1) * ROW_H)
    K.Paint(r, C.row, C.border)
    r.icon = r:CreateTexture(nil, "ARTWORK"); r.icon:SetSize(20, 20); r.icon:SetPoint("LEFT", 4, 0)
    r.name = K.Text(r, 12, C.text); r.name:SetPoint("LEFT", r.icon, "RIGHT", 6, 0); r.name:SetWidth(220)
    r.who = K.Text(r, 12, C.dim); r.who:SetPoint("LEFT", r.name, "RIGHT", 4, 0); r.who:SetWidth(80)
    r.state = K.Text(r, 12, C.text, "RIGHT"); r.state:SetPoint("LEFT", r.who, "RIGHT", 4, 0); r.state:SetWidth(60)
    r.pft = K.Text(r, 12, C.text, "RIGHT"); r.pft:SetPoint("LEFT", r.state, "RIGHT", 4, 0); r.pft:SetWidth(60)
    r.add = K.Button(r, 52, 22, "+ Batch", 11)
    r.add:SetPoint("RIGHT", -3, 0)
    r.add:SetScript("OnClick", function(self)
      local d = self.data
      if not d then return end
      if d.mine then ns.Tracker.ToggleBatch(d.line, d.spellID, 1)
      else CD.QueueFor(d.guid, d.line, d.spellID) end
      CD.Refresh()
    end)
    r:EnableMouse(true)
    r:SetScript("OnEnter", function(self)
      local d = self.data
      if not d then return end
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      GameTooltip:AddLine(CraftName(d.spellID))
      GameTooltip:AddLine(d.name .. (d.left and (" — ready in " .. ns.Tracker.CDText(d.left)) or " — ready now"), 1, 1, 1)
      if d.row and d.row.profit then
        GameTooltip:AddDoubleLine("Sells for (after cut)", ns.FormatMoney(d.row.value or 0, true), 1, 1, 1, 1, 1, 1)
        GameTooltip:AddDoubleLine("Mats", "-" .. ns.FormatMoney(d.row.cost or 0, true), 1, 1, 1, 0.92, 0.38, 0.38)
        GameTooltip:AddDoubleLine("One use makes", (d.row.profit >= 0 and "+" or "-") .. ns.FormatMoney(math.abs(d.row.profit), true), 1, 1, 1, d.row.profit >= 0 and 0.4 or 0.92, d.row.profit >= 0 and 0.82 or 0.38, 0.4)
        local h = ns.CooldownCrafts[d.spellID]
        if h and h >= 1 then GameTooltip:AddLine(string.format("≈ %s a day (once every %d h)", ns.FormatMoney(math.max(0, d.row.profit) * 24 / h, true), h), 0.6, 0.6, 0.6) end
      end
      if not d.mine then GameTooltip:AddLine("On another character: + Batch puts it in " .. d.name .. "'s batch, ready when you log in to " .. d.name .. ".", 0.6, 0.6, 0.6, true) end
      GameTooltip:Show()
    end)
    r:SetScript("OnLeave", function() GameTooltip:Hide() end)
    r:Hide()
    win.rows[i] = r
  end
  win.empty = K.Text(win, 13, C.dim)
  win.empty:SetPoint("TOP", 0, -120)
  win:SetScript("OnShow", function() CD.Refresh() end)
  win:Hide()
end

function CD.Refresh()
  if not (win and win:IsShown()) then return end
  local list = CD.List()
  for i, r in ipairs(win.rows) do
    local d = list[i]
    r.data = d
    if d then
      local ok, row = pcall(ns.Engine.Row, d.line, d.spellID, ns.Professions.Skill(d.line) or 0)
      d.row = ok and row or nil
      r.icon:SetTexture(d.row and ns.Engine.RecipeIcon(d.row) or 134939)
      r.name:SetText(CraftName(d.spellID))
      r.who:SetText(d.name)
      r.state:SetText(d.left and ("|cff9a9da4" .. ns.Tracker.CDText(d.left) .. "|r") or "|cff66d17aReady|r")
      local p = d.row and d.row.profit
      r.pft:SetText(p and ((p >= 0 and "|cff66d17a+" or "|cffeb6161-") .. ns.FormatMoney(math.abs(p), true) .. "|r") or "|cff9a9da4?|r")
      -- + Batch only once it's ready: this character's own batch, or the other character's saved batch
      local canAdd = not d.left and (d.mine and ns.Tracker.CanBatch(d.row or {}) or (not d.mine and ns.RecipeData[d.spellID] ~= nil))
      r.add:SetShown(canAdd and true or false)
      if canAdd then
        local inb = d.mine and ns.Tracker.InBatch(d.spellID) or (not d.mine and CD.QueuedFor(d.guid, d.spellID))
        r.add:SetLabel(inb and "|cff66d17aIn|r" or "+ Batch")
      end
      r:Show()
    else
      r:Hide()
    end
  end
  win.empty:SetText(#list == 0 and "None of your characters knows a cooldown craft yet\n(open their profession windows once)." or "")
  local ready, nextUp = 0, nil
  for _, d in ipairs(list) do if not d.left then ready = ready + 1 elseif not nextUp or d.left < nextUp.left then nextUp = d end end
  win.sub:SetText((ready > 0 and ("|cff66d17a" .. ready .. " ready now.|r  ") or "Nothing ready right now.  ")
    .. (nextUp and ("Next: " .. CraftName(nextUp.spellID) .. (nextUp.mine and "" or (" (" .. nextUp.name .. ")")) .. " in " .. ns.Tracker.CDText(nextUp.left) .. ".") or "")
    .. "\n|cff9a9da4Open a character's profession window once so its cooldowns are read.|r")
end

function CD.Toggle()
  if not win then Build() end
  if win:IsShown() then win:Hide() else win:Show(); CD.Refresh() end
end
