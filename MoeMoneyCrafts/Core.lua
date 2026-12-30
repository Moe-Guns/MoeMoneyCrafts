-- Moe Money Crafts — core: namespace, saved data, events, helpers.
local ADDON, ns = ...
ns.ADDON = ADDON
-- API aliases (Forever keeps the classic globals; C_Item is the fallback)
ns.GetItemInfo = GetItemInfo or (C_Item and C_Item.GetItemInfo)
-- this character's full name: on Forever UnitName("player") gives only the first part ("Moe"), while
-- GetUnitName gives the whole name ("Moe Blastin") — the one Syndicator and Journalator use
function ns.MyName()
  return (GetUnitName and GetUnitName("player")) or UnitName("player")
end
-- a craft / enchant button for a class with shapeshift forms (Druid forms, Shaman Ghost Wolf) runs
-- /cancelform first: crafting in a form doesn't work, and Forever doesn't drop the form for you
local FORMS = { DRUID = true, SHAMAN = true }
function ns.CraftSecure(b)
  local _, class = UnitClass("player")
  if FORMS[class] then b:SetAttribute("type", "macro"); b:SetAttribute("macrotext", "/cancelform")
  else b:SetAttribute("type", nil) end
end
ns.GetItemIcon = GetItemIcon or (C_Item and C_Item.GetItemIconByID)
ns.GetItemCount = GetItemCount or (C_Item and C_Item.GetItemCount)
ns.CALLER = "MoeMoneyCrafts"

ns.AH_CUT = 0.95          -- faction auction house keeps 5%
ns.TOP_N = 50             -- rows per list (scrolls)
ns.DEFAULT_BATCH = 1      -- every recipe starts at 1 (type or −/+ for more)
ns.STALE_SCAN_SECONDS = 24 * 3600

-- ---------------------------------------------------------------- helpers
-- big counts, short: 950 · 1.5K · 82K · 1.2M (K = thousand, M = million) — so "sold 82200 of 117570" fits
function ns.ShortNum(n)
  n = tonumber(n) or 0
  local a = math.abs(n)
  local function trim(x) return (string.format("%.1f", x):gsub("%.0$", "")) end
  if a >= 1000000 then return trim(n / 1000000) .. "M" end
  if a >= 10000 then return math.floor(n / 1000 + 0.5) .. "K" end
  if a >= 1000 then return trim(n / 1000) .. "K" end
  return tostring(math.floor(n + 0.5))
end

function ns.FormatMoney(copper, short)
  -- nil, NaN (0 ÷ 0) or ±infinity: nothing sensible to show
  if copper == nil or copper ~= copper or copper == math.huge or copper == -math.huge then return "—" end
  local neg = copper < 0
  copper = math.floor(math.abs(copper) + 0.5)
  local g = math.floor(copper / 10000)
  local s = math.floor((copper % 10000) / 100)
  local c = copper % 100
  local out
  if g > 0 then
    out = g .. "g"
    if s > 0 or (c > 0 and not short) then out = out .. string.format(" %02ds", s) end
    if c > 0 and not short then out = out .. string.format(" %02dc", c) end
  elseif s > 0 then
    out = s .. "s"
    if c > 0 then out = out .. string.format(" %02dc", c) end
  else
    out = c .. "c"
  end
  return (neg and "-" or "") .. out
end

function ns.FormatAgo(seconds)
  if not seconds then return "never" end
  if seconds < 90 then return "just now" end
  if seconds < 3600 then return math.floor(seconds / 60) .. "m ago" end
  if seconds < 86400 * 2 then return math.floor(seconds / 3600) .. "h ago" end
  return math.floor(seconds / 86400) .. "d ago"
end

-- the game hides some chat messages from add-ons ("secret" text): even looking inside one is an error. nil for those
function ns.Readable(msg)
  if type(msg) ~= "string" or (issecretvalue and issecretvalue(msg)) then return nil end
  return msg
end

function ns.Clamp(v, lo, hi) if v < lo then return lo elseif v > hi then return hi end return v end

-- run fn once, `delay` seconds after the last call (coalesces bursts)
function ns.Debounce(delay, fn)
  local pending = false
  local generation = 0
  return function()
    generation = generation + 1
    local mine = generation
    if pending then return end
    pending = true
    local function fire()
      if mine ~= generation then mine = generation; C_Timer.After(delay, fire); return end
      pending = false
      fn()
    end
    C_Timer.After(delay, fire)
  end
end

-- something in the add-on broke: say so once in chat (it used to show only with /mmc debug on, so a click that did
-- nothing left no trace), and keep the last 20 in the saved data for fixing later. quiet = saved, not said.
local reported, said = {}, 0
function ns.Report(where, err, quiet)
  err = tostring(err)
  local key = tostring(where) .. err
  if reported[key] then return end
  reported[key] = true
  ns.Debug("error", where, err)
  if ns.db then
    ns.db.errors = ns.db.errors or {}
    table.insert(ns.db.errors, 1, { at = time(), where = tostring(where), err = err })
    while #ns.db.errors > 20 do table.remove(ns.db.errors) end
  end
  if quiet or said >= 5 then return end
  said = said + 1
  ns.Print("|cffeb6161something went wrong|r (" .. tostring(where) .. "): " .. err .. "  |cff9a9da4— saved for fixing|r")
end

-- ---------------------------------------------------------------- callbacks
local listeners = {}
function ns.On(name, fn) listeners[name] = listeners[name] or {}; table.insert(listeners[name], fn) end
function ns.Fire(name, ...)
  for _, fn in ipairs(listeners[name] or {}) do
    local ok, err = pcall(fn, ...)
    if not ok then ns.Report(name, err) end
  end
end

function ns.Debug(...)
  if MoeMoneyCraftsDB and MoeMoneyCraftsDB.debug then
    print("|cffe2b54aMMC|r", ...)
  end
end

-- where a profit figure assumes you sell: "(AH)" or "(vendor)" — shown next to every profit
function ns.SrcTag(src)
  if src == "vendor" then return "|cffe2b54a(vendor)|r" end
  if src == "AH" or src == "sold" then return "|cff9a9da4(AH)|r" end
  return ""
end

-- "a Tanning Rack", "an Anvil"
function ns.A(word) return (word:find("^[AEIOUaeiou]") and "an " or "a ") .. word end

function ns.Print(msg) print("|cffe2b54aMoe Money Crafts:|r " .. tostring(msg)) end

-- ---------------------------------------------------------------- saved data
local function InitDB()
  MoeMoneyCraftsDB = MoeMoneyCraftsDB or {}
  local db = MoeMoneyCraftsDB
  db.version = 1
  db.minimap = db.minimap or { hide = false }
  db.window = db.window or {}
  db.characters = db.characters or {}   -- [guid] = { name, realm, known = {[skillLine] = {[spellID]=difficulty}}, scannedAt = {[skillLine]=skill} }
  db.trainer = db.trainer or {}         -- [skillLine] = { [spellID] = { cost = c, skill = n, seen = time } }
  db.history = db.history or {}         -- fallback price history [realmKey][itemID] = { [day] = {h=, l=} }
  db.lastData = db.lastData or {}       -- [realmKey] = time() of newest price data seen
  ns.db = db

  local guid = UnitGUID("player")
  ns.playerGUID = guid
  local ch = db.characters[guid] or {}
  -- full name as the game shows it ("Moe Savage"; UnitName gives only "Moe" on Forever)
  ch.name = ns.MyName()
  ch.realm = GetRealmName()
  ch.known = ch.known or {}
  ch.scannedAt = ch.scannedAt or {}
  db.characters[guid] = ch
  ns.char = ch
end

function ns.RealmKey()
  return (GetRealmName() or "?") .. "-" .. (UnitFactionGroup("player") or "?")
end

local frame = CreateFrame("Frame")
ns.eventFrame = frame
local handlers = {}
-- events the client doesn't have (Forever lacks some retail/classic ones) are skipped, not fatal
function ns.RegisterEvent(event, fn)
  if C_EventUtils and C_EventUtils.IsEventValid and not C_EventUtils.IsEventValid(event) then return false end
  if not handlers[event] then
    local ok = pcall(frame.RegisterEvent, frame, event)
    if not ok then return false end
    handlers[event] = {}
  end
  table.insert(handlers[event], fn)
  return true
end
frame:SetScript("OnEvent", function(_, event, ...)
  for _, fn in ipairs(handlers[event] or {}) do
    local ok, err = pcall(fn, event, ...)
    if not ok then ns.Report(event, err) end
  end
end)

ns.RegisterEvent("PLAYER_LOGIN", function()
  InitDB()
  ns.Fire("Init")
end)

-- text/window size for every MMC window (not tooltips): /mmc size [normal|large|xl]
ns.SIZES = { normal = 1.0, large = 1.15, xl = 1.3 }
ns.SIZE_ORDER = { "normal", "large", "xl" }
ns.SIZE_NAMES = { normal = "Normal", large = "Large", xl = "Extra large" }
function ns.Scale()
  return ns.SIZES[ns.db and ns.db.size or "normal"] or 1
end
function ns.SetSize(key)
  if not ns.SIZES[key] then -- cycle
    local cur = ns.db.size or "normal"
    for i, k in ipairs(ns.SIZE_ORDER) do if k == cur then key = ns.SIZE_ORDER[i % #ns.SIZE_ORDER + 1] end end
  end
  ns.db.size = key
  ns.Fire("SizeChanged")
  ns.Print("size: " .. ns.SIZE_NAMES[key])
end

SLASH_MOEMONEYCRAFTS1 = "/mmc"
SLASH_MOEMONEYCRAFTS2 = "/moemoney"
SlashCmdList.MOEMONEYCRAFTS = function(msg)
  msg = (msg or ""):lower()
  if msg == "debug" then
    ns.db.debug = not ns.db.debug
    ns.Print("debug " .. (ns.db.debug and "on" or "off"))
  elseif msg == "tooltip" then
    ns.Fire("TooltipToggle")
  elseif msg == "toasts" then
    ns.Fire("ToastToggle")
  elseif msg == "shrink" then
    ns.Fire("ShrinkToggle")
  elseif msg == "strip" then
    ns.Fire("StripToggle")
  elseif msg == "dock" then
    ns.Fire("DockToggle")
  elseif msg == "minimap" then
    ns.db.minimap.hide = not ns.db.minimap.hide
    ns.Fire("MinimapToggle")
  elseif msg == "welcome" or msg == "help" then
    ns.Fire("Welcome")
  elseif msg:match("^size") then
    local arg = msg:match("^size%s+(%S+)")
    if arg == "extra" or arg == "extralarge" or arg == "x" then arg = "xl" end
    ns.SetSize(arg)
  elseif msg:match("^interval") then
    local n = tonumber(msg:match("^interval%s+([%d%.]+)"))
    if n and n >= 1 then ns.char.enchInterval = math.floor(n * 60); ns.Print("Enchant ad every " .. n .. " min.")
    else ns.Print("Use /mmc interval 2 (minutes, 1 or more). Now: " .. math.floor(((ns.char.enchInterval or (ns.Enchant and ns.Enchant.INTERVAL) or 120)) / 60) .. " min.") end
  elseif msg == "history" or msg == "batches" then
    if ns.History then ns.History.Toggle() end
  elseif msg == "batch" or msg == "resume" then
    if ns.Tracker then ns.Tracker.Resume() end
  elseif msg == "cd" or msg == "cooldowns" then
    if ns.Cooldowns then ns.Cooldowns.Toggle() end
  elseif msg == "post" then
    if ns.Enchant then ns.Enchant.Post() end
  elseif msg == "shop" then
    if ns.Enchant then if ns.Enchant.open then ns.Enchant.Close() else ns.Enchant.Open() end end
  elseif msg == "guild" then
    ns.Fire("GuildPost")
  elseif msg == "guild edit" or msg == "guildedit" then
    ns.Fire("GuildEdit")
  elseif msg == "report" then
    ns.Fire("Report")
  elseif msg == "reset" then
    ns.db.window = {}
    ns.Fire("ResetWindow")
  else
    ns.Fire("Toggle")
  end
end
