-- Moe Money Crafts — Enchanting Shop: sell enchants to players (fees + tips) and get skill-ups paid
-- for with other people's mats. Plan: ENCHANTING-PLAN.md.
--
--   X.Offers()            every enchant this character knows, priced, counted, with its shop mode
--   X.BuildAd()           the Trade/General line: only the enchants you starred, <= 255 characters
--   X.Reply(text)         whisper replies ("enchant boots", "!ench", ...) — list of messages or nil
--   X.Post()              post the ad now (must come from a click / key press — the game requires it)
--   X.Open() / X.Close()  the shop: whisper replies + the shop box only work while it's open
-- Customer messages follow one shape: here's what I have › here's what you want › here's how we do it.
local _, ns = ...
local X = {}
ns.Enchant = X

X.LINE = 333
X.MAXLEN = 255
X.INTERVAL = 120        -- seconds between ads (default 2 min; /mmc interval N sets ns.char.enchInterval)
X.MARKUP = 1.10         -- my mats: replacement cost on the AH + 10%
X.REPLY_COOLDOWN = 120  -- same person, same question: once per 2 minutes
X.BRACKETS = {          -- work fee by the enchant's own skill level (who it's for)
  { 1, 74, 500 },       --  5s  (their mats: free, tips appreciated)
  { 75, 149, 2000 },    -- 20s
  { 150, 224, 6000 },   -- 60s
  { 225, 999, 10000 },  --  1g
}
X.HIGHLIGHTS = 3
-- chat abbreviations (the ad has 255 characters)
X.ABBR = { Stamina = "Stam", Intellect = "Int", Agility = "Agi", Strength = "Str", Spirit = "Spi",
  Resistance = "Resist", Deflection = "Deflect", Defense = "Def", Health = "HP", Absorption = "Absorb" }

-- slot words customers use › our slot
local SLOT_WORDS = {
  bracer = "Bracer", bracers = "Bracer", wrist = "Bracer", wrists = "Bracer",
  boots = "Boots", boot = "Boots", feet = "Boots",
  chest = "Chest", robe = "Chest",
  cloak = "Cloak", cape = "Cloak", back = "Cloak",
  gloves = "Gloves", glove = "Gloves", hands = "Gloves", hand = "Gloves",
  shield = "Shield",
  weapon = "Weapon", wep = "Weapon", sword = "Weapon", mace = "Weapon", dagger = "Weapon", axe = "Weapon",
  ["2h"] = "2H Weapon", ["2-hand"] = "2H Weapon", ["two-hand"] = "2H Weapon", staff = "2H Weapon",
  ["off-hand"] = "Off-Hand", offhand = "Off-Hand", oh = "Off-Hand",
  necklace = "Necklace", neck = "Necklace", amulet = "Necklace",
  -- slots enchanting doesn't cover (so "enchant helm" gets "nothing for helm", not the generic help)
  helm = "Helm", head = "Helm", hat = "Helm", legs = "Legs", pants = "Legs", leggings = "Legs",
  shoulder = "Shoulders", shoulders = "Shoulders", ring = "Ring", rings = "Ring", belt = "Belt", waist = "Belt",
  trinket = "Trinket",
}
local SLOT_ORDER = { "Weapon", "2H Weapon", "Chest", "Bracer", "Cloak", "Boots", "Gloves", "Shield", "Off-Hand", "Necklace" }
local MAIN_STATS = { Agility = true, Strength = true, Intellect = true, Stamina = true }
local RANKS = { Inferior = 1, Minor = 2, Lesser = 3, Greater = 5, Superior = 6, Major = 7, Excellent = 6, Mighty = 7 }

-- ---------------------------------------------------------------- reading the enchants
local nameOf -- [spellID] = "Enchant Boots - Minor Agility"
local function SpellName(spellID)
  if not nameOf then
    nameOf = {}
    for name, id in pairs(ns.RecipeNames and ns.RecipeNames[X.LINE] or {}) do nameOf[id] = name end
  end
  local n = GetSpellInfo and GetSpellInfo(spellID)
  if not n and C_Spell and C_Spell.GetSpellName then n = C_Spell.GetSpellName(spellID) end
  return n or nameOf[spellID]
end

local requested = {} -- spells whose text we asked the game for (once per session each)
local function RequestSpell(spellID)
  if requested[spellID] ~= nil or not (C_Spell and C_Spell.RequestLoadSpellData) then return end
  requested[spellID] = true
  pcall(C_Spell.RequestLoadSpellData, spellID)
end
-- the game's own text for what an enchant does ("Permanently enchant bracers to increase Stamina by 3.")
function X.Description(spellID)
  local d
  if C_Spell and C_Spell.GetSpellDescription then d = C_Spell.GetSpellDescription(spellID)
  elseif GetSpellDescription then d = GetSpellDescription(spellID) end
  if type(d) == "string" and d ~= "" then return d end
  -- not loaded yet: ask for it (once), it shows next hover
  RequestSpell(spellID)
  return nil
end

-- "+3" from the spell's own description ("…increase Agility by 3."), when the game has it loaded
-- Remembered once seen (ns.db.enchAmount), so the ad never falls back to "Minor"/"Lesser" just
-- because the game hasn't loaded a spell's text yet this session.
local function Amount(spellID)
  local d
  if C_Spell and C_Spell.GetSpellDescription then d = C_Spell.GetSpellDescription(spellID)
  elseif GetSpellDescription then d = GetSpellDescription(spellID) end
  local n = type(d) == "string" and tonumber(d:match("by (%d+)")) or nil
  local cache = ns.db and ns.db.enchAmount
  if n then
    if ns.db then ns.db.enchAmount = ns.db.enchAmount or {}; ns.db.enchAmount[spellID] = n end
    return n
  end
  RequestSpell(spellID)
  return cache and cache[spellID]
end

-- ask the game for every known enchant's text up front, so names read "+3 Stam" from the start
function X.Preload()
  local set = ns.char and ns.char.known[X.LINE]
  if not (set and C_Spell and C_Spell.RequestLoadSpellData) then return end
  for spellID in pairs(set) do RequestSpell(spellID) end
end
ns.On("Init", function() X.Preload() end)
-- The game sends this for EVERY spell it loads (opening a profession window loads hundreds) —
-- only react to the ones we asked for, and at most one refresh per second. (Reacting to all of them
-- made the window rebuild hundreds of times in a row: the freeze on opening Enchanting, 2026-11-16.)
local spellsArrived = ns.Debounce(1.0, function() ns.Fire("EnchantChanged") end)
ns.RegisterEvent("SPELL_DATA_LOAD_RESULT", function(_, spellID)
  if spellID and requested[spellID] then requested[spellID] = false; spellsArrived() end
end)

-- { slot = "Boots", effect = "Minor Agility", stat = "Agility", rank = 2, short = "Boots +3 Agility" }
function X.Parse(spellID)
  local name = SpellName(spellID)
  if not name then return nil end
  local slot, effect = name:match("^Enchant ([%w%- ]+) %- (.+)$")
  if not slot then return nil end
  local first, rest = effect:match("^(%S+) (.+)$")
  local rank, stat = 4, effect
  if first and RANKS[first] then rank, stat = RANKS[first], rest end
  local amt = Amount(spellID)
  local short = slot .. (amt and (" +" .. amt .. " " .. stat) or (" - " .. effect))
  local abbr = stat
  for long, ab in pairs(X.ABBR) do abbr = abbr:gsub(long, ab) end
  local what = amt and ("+" .. amt .. " " .. abbr) or (effect:gsub(stat:gsub("%p", "%%%0"), abbr))
  return { slot = slot, effect = effect, stat = stat, rank = rank, amount = amt, short = short, what = what, name = name }
end

function X.Bracket(skill)
  for i, b in ipairs(X.BRACKETS) do if skill >= b[1] and skill <= b[2] then return i end end
  return #X.BRACKETS
end

local function Settings()
  local c = ns.char
  c.enchShop = c.enchShop or {}   -- [spellID] = { mode = "free"|"theirs"|"paid"|"off", star = true, fee = copper }
  c.enchFees = c.enchFees or {}   -- [bracket] = copper
  return c
end

function X.Fee(bracket) return Settings().enchFees[bracket] or X.BRACKETS[bracket][3] end
function X.SetFee(bracket, copper) Settings().enchFees[bracket] = copper; ns.Fire("EnchantChanged") end

-- "1g 20s" / "25s" / "50c" / "25" (= silver) / "0" -> copper; nil if unreadable
function X.ParseMoney(text)
  if type(text) ~= "string" then return nil end
  local t = text:lower():gsub("%s+", "")
  if t == "" then return nil end
  if t:match("^%d+$") then return tonumber(t) * 100 end
  local total, any = 0, false
  for n, unit in t:gmatch("(%d+)([gsc])") do
    any = true
    total = total + tonumber(n) * (unit == "g" and 10000 or (unit == "s" and 100 or 1))
  end
  if not any or t:gsub("%d+[gsc]", "") ~= "" then return nil end
  return total
end

-- clean numbers: whole silver under 1g, nearest 5s from 1g up
function X.Round(c)
  if c <= 0 then return 0 end
  if c < 10000 then return math.max(100, math.floor(c / 100 + 0.5) * 100) end
  return math.floor(c / 500 + 0.5) * 500
end

-- how many this character can do right now from bags + bank (never other characters)
local function OnHand(reagents)
  local n, bagsOnly = math.huge, math.huge
  for _, r in ipairs(reagents or {}) do
    local have = ns.Inventory.Have(r.itemID)
    local bags = ns.GetItemCount(r.itemID) or 0
    n = math.min(n, math.floor(have / r.quantity))
    bagsOnly = math.min(bagsOnly, math.floor(bags / r.quantity))
  end
  if n == math.huge then n, bagsOnly = 0, 0 end
  return n, n > bagsOnly
end

-- the default mode when you haven't picked one: Free while it still gives you a skill-up, else Paid
local function DefaultMode(o)
  if o.chance and o.chance > 0 then return "free" end
  return "paid"
end

--[[ X.Offers() -> list of offers, best first. Each:
  spellID, slot, stat, short, skill, bracket, chance, color, mats (reagents), matsCost
  have (×N on hand), inBank, mode (picked), offer (what's actually advertised now):
    "free"   free with my mats          "theirs" free with your mats
    "paid"   my mats + fee, or their mats + fee      "paidTheirs" their mats + fee only (I'm out)
  fee, priceTheirs, priceMine, star, highlight, saves (what a skill point would cost you) ]]
function X.Offers()
  local out = {}
  if not ns.char then return out end
  local set = ns.char.known[X.LINE]
  if not set then return out end
  local skill = ns.Professions.Skill(X.LINE) or 0
  local cfg = Settings()
  for spellID in pairs(set) do
    local data = ns.RecipeData[spellID]
    local p = data and data.output == false and X.Parse(spellID)
    if p then
      local row = ns.Engine.Row(X.LINE, spellID, skill)
      local learn = ns.Engine.RecipeMinSkill(X.LINE, spellID)
      local o = { spellID = spellID, slot = p.slot, stat = p.stat, rank = p.rank, short = p.short, effect = p.effect, what = p.what,
        skill = learn, bracket = X.Bracket(learn), chance = row.chance, color = row.color,
        mats = data.reagents, matsCost = row.cost }
      o.have, o.inBank = OnHand(data.reagents)
      local s = cfg.enchShop[spellID] or {}
      o.mode, o.star = s.mode or DefaultMode(o), s.star or false
      local fee = s.fee or X.Fee(o.bracket)
      o.fee = fee
      if o.mode == "free" then o.offer = o.have > 0 and "free" or "theirs"
      elseif o.mode == "theirs" then o.offer = "theirs"
      elseif o.mode == "paid" then o.offer = (o.have > 0 and o.matsCost) and "paid" or "paidTheirs"
      else o.offer = nil end
      o.priceTheirs = (o.offer == "free" or o.offer == "theirs") and 0 or fee
      if o.offer == "paid" then o.priceMine = X.Round(o.matsCost * X.MARKUP + fee) end
      o.saves = (o.chance and o.chance > 0 and o.matsCost) and (o.matsCost / o.chance) or nil
      out[#out + 1] = o
    end
  end
  -- what goes in the ad is YOUR choice: starred = in the ad (o.highlight). The score below only
  -- feeds Suggest: your best rank of each stat on each slot; weapon > main stats > the rest.
  for _, o in ipairs(out) do o.highlight = o.star and o.offer ~= nil or false end
  local best = {}
  for _, o in ipairs(out) do
    local k = o.slot .. "|" .. o.stat
    if o.offer and (not best[k] or o.skill > best[k].skill) then best[k] = o end
  end
  local cands = {}
  for _, o in pairs(best) do
    o.score = ((o.slot == "Weapon" or o.slot == "2H Weapon") and 300 or (MAIN_STATS[o.stat] and 200 or 100)) + o.skill / 10
    cands[#cands + 1] = o
  end
  table.sort(cands, function(a, b) return a.score > b.score end)
  for i, o in ipairs(cands) do o.pick = i end -- Suggest's order
  -- list order: hardest first, so the ones worth choosing are on top (2026-11-16):
  -- orange (and red) › yellow › green › grey; within a color by slot (weapons first), then highest skill first
  local slotIdx = {}
  for i, s in ipairs(SLOT_ORDER) do slotIdx[s] = i end
  local E = ns.Engine
  local COLOR_RANK = { [E.RED] = 0, [E.ORANGE] = 0, [E.YELLOW] = 1, [E.GREEN] = 2, [E.GREY] = 3 }
  table.sort(out, function(a, b)
    local ca, cb = COLOR_RANK[a.color] or 4, COLOR_RANK[b.color] or 4
    if ca ~= cb then return ca < cb end
    local sa, sb = slotIdx[a.slot] or 99, slotIdx[b.slot] or 99
    if sa ~= sb then return sa < sb end
    if a.skill ~= b.skill then return a.skill > b.skill end
    return a.spellID < b.spellID
  end)
  return out
end

function X.SetMode(spellID, mode)
  local s = Settings().enchShop
  s[spellID] = s[spellID] or {}
  s[spellID].mode = mode
  ns.Fire("EnchantChanged")
end
function X.CycleMode(spellID, current)
  local nxt = ({ free = "theirs", theirs = "paid", paid = "off", off = "free" })[current] or "free"
  X.SetMode(spellID, nxt)
end
function X.ToggleStar(spellID)
  local s = Settings().enchShop
  s[spellID] = s[spellID] or {}
  s[spellID].star = not s[spellID].star or nil
  ns.Fire("EnchantChanged")
end
function X.SetEnchantFee(spellID, copper)
  local s = Settings().enchShop
  s[spellID] = s[spellID] or {}
  s[spellID].fee = copper
  ns.Fire("EnchantChanged")
end
-- Suggest: Free while it still gives a skill-up, Paid when it doesn't (or it's a highlight), Off when
-- its mats can't be priced at all (can't buy them, can't quote them)
-- and stars the best ones for the ad (your best rank of each stat on each slot, weapon > main stats),
-- as many as fit in one ad. You can change any of it after.
function X.Suggest()
  local s = Settings().enchShop
  for _, o in ipairs(X.Offers()) do
    local mode = (not o.matsCost) and "off" or ((o.chance and o.chance > 0) and "free" or "paid")
    s[o.spellID] = { mode = mode, fee = s[o.spellID] and s[o.spellID].fee }
  end
  local picks = {}
  for _, o in ipairs(X.Offers()) do if o.pick and o.offer then picks[#picks + 1] = o end end
  table.sort(picks, function(a, b) return a.pick < b.pick end)
  for _, o in ipairs(picks) do
    s[o.spellID].star = true
    local _, shown, total = X.BuildAd()
    if shown < total then s[o.spellID].star = nil; break end -- the ad is full
  end
  ns.Fire("EnchantChanged")
end

-- ---------------------------------------------------------------- the ad
local function M(c) return ns.FormatMoney(c, true) end
local function Fit(parts, max)
  local s = table.concat(parts, " · ")
  return #s <= max, s
end

-- The ad: categories instead of "FREE" after every item, enchants grouped by slot, best first.
--   {star} ENCHANTING {star} FREE (tips appreciated): Bracer +3 Stam/+3 Deflect, Chest +3 Stam/+2 Int
--   {diamond} PAID: Bracer +2 Stam ► Whisper !ench for my full list, or !ench + a slot (!ench boots) for a quote
-- Raid icons ({star}) and ► show in General; colors don't (the server rejects them).
X.AD_TAIL = "Whisper !ench for my full list, or !ench + a slot (!ench boots) for a quote"
local function Group(list)
  -- "Bracer +3 Stam/+3 Deflect, Chest +3 Stam" — slots in order of their best enchant
  local bySlot, order = {}, {}
  for _, o in ipairs(list) do
    if not bySlot[o.slot] then bySlot[o.slot] = {}; order[#order + 1] = o.slot end
    table.insert(bySlot[o.slot], o)
  end
  local out = {}
  for _, slot in ipairs(order) do
    local w = {}
    for _, o in ipairs(bySlot[slot]) do w[#w + 1] = o.what end
    out[#out + 1] = slot .. " " .. table.concat(w, "/")
  end
  return table.concat(out, ", ")
end

function X.BuildAd(offers)
  offers = offers or X.Offers()
  local cats = { free = {}, theirs = {}, paid = {} }
  for _, o in ipairs(offers) do
    if not o.star then -- only the enchants you starred go in the ad
    elseif o.offer == "free" then table.insert(cats.free, o)
    elseif o.offer == "theirs" then table.insert(cats.theirs, o)
    elseif o.offer then table.insert(cats.paid, o) end
  end
  local total = #cats.free + #cats.theirs + #cats.paid
  if total == 0 then return nil, 0, 0 end
  local function Build(nf, nt, np)
    -- raid icons show in General (tested 2026-11-16); ► • « » show too, ★ doesn't (draws a box)
    -- your clickable [Enchanting] link (people can browse every enchant you know), saved the last
    -- time your Enchanting window was open; plain ENCHANTING until then
    local head = ns.char and ns.char.enchLink
    local parts = { head and ("{star} " .. head .. " {star}") or "{star} ENCHANTING {star}" }
    local function Take(l, n) local t = {} for i = 1, n do t[i] = l[i] end return t end
    if nf > 0 then parts[#parts + 1] = "FREE (tips appreciated): " .. Group(Take(cats.free, nf)) end
    if nt > 0 then parts[#parts + 1] = "{circle} FREE w/ your mats: " .. Group(Take(cats.theirs, nt)) end
    if np > 0 then parts[#parts + 1] = "{diamond} PAID: " .. Group(Take(cats.paid, np)) end
    parts[#parts + 1] = "► " .. X.AD_TAIL
    local s = table.concat(parts, " ")
    return #s <= X.MAXLEN, s
  end
  -- trim from the least important end until it fits
  local nf, nt, np = #cats.free, #cats.theirs, #cats.paid
  while true do
    local ok, s = Build(nf, nt, np)
    if ok then return s, nf + nt + np, total end
    if np > 1 then np = np - 1
    elseif nt > 1 then nt = nt - 1
    elseif nf > 1 then nf = nf - 1
    elseif np > 0 then np = 0
    elseif nt > 0 then nt = 0
    else return s:sub(1, X.MAXLEN), 0, total end
  end
end

-- ---------------------------------------------------------------- whisper replies
local function Split(intro, items, outro, max)
  -- pack "intro item, item, … outro" into as few <= max messages as possible
  local msgs, cur = {}, intro
  for i, it in ipairs(items) do
    local add = (cur == intro and (intro == "" and "" or " ") or " · ") .. it
    if #cur + #add + (i == #items and #outro + 1 or 0) > max and cur ~= intro then
      msgs[#msgs + 1] = cur
      cur = it
    else
      cur = cur .. add
    end
  end
  if outro ~= "" then
    if #cur + #outro + 1 > max then msgs[#msgs + 1] = cur; cur = outro else cur = cur .. " " .. outro end
  end
  msgs[#msgs + 1] = cur
  return msgs
end

local function PriceText(o)
  if o.offer == "free" then return "FREE (tips appreciated)" end
  if o.offer == "theirs" then return "free with your mats (tips appreciated)" end
  if o.offer == "paidTheirs" then return "with your mats: " .. M(o.priceTheirs) end
  return "with your mats: " .. M(o.priceTheirs) .. " · with mine: " .. M(o.priceMine)
end

local function MatsText(o)
  local t = {}
  for _, r in ipairs(o.mats or {}) do
    local name = ns.UI and ns.UI.Kit and ns.UI.Kit.ItemName(r.itemID) or ("item " .. r.itemID)
    t[#t + 1] = r.quantity .. " " .. name
  end
  return table.concat(t, ", ")
end

local function SlotsOffered(offers)
  local seen, list = {}, {}
  for _, s in ipairs(SLOT_ORDER) do
    for _, o in ipairs(offers) do
      if o.offer and o.slot == s and not seen[s] then seen[s] = true; list[#list + 1] = s:lower() end
    end
  end
  return list
end

function X.Menu(offers)
  local free, theirs, paid = {}, {}, {}
  for _, o in ipairs(offers) do
    if o.offer == "free" then free[#free + 1] = o.short
    elseif o.offer == "theirs" then theirs[#theirs + 1] = o.short
    elseif o.offer then paid[#paid + 1] = o.short .. " " .. M(o.offer == "paid" and o.priceMine or o.priceTheirs) .. (o.offer == "paidTheirs" and " (your mats)" or "") end
  end
  local msgs = {}
  local function Add(head, list) if #list > 0 then for _, m in ipairs(Split(head, list, "", X.MAXLEN)) do msgs[#msgs + 1] = m end end end
  Add("{star} FREE (tips appreciated):", free)
  Add("{circle} FREE with your mats:", theirs)
  Add("{diamond} PAID:", paid)
  msgs[#msgs + 1] = "For a quote on a slot, whisper !ench + the slot (!ench boots, !ench gloves). Then open a trade with me."
  return msgs
end

function X.SlotReply(slot, offers)
  local items = {}
  for _, o in ipairs(offers) do
    if o.offer and o.slot == slot then
      local t = o.what .. ": " .. PriceText(o)
      if o.offer ~= "free" then t = t .. " (mats: " .. MatsText(o) .. ")" end
      items[#items + 1] = t
    end
  end
  if #items == 0 then
    local list = SlotsOffered(offers)
    return { "Nothing for " .. slot:lower() .. " right now. I do: " .. table.concat(list, ", ") .. '. Try: enchant ' .. (list[1] or "boots") .. "." }
  end
  return Split("Quote for " .. slot:lower() .. ":", items, "To get it: open a trade, put your " .. slot:lower() .. " in the bottom slot (+ payment or mats), I enchant, you accept.", X.MAXLEN)
end

-- phrases only our replies contain: a whisper with one of these is another shop's auto-reply
X.SIGNATURES = { "tips appreciated", "To get one:", "To get it:", "Quote for ", "For a quote on a slot", "I'm enchanting", "No enchant matches", "Nothing for ", "with your mats", "Busy in", "Busy in a" }
local HELP = "Hi! I'm enchanting. Whisper !ench for my full list, or !ench + a slot for a quote (!ench boots, !ench gloves)."

-- what to answer; nil = not about enchanting (or not for us)
function X.Reply(text, offers)
  if type(text) ~= "string" then return nil end
  local t = text:lower():gsub("^%s+", "")
  local cmd, arg = t:match("^!ench%a*%s*(.-)%s*$"), nil
  if cmd ~= nil then arg = cmd
  elseif not t:find("enchant") then return nil end
  offers = offers or X.Offers()
  -- a slot word anywhere ("can you enchant my boots?")
  local hay = arg or t
  for word in hay:gmatch("[%w%-]+") do
    if SLOT_WORDS[word] then return X.SlotReply(SLOT_WORDS[word], offers) end
  end
  if arg and arg ~= "" then
    -- a stat: "!ench agility"
    local hits = {}
    for _, o in ipairs(offers) do
      if o.offer and (o.stat:lower():find(arg, 1, true) or o.effect:lower():find(arg, 1, true)) then hits[#hits + 1] = o.short .. ": " .. PriceText(o) end
    end
    if #hits > 0 then return Split("", hits, "Open a trade with me to start.", X.MAXLEN) end
    return { "No enchant matches \"" .. arg .. "\". " .. HELP }
  end
  if arg or t:match("^enchants?%??$") or t:match("^enchanting%??$") then return X.Menu(offers) end
  return { HELP }
end

-- ---------------------------------------------------------------- the shop: open / quiet / post
X.open = false
X.nextPost = 0
local replied = {} -- [sender .. "|" .. key] = time()

function X.Interval() return (ns.char and ns.char.enchInterval) or X.INTERVAL end

-- why we stay quiet right now (nil = fine to post / reply)
function X.QuietReason()
  if InCombatLockdown and InCombatLockdown() then return "in combat" end
  if IsInInstance then
    local inInst, kind = IsInInstance()
    if inInst then return kind == "pvp" and "in a battleground" or (kind == "raid" and "in a raid" or "in a dungeon") end
  end
  local zone = GetZoneText and GetZoneText()
  if zone and ns.char and ns.char.enchQuiet and ns.char.enchQuiet[zone] then return "quiet zone" end
  return nil
end

-- every channel the ad goes to: Trade (when you're in it) and the local General ("General - Undercity")
function X.Channels()
  local out = {}
  if not GetChannelList then return out end
  local list = { GetChannelList() }
  local trade, general
  for i = 1, #list, 3 do
    local id, name = list[i], list[i + 1]
    if type(name) == "string" then
      if name:find("^Trade") then trade = trade or { id = id, name = "Trade" }
      elseif name:find("^General") then general = general or { id = id, name = (name:gsub("%s*%-.*$", "")) } end
    end
  end
  if trade then out[#out + 1] = trade end
  if general then out[#out + 1] = general end
  return out
end

function X.Open()
  X.open = true
  X.openSkill = ns.Professions.Skill(X.LINE)
  X.nextPost = 0 -- first post right away
  X.pending, X.roundStarted = {}, false -- (a round left half done last time starts over)
  ns.Fire("EnchantShop", true)
end
function X.Close()
  X.open = false
  ns.Fire("EnchantShop", false)
end

-- must run from a click or a key press (the game blocks add-ons posting to channels on their own,
-- and allows one channel message per press). A round = Trade, then the local General: the first press
-- posts to Trade and the button turns into "Post in General" right away; the second press finishes
-- the round and starts the countdown.
X.pending = {}
function X.Post()
  if not X.open then X.Open() end
  local why = X.QuietReason()
  if why then ns.Print("Shop is quiet — " .. why .. "."); return false end
  local ad = X.BuildAd()
  if not ad then ns.Print("Nothing in the ad yet — star the enchants you want advertised in the Shop tab."); return false end
  if #X.pending == 0 then X.pending = X.Channels() end
  local c = table.remove(X.pending, 1)
  if not c then ns.Print("No Trade or General channel here."); return false end
  SendChatMessage(ad, "CHANNEL", nil, c.id)
  X.lastPost = time()
  X.lastChannel = (#X.pending == 0 and X.lastChannel and X.roundStarted) and (X.lastChannel .. " + " .. c.name) or c.name
  X.roundStarted = #X.pending > 0
  if #X.pending == 0 then X.nextPost = time() + X.Interval() end
  ns.Fire("EnchantShop", true)
  return true
end
_G.MoeMoneyCrafts_EnchantPost = function() X.Post() end
_G.BINDING_HEADER_MOEMONEYCRAFTS = "Moe Money Crafts"
_G["BINDING_NAME_MOEMONEYCRAFTS_ENCHANTPOST"] = "Enchant shop: post the ad"

ns.RegisterEvent("CHAT_MSG_WHISPER", function(_, text, sender)
  if not X.open or not sender then return end
  if X.QuietReason() == "in combat" then return end
  -- never answer another add-on's auto-reply (ping-pong): ours start with these, theirs usually with < or [
  if type(text) ~= "string" or text:match("^[<%[]") then return end
  for _, sig in ipairs(X.SIGNATURES) do if text:find(sig, 1, true) then return end end
  local msgs = X.Reply(text)
  if not msgs then return end
  local inst = X.QuietReason()
  if inst then msgs = { "Busy " .. inst .. " — back soon! Whisper again later for enchants." } end
  local key = sender .. "|" .. table.concat(msgs, "|"):sub(1, 60)
  if replied[key] and time() - replied[key] < X.REPLY_COOLDOWN then return end
  replied[key] = time()
  for i = 1, math.min(#msgs, 3) do SendChatMessage(msgs[i], "WHISPER", nil, sender) end
end)

-- ---------------------------------------------------------------- tally (trades while the shop is open)
-- per day: enchants, money received; per bracket: what people paid (the "going rate" suggestion)
local trade
local function Today() return date("%Y-%m-%d") end
function X.TallyToday()
  local t = ns.char and ns.char.enchTally and ns.char.enchTally[Today()]
  return t or { enchants = 0, money = 0 }
end
ns.RegisterEvent("TRADE_SHOW", function()
  trade = { money = 0, who = UnitName and UnitName("NPC") }
end)
ns.RegisterEvent("TRADE_MONEY_CHANGED", function()
  if trade and GetTargetTradeMoney then trade.money = GetTargetTradeMoney() or 0 end
end)
ns.RegisterEvent("TRADE_ACCEPT_UPDATE", function()
  if trade and GetTargetTradeMoney then trade.money = GetTargetTradeMoney() or 0 end
end)
ns.RegisterEvent("UNIT_SPELLCAST_SUCCEEDED", function(_, unit, _, spellID)
  if unit ~= "player" or not trade then return end
  local data = ns.RecipeData[spellID]
  if data and data.skillLine == X.LINE and data.output == false then trade.spell = spellID end
end)
ns.RegisterEvent("TRADE_CLOSED", function()
  -- a completed trade also sends UI_INFO_MESSAGE (either order); closing without it = cancelled
  local t = trade
  C_Timer.After(0.5, function() if trade == t then trade = nil end end)
end)
ns.RegisterEvent("UI_INFO_MESSAGE", function(_, _, msg)
  if not trade or msg ~= ERR_TRADE_COMPLETE then return end
  local t = trade
  trade = nil
  if not t.spell and t.money <= 0 then return end
  local c = ns.char
  c.enchTally = c.enchTally or {}
  local day = c.enchTally[Today()] or { enchants = 0, money = 0 }
  if t.spell then day.enchants = day.enchants + 1; day.enchMoney = (day.enchMoney or 0) + (t.money or 0) end
  day.money = day.money + (t.money or 0)
  c.enchTally[Today()] = day
  if t.spell then
    local b = X.Bracket(ns.Engine.RecipeMinSkill(X.LINE, t.spell))
    c.enchPaid = c.enchPaid or {}
    c.enchPaid[b] = c.enchPaid[b] or {}
    table.insert(c.enchPaid[b], t.money or 0)
    while #c.enchPaid[b] > 20 do table.remove(c.enchPaid[b], 1) end
  end
  ns.Fire("EnchantShop", X.open)
end)

-- what people actually pay you in a bracket (after 5+ enchants), nil until then
function X.GoingRate(bracket)
  local list = ns.char and ns.char.enchPaid and ns.char.enchPaid[bracket]
  if not list or #list < 5 then return nil end
  local s = {}
  for i, v in ipairs(list) do s[i] = v end
  table.sort(s)
  return s[math.floor((#s + 1) / 2)]
end

-- remember which profession window was open (Professions clears openLine on close)
ns.On("DataChanged", function() local l = ns.Professions.openLine; if l then X.lastWindowLine = l end end)
-- open the shop when you close the crafting window after looking at Enchanting (if you set any up)
ns.RegisterEvent("TRADE_SKILL_CLOSE", function()
  if X.open or not ns.char or ns.char.enchAutoOpen == false then return end
  if not (ns.char.enchShop and next(ns.char.enchShop)) then return end
  if X.lastWindowLine ~= X.LINE then return end
  X.Open()
end)


-- ================================================================ Level up: cheapest route + practice loop
-- The cheapest way to your next skill points, from today's prices and what you're carrying:
--   X.Route()        steps { spellID, short, casts, from, to, mats = {{itemID, need, fromBags, toBuy, unit}},
--                    cash, learn = cost or nil, slot (enchants) }, totals, notes (missing tools / no recipes)
--   X.MatSources()   for each mat the route buys: buy it vs. buy cheap greens and disenchant them
--   X.PracticeNext() one key press = one cast of the route's next step onto your practice item
-- Disenchanting is NOT a skill source here (no confirmed numbers for Forever — ENCHANTING-PLAN.md §5).
local E -- ns.Engine, filled at use

-- equip slot of an item › our enchant slot
local EQUIP_TO_SLOT = {
  INVTYPE_WRIST = "Bracer", INVTYPE_FEET = "Boots", INVTYPE_CHEST = "Chest", INVTYPE_ROBE = "Chest",
  INVTYPE_CLOAK = "Cloak", INVTYPE_HAND = "Gloves", INVTYPE_SHIELD = "Shield",
  INVTYPE_WEAPON = "Weapon", INVTYPE_WEAPONMAINHAND = "Weapon", INVTYPE_WEAPONOFFHAND = "Weapon",
  INVTYPE_2HWEAPON = "2H Weapon", INVTYPE_HOLDABLE = "Off-Hand", INVTYPE_NECK = "Necklace",
}
-- a 2H weapon also takes plain weapon enchants
local function SlotFits(itemSlot, enchantSlot)
  return itemSlot == enchantSlot or (enchantSlot == "Weapon" and itemSlot == "2H Weapon")
end

-- tools the game says a recipe still needs (e.g. a Runed Silver Rod), read while the window is open
function X.ReadRequirements()
  if not (C_TradeSkillUI and C_TradeSkillUI.GetRecipeRequirements) then return end
  if ns.Professions.openLine ~= X.LINE then return end
  local set = ns.char and ns.char.known[X.LINE]
  if not set then return end
  ns.char.enchReq = {}
  for spellID in pairs(set) do
    local ok, reqs = pcall(C_TradeSkillUI.GetRecipeRequirements, spellID)
    if ok and type(reqs) == "table" then
      local missing = {}
      for _, r in ipairs(reqs) do if r.met == false and r.name then missing[#missing + 1] = r.name end end
      if #missing > 0 then ns.char.enchReq[spellID] = missing end
    end
  end
end
ns.On("DataChanged", function(what)
  if what == "recipes" or what == "tradeskill" then
    X.ReadRequirements()
    -- the profession link for the ad (the game only hands it out while the window is open)
    if ns.Professions.openLine == X.LINE and C_TradeSkillUI and C_TradeSkillUI.GetTradeSkillListLink then
      local ok, link = pcall(C_TradeSkillUI.GetTradeSkillListLink)
      if ok and type(link) == "string" and link:find("|Htrade:") then ns.char.enchLink = link end
    end
  end
end)

local function Missing(spellID) return ns.char and ns.char.enchReq and ns.char.enchReq[spellID] end

-- every recipe that could give points: the ones you know + trainer ones you could learn
local candCache, candKey
local function Candidates()
  E = E or ns.Engine
  local known = ns.char and ns.char.known[X.LINE] or {}
  local n = 0
  for _ in pairs(known) do n = n + 1 end
  local key = n .. ":" .. tostring(ns.char and ns.char.scannedAt[X.LINE]) .. ":" .. tostring(ns.db and ns.db.trainer and ns.db.trainer[X.LINE] and next(ns.db.trainer[X.LINE]))
  if candCache and candKey == key then
    for _, c in ipairs(candCache) do c.missing = c.known and Missing(c.spellID) or nil end
    return candCache
  end
  local list = {}
  for spellID, data in pairs(ns.RecipeData) do
    if data.skillLine == X.LINE and ns.Thresholds[spellID] then
      local isKnown = known[spellID] ~= nil
      local learnCost, learnAt
      if not isKnown then
        -- the trainer's own list (read when you visit) first, then the recipe data
        local t = ns.Professions.TrainerInfo(X.LINE, spellID)
        if t and t.cost then learnCost, learnAt = t.cost, t.skill end
        local fee = not learnCost and ns.TrainerFees and ns.TrainerFees[spellID]
        if fee then learnCost, learnAt = fee[1], fee[2] end
        if not learnCost then
          local ok, info = pcall(E.LearnInfo, X.LINE, spellID, 0)
          if ok and info and info.kind == "trainer" and info.price then learnCost, learnAt = info.price, info.skill end
        end
      end
      if isKnown or learnCost then
        local enchant = data.output == false
        local p = enchant and X.Parse(spellID)
        if not enchant or p then
          list[#list + 1] = { spellID = spellID, known = isKnown, learnCost = learnCost, learnAt = learnAt or E.RecipeMinSkill(X.LINE, spellID),
            th = ns.Thresholds[spellID], reagents = data.reagents or {}, enchant = enchant, slot = p and p.slot,
            short = p and p.short or (E.RecipeName({ spellID = spellID, itemID = data.output and data.output.itemID }) or ("recipe " .. spellID)),
            itemID = data.output and data.output.itemID, yield = data.output and data.output.quantity or 1,
            missing = isKnown and Missing(spellID) or nil }
        end
      end
    end
  end
  candCache, candKey = list, key
  return list
end

-- what one cast costs: cash (only what you'd have to buy, given `pool` = what you carry) and market
local function CastCost(c, pool)
  local cash, market = 0, 0
  for _, r in ipairs(c.reagents) do
    local unit = E.MatCost(r.itemID, 0) or 0
    local have = pool[r.itemID] or 0
    cash = cash + math.max(0, r.quantity - have) * unit
    market = market + r.quantity * unit
  end
  -- crafted items (wands, rods) count as worth nothing: Forever cut wand vendor prices to 1c and
  -- 60 wands won't sell on the AH — counting either made the route spam wands
  local resale = 0
  return cash - resale, market - resale
end

X.ROUTE_MAX_STEPS = 12
X.MIN_CHANCE = 0.25
local routeCache, routeAt, routeKey
function X.Route()
  E = E or ns.Engine
  local pskill = ns.Professions.Skill(X.LINE)
  local key = tostring(pskill) .. ":" .. tostring(ns.Prices.version)
  if routeCache and routeKey == key and GetTime() - routeAt < 1 then return routeCache end
  routeCache, routeAt, routeKey = X.ComputeRoute(), GetTime(), key
  return routeCache
end
-- a new route whenever prices, mats or bags change
function X.InvalidateRoute() routeCache = nil end
ns.RegisterEvent("BAG_UPDATE_DELAYED", function() routeCache = nil end)
ns.On("Init", function()
  local orig = ns.Engine.Invalidate
  ns.Engine.Invalidate = function(...) routeCache = nil; return orig(...) end
end)
function X.ComputeRoute()
  local prof = ns.Professions.Get(X.LINE)
  local out = { steps = {}, notes = {}, tools = {}, casts = 0, cash = 0, learn = 0, owned = 0 }
  if not prof then return out end
  local pos, cap = prof.skill, prof.max
  out.from, out.cap = pos, cap
  local cands = Candidates()
  -- what you carry right now (bags + bank of this character)
  local pool = {}
  for _, c in ipairs(cands) do for _, r in ipairs(c.reagents) do pool[r.itemID] = pool[r.itemID] or ns.Inventory.Have(r.itemID) end end
  local blockedTools = {}
  -- The cheapest way up, planned as a whole (2026-11-16): each recipe is used for one stretch of points;
  -- a stretch costs its mats (what they're worth, yours included) per point ÷ the skill-up chance, plus the
  -- trainer fee once if you don't know it yet. Picking point by point paid 26s to learn a recipe for one cast.
  local usable = {}
  for _, c in ipairs(cands) do
    if c.missing then
      for _, m in ipairs(c.missing) do blockedTools[m] = blockedTools[m] or c end
    else
      local _, market = CastCost(c, pool)
      c.market = market
      usable[#usable + 1] = c
    end
  end
  -- per point cost and chance for each recipe (nil where it can't be used: not learnable yet, or under 1-in-4)
  local function PointCost(c, p)
    if p < c.learnAt then return nil end
    local ch = E.Chance(E.ColorFromThresholds(c.th, p), c.th, p)
    if ch < X.MIN_CHANCE then return nil end
    return c.market / ch, ch
  end
  local SWITCH = 20 -- a few copper per change of recipe, so it doesn't flip back and forth for nothing
  local INF = math.huge
  local best, from = { [pos] = 0 }, {}
  local reach = pos
  for b = pos + 1, cap do best[b] = INF end
  for a = pos, cap - 1 do
    local base = best[a]
    if base < INF then
      for _, c in ipairs(usable) do
        local cost = base + SWITCH + ((not c.known) and c.learnCost or 0)
        for b = a + 1, cap do
          local pc = PointCost(c, b - 1)
          if not pc then break end
          cost = cost + pc
          if cost < best[b] then best[b] = cost; from[b] = { a = a, cand = c }; if b > reach then reach = b end end
        end
      end
    end
  end
  -- walk back from the highest point we can reach
  local segs = {}
  local b = reach
  while b > pos and from[b] do
    local f = from[b]
    table.insert(segs, 1, { cand = f.cand, a = f.a, b = b })
    b = f.a
  end
  local seq = {} -- { cand, casts (fractional), from, to }
  for _, sg in ipairs(segs) do
    local casts = 0
    for p = sg.a, sg.b - 1 do local _, ch = PointCost(sg.cand, p); casts = casts + 1 / ch end
    local last = seq[#seq]
    if last and last.cand == sg.cand then last.casts, last.to = last.casts + casts, sg.b
    else seq[#seq + 1] = { cand = sg.cand, casts = casts, from = sg.a, to = sg.b } end
    if #seq > X.ROUTE_MAX_STEPS then break end
  end
  pos = (#seq > 0) and seq[math.min(#seq, X.ROUTE_MAX_STEPS)].to or pos
  out.to = pos
  if pos < cap and #seq <= X.ROUTE_MAX_STEPS then
    out.notes[#out.notes + 1] = "Nothing you know (or can learn at the trainer) gives points past " .. pos .. " — see Recipes to get."
  end
  for tool, c in pairs(blockedTools) do
    out.notes[#out.notes + 1] = "Needs " .. tool .. " — would unlock " .. c.short .. "."
    out.tools[#out.tools + 1] = { name = tool, short = c.short, note = #out.notes }
  end
  table.sort(out.tools, function(a, b) return a.name < b.name end)
  -- whole casts, mats from your bags first, the rest to buy
  local carry, taught, bagsLeft = {}, {}, {}
  for _, c in ipairs(cands) do for _, r in ipairs(c.reagents) do carry[r.itemID] = carry[r.itemID] or (ns.Inventory.Have(r.itemID) + ns.Inventory.InMail(r.itemID)) end end
  local bankLeft = {}
  local merged, byID = {}, {}
  for i, s in ipairs(seq) do
    if i > X.ROUTE_MAX_STEPS then break end
    local m = byID[s.cand.spellID]
    if m then
      m.casts = m.casts + s.casts; m.to = s.to
      m.ranges[#m.ranges + 1] = { s.from, s.to }
    else
      m = { cand = s.cand, casts = s.casts, from = s.from, to = s.to, ranges = { { s.from, s.to } } }
      byID[s.cand.spellID] = m
      merged[#merged + 1] = m
    end
  end
  for _, s in ipairs(merged) do
    local c = s.cand
    local casts = math.max(1, math.ceil(s.casts - 0.05))
    local step = { spellID = c.spellID, short = c.short, casts = casts, from = s.from, to = s.to, ranges = s.ranges, slot = c.slot,
      enchant = c.enchant, itemID = c.itemID, learn = (not c.known and not taught[c.spellID]) and c.learnCost or nil, mats = {}, cash = 0 }
    if not c.known then taught[c.spellID] = true end
    for _, r in ipairs(c.reagents) do
      local need = r.quantity * casts
      local have = carry[r.itemID] or 0
      local fromBags = math.min(have, need)
      carry[r.itemID] = have - fromBags
      local unit = E.MatCost(r.itemID, 0) or 0
      local _, src = E.MatCost(r.itemID, 0)
      local m = { itemID = r.itemID, need = need, fromBags = fromBags, toBuy = need - fromBags, unit = unit, src = src }
      bagsLeft[r.itemID] = bagsLeft[r.itemID] or (ns.GetItemCount(r.itemID) or 0)
      m.inBags = math.min(bagsLeft[r.itemID], fromBags)
      bagsLeft[r.itemID] = bagsLeft[r.itemID] - m.inBags
      bankLeft[r.itemID] = bankLeft[r.itemID] or math.max(0, ns.Inventory.Have(r.itemID) - (ns.GetItemCount(r.itemID) or 0))
      m.inBank = math.min(bankLeft[r.itemID], fromBags - m.inBags)
      bankLeft[r.itemID] = bankLeft[r.itemID] - m.inBank
      m.inMail = fromBags - m.inBags - m.inBank
      step.cash = step.cash + m.toBuy * unit
      out.owned = out.owned + fromBags * unit -- what the mats you already carry would sell/cost on the AH
      step.mats[#step.mats + 1] = m
    end
    out.steps[#out.steps + 1] = step
    out.casts = out.casts + casts
    out.cash = out.cash + step.cash
    out.learn = out.learn + (step.learn or 0)
  end
  return out
end

-- ---------------------------------------------------------------- buy the mats, or disenchant greens?
-- For each disenchant mat the route has to buy: its AH price vs. the cheapest green in your scan,
-- costed as (green price − what its other disenchant mats sell for) ÷ expected units of this mat.
local deCache, deVersion
local function GreensOnAH()
  if deVersion == ns.Prices.version and deCache then return deCache end
  deCache, deVersion = {}, ns.Prices.version
  local db = Auctionator and Auctionator.Database and Auctionator.Database.db
  if type(db) ~= "table" then return deCache end
  for key in pairs(db) do
    local id = tonumber(key)
    local cached = id and (not (C_Item and C_Item.IsItemDataCachedByID) or C_Item.IsItemDataCachedByID(id))
    if cached then
      local _, _, quality, ilvl, _, _, _, _, _, _, _, classID = ns.GetItemInfo(id)
      if quality == 2 then
        local p = ns.Prices.Get(id)
        if p and p.ageDays and p.ageDays <= 1 then
          local de = ns.Sales.Disenchant(id)
          if de then deCache[#deCache + 1] = { itemID = id, price = p.latest, listed = p.listed, de = de, ilvl = ilvl, weapon = classID == 2 } end
        end
      end
    end
  end
  return deCache
end

-- Lesser and Greater essences convert 3 : 1 both ways (right-click). [lesser] = greater
X.ESSENCE_PAIRS = { [10938] = 10939, [10998] = 11082, [11134] = 11135, [11174] = 11175, [16202] = 16203 }
local PAIR = {}
for l, g in pairs(X.ESSENCE_PAIRS) do PAIR[l] = { id = g, per = 1 / 3, verb = "split", big = true }; PAIR[g] = { id = l, per = 3, verb = "combine" } end
-- how many of `target` one unit of `id` makes (1 itself, 3 Lesser per Greater, 1/3 Greater per Lesser)
local function Worth(id, target)
  if id == target then return 1 end
  local p = PAIR[target]
  if p and p.id == id then return p.big and 3 or 1 / 3 end
  return 0
end
X.Worth = Worth

-- price each right now: live listings at the AH (for `qty`), else your scan
local function UnitPrice(id, qty)
  local lad = ns.AH and ns.AH.ladders[id]
  if lad and lad.tiers and #lad.tiers > 0 and (time() - (lad.time or 0)) <= 120 then
    local cost, got = ns.Engine.LadderCost(lad.tiers, math.max(1, qty))
    if got and got > 0 then return cost / got, true end
  end
  local p = ns.Prices.Get(id)
  return p and p.buy, false
end

X.MAX_GREENS = 25 -- more greens than this isn't a practical way to get a mat
--[[ X.BestSource(matID, qty) -> { best, options = { ... cheapest first } } — the cheapest way to get qty:
  { kind = "buy",  itemID, qty, each (per unit of the mat), total, live }
  { kind = "pair", itemID (the other essence), qty (to buy), verb ("split"/"combine"), each, total, live }
  { kind = "de",   itemID (green), greens, listed, each, total, weapon, ilvl, odds, bonus = { {id, n} }, practical }
  Disenchanting counts ONLY the mat you want (extras are a bonus you keep, never resold in the math). ]]
function X.BestSource(matID, qty)
  local out = { options = {} }
  local function Add(o) out.options[#out.options + 1] = o end
  local each, live = UnitPrice(matID, qty)
  if each then Add({ kind = "buy", itemID = matID, qty = qty, each = each, total = each * qty, live = live }) end
  local pair = PAIR[matID]
  if pair then
    local n = math.ceil(qty * pair.per)
    local pe, plive = UnitPrice(pair.id, n)
    if pe then Add({ kind = "pair", itemID = pair.id, qty = n, verb = pair.verb, each = pe * n / qty, total = pe * n, live = plive }) end
  end
  local bestDE
  -- (leather, cloth, ore… never come from disenchanting: no need to go through every green for those)
  for _, g in ipairs((ns.Sales.FromDisenchant(matID) or pair) and GreensOnAH() or {}) do
    local units = 0
    for _, m in ipairs(g.de.mats) do units = units + m.chance * m.avg * Worth(m.id, matID) end
    if units > 0 then
      local price = g.price
      local lad = ns.AH and ns.AH.ladders[g.itemID]
      if lad and (time() - (lad.time or 0)) <= 120 then price = lad.tiers and lad.tiers[1] and lad.tiers[1].price end
      if price then
        local e = price / units
        -- whole greens: 1 dust from a green that gives 2 still costs the whole green
        local greens = math.ceil(qty / units)
        local practical = greens <= X.MAX_GREENS and (g.listed == nil or g.listed >= greens)
        local total = price * greens
        local better = not bestDE or (practical and not bestDE.practical)
          or (practical == bestDE.practical and (total < bestDE.total or (total == bestDE.total and e < bestDE.each)))
        if better then
          local bonus = {}
          for _, m in ipairs(g.de.mats) do
            if Worth(m.id, matID) == 0 then bonus[#bonus + 1] = { id = m.id, n = math.floor(m.chance * m.avg * greens + 0.5) } end
          end
          bestDE = { kind = "de", itemID = g.itemID, greens = greens, listed = g.listed, each = e, total = total, price = price,
            units = units, weapon = g.weapon, ilvl = g.ilvl, odds = g.de.mats, bonus = bonus,
            practical = practical }
        end
      end
    end
  end
  if bestDE then Add(bestDE) end
  -- cheapest first; disenchanting only wins when it's practical (few enough greens, enough listed)
  table.sort(out.options, function(a, b)
    local pa = a.kind ~= "de" or a.practical
    local pb = b.kind ~= "de" or b.practical
    if pa ~= pb then return pa end
    if a.total ~= b.total then return a.total < b.total end -- what you'd really pay for this many
    return a.each < b.each
  end)
  out.best = out.options[1]
  return out
end

function X.MatSources(route)
  route = route or X.Route()
  local need = {}
  for _, s in ipairs(route.steps) do
    for _, m in ipairs(s.mats) do if m.toBuy > 0 then need[m.itemID] = (need[m.itemID] or 0) + m.toBuy end end
  end
  local out = {}
  for matID, qty in pairs(need) do
    local row = { itemID = matID, qty = qty }
    if ns.Vendor.IsVendorItem(matID) then row.vendor = true; row.buy = ns.Vendor.Price(matID)
    else row.src = X.BestSource(matID, qty) end
    out[#out + 1] = row
  end
  table.sort(out, function(a, b) return a.itemID < b.itemID end)
  return out
end

-- ---------------------------------------------------------------- practice items + the one-key loop
local function Practice() ns.char.enchPractice = ns.char.enchPractice or {}; return ns.char.enchPractice end

local function ItemAt(p)
  if p.inv then return GetInventoryItemID and GetInventoryItemID("player", p.inv) end
  if not (C_Container and C_Container.GetContainerItemInfo) then return nil end
  local info = C_Container and C_Container.GetContainerItemInfo and C_Container.GetContainerItemInfo(p.bag, p.slot)
  return info and info.itemID
end

-- where the practice item for a slot is now (it may have moved in your bags); nil if it's gone
function X.PracticeLocation(slot)
  local p = Practice()[slot]
  if not p then return nil end
  if ItemAt(p) == p.itemID then return p end
  -- moved: look for it in the bags
  for bag = 0, NUM_BAG_SLOTS or 4 do
    for s = 1, (C_Container.GetContainerNumSlots and C_Container.GetContainerNumSlots(bag)) or 0 do
      local info = C_Container.GetContainerItemInfo(bag, s)
      if info and info.itemID == p.itemID then p.bag, p.slot, p.inv = bag, s, nil; return p end
    end
  end
  return nil
end

local picking -- { slot, openedBags, openedChar }
function X.ChooseItem(slot)
  if InCombatLockdown and InCombatLockdown() then return end
  -- We never open the bags or the character panel ourselves: opening Blizzard's character panel from
  -- add-on code taints it (its health/mana bars then throw "secret value" errors, 2026-11-16).
  picking = { slot = slot }
  ns.Print("Open your bags (B) or character panel (C) and click the " .. (slot and slot:lower() or "item") .. " to use.")
  ns.Fire("EnchantChanged")
end
-- stop waiting for an item click (the button, right-click, or clicking something that isn't enchantable)
function X.CancelPick(quiet)
  if not picking then return end
  picking = nil
  if not quiet then ns.Print("Stopped picking a practice item.") end
  ns.Fire("EnchantChanged")
end

-- the slot being picked; "item" when Change item lets you pick for any slot (it's saved under the item's own slot)
function X.Picking() return picking and (picking.slot or "item") end

local function FinishPick(rec)
  local pk = picking
  picking = nil
  if ClearCursor then ClearCursor() end -- the click picked it up: put it straight back
  if not rec then ns.Fire("EnchantChanged") return end
  local function Save()
    Practice()[rec.fits] = rec
    ns.Print("Practice " .. rec.fits:lower() .. ": " .. (rec.name or "item") .. ". Press your practice key to enchant it.")
    ns.Fire("EnchantChanged")
  end
  if rec.inv and not ns.char.enchEquippedOK and StaticPopupDialogs and StaticPopup_Show then
    StaticPopupDialogs.MOEMONEYCRAFTS_PRACTICE_EQUIPPED = StaticPopupDialogs.MOEMONEYCRAFTS_PRACTICE_EQUIPPED or {
      text = "This item is equipped — practising replaces its enchant every time. Use it?",
      button1 = YES or "Yes", button2 = NO or "No", timeout = 0, whileDead = true, hideOnEscape = true,
      OnAccept = function(_, data) ns.char.enchEquippedOK = true; data() end,
    }
    StaticPopup_Show("MOEMONEYCRAFTS_PRACTICE_EQUIPPED", nil, nil, Save)
  else
    Save()
  end
end

-- the click on an item while picking: it "locks" (lifts) that item — read where it was
ns.RegisterEvent("ITEM_LOCK_CHANGED", function(_, bagOrSlot, slot)
  if not picking or not bagOrSlot then return end
  local rec = {}
  if slot == nil then
    rec.inv = bagOrSlot
    rec.itemID = GetInventoryItemID and GetInventoryItemID("player", bagOrSlot)
  else
    rec.bag, rec.slot = bagOrSlot, slot
    local info = C_Container.GetContainerItemInfo(bagOrSlot, slot)
    rec.itemID = info and info.itemID
  end
  if not rec.itemID then return end
  local instant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
  local equip = instant and select(4, instant(rec.itemID))
  rec.fits = EQUIP_TO_SLOT[equip or ""]
  rec.name = ns.GetItemInfo(rec.itemID)
  local want = picking.slot
  if not rec.fits or (want and not SlotFits(rec.fits, want)) then
    -- not a practice item: stop picking and leave the click alone (moving bank items etc. works as normal)
    X.CancelPick(true)
    return
  end
  if want then rec.fits = want end
  FinishPick(rec)
end)

-- bank open: move what a step still needs from the bank into your bags (casting only uses bags)
function X.NeedsFromBank(step)
  local list = {}
  for _, m in ipairs(step and step.mats or {}) do
    local short = math.ceil(m.need) - (ns.GetItemCount(m.itemID) or 0)
    local inBank = (ns.Inventory.Have(m.itemID) or 0) - (ns.GetItemCount(m.itemID) or 0)
    if short > 0 and inBank > 0 then list[#list + 1] = { itemID = m.itemID, count = math.min(short, inBank) } end
  end
  return list
end
function X.TakeStepFromBank(step)
  X.CancelPick(true)
  local moved = 0
  for _, m in ipairs(X.NeedsFromBank(step)) do moved = moved + ns.Inventory.TakeFromBank(m.itemID, m.count) end
  return moved
end

-- the next thing to cast: the first route step you have the mats for IN YOUR BAGS (casting can't use the bank)
function X.NextCast(route)
  route = route or X.Route()
  for _, s in ipairs(route.steps) do
    if not s.learn then
      local ok = true
      for _, m in ipairs(s.mats) do
        local per = m.need / s.casts
        if (ns.GetItemCount(m.itemID) or 0) < per then ok = false end
      end
      if ok then return s end
    end
  end
  return nil
end

-- why nothing can be cast right now, in plain words (for the practise button)
function X.Blocker(route)
  local s = route.steps[1]
  if not s then return "No more skill-ups from what you know" end
  if s.learn then return "First learn " .. s.short .. " at your Enchanting trainer (" .. ns.FormatMoney(s.learn, true) .. ")" end
  local bits = {}
  for _, m in ipairs(s.mats) do
    local per = m.need / s.casts
    local bags = ns.GetItemCount(m.itemID) or 0
    if bags < per then
      local name = ns.UI.Kit.ItemName(m.itemID)
      if (ns.Inventory.Have(m.itemID) or 0) >= per then bits[#bits + 1] = "take " .. name .. " out of the bank"
      else bits[#bits + 1] = "get " .. math.ceil(per - bags) .. "+ " .. name .. (ns.Vendor.IsVendorItem(m.itemID) and " (vendor)" or " (AH)") end
    end
  end
  if #bits > 0 then return "To start: " .. table.concat(bits, ", ") end
  return nil
end

X.practiceUntil = 0
-- is this recipe an enchant (cast onto an item)? its slot, or nil
function X.EnchantSlot(spellID)
  local d = ns.RecipeData[spellID]
  if not (d and d.skillLine == X.LINE and d.output == false) then return nil end
  local p = X.Parse(spellID)
  return p and p.slot
end

-- what the enchant button should say: "Choose a bracer" until one is picked, then "Enchant: <item>"
function X.ButtonText(spellID)
  local slot = X.EnchantSlot(spellID)
  if not slot then return nil end
  local loc = X.PracticeLocation(slot)
  if X.pendingYes then return "Yes — replace the enchant (press again)", true end
  if X.Picking() then return "Now click the " .. X.Picking():lower() .. " (bags: B · gear: C)", false end
  if not loc then return "Choose your " .. slot:lower() .. " to enchant", false end
  return "Enchant " .. (loc.name or slot:lower()), true
end

-- one press = one enchant of spellID onto your chosen item for its slot (asks you to pick one first)
function X.CastOn(spellID)
  if InCombatLockdown and InCombatLockdown() then return false end
  local slot = X.EnchantSlot(spellID)
  if not slot then return false end
  if not (ns.Professions.CanCraft and ns.Professions.CanCraft(X.LINE)) then
    ns.Print("Open your Enchanting window first (the game only enchants with it open).")
    return false
  end
  local loc = X.PracticeLocation(slot)
  if not loc then X.ChooseItem(slot) return false end
  X.practiceUntil = GetTime() + X.PRACTICE_WINDOW
  if C_TradeSkillUI.CraftEnchant and ItemLocation then
    local il = loc.inv and ItemLocation:CreateFromEquipmentSlot(loc.inv) or ItemLocation:CreateFromBagAndSlot(loc.bag, loc.slot)
    C_TradeSkillUI.CraftEnchant(spellID, 1, nil, il)
  else
    C_TradeSkillUI.CraftRecipe(spellID, 1) -- then click the item
  end
  if C_Timer then C_Timer.After(0.05, function() if X.SecureSync then X.SecureSync() end end) end
  return true
end

function X.PracticeNext()
  if InCombatLockdown and InCombatLockdown() then return end
  -- the key follows the Level up route only (the Making box isn't used for practising any more, 2026-11-16)
  -- at the bank with the next step's mats in it: take them out (doesn't need the Enchanting window)
  do
    local r0 = X.Route()
    local f0 = r0.steps[1]
    if f0 and not f0.learn and not X.NextCast(r0) and ns.Inventory.bankOpen and #X.NeedsFromBank(f0) > 0 then X.TakeStepFromBank(f0) return end
  end
  if not (ns.Professions.CanCraft and ns.Professions.CanCraft(X.LINE)) then
    ns.Print("Open your Enchanting window first (the game only crafts with it open).")
    return
  end
  local route = X.Route()
  local s = X.NextCast(route)
  if not s then
    local first = route.steps[1]
    if first and first.learn then ns.Print("Next: learn " .. first.short .. " at the trainer.")
    elseif first then ns.Print("Out of mats for " .. first.short .. " in your bags — buy them (Level up tab) or take them out of the bank.")
    else ns.Print("No more skill-ups from what you know.") end
    return
  end
  if s.enchant then
    local loc = X.PracticeLocation(s.slot)
    if not loc then X.ChooseItem(s.slot) return end
    X.practiceUntil = GetTime() + X.PRACTICE_WINDOW
    if C_TradeSkillUI.CraftEnchant and ItemLocation then
      local il = loc.inv and ItemLocation:CreateFromEquipmentSlot(loc.inv) or ItemLocation:CreateFromBagAndSlot(loc.bag, loc.slot)
      C_TradeSkillUI.CraftEnchant(s.spellID, 1, nil, il)
    else
      C_TradeSkillUI.CraftRecipe(s.spellID, 1) -- then click the item
    end
  else
    C_TradeSkillUI.CraftRecipe(s.spellID, 1)
  end
end
_G.MoeMoneyCrafts_PracticeNext = function() X.PracticeNext() end

-- "Replace the existing enchant?" / "This will bind it to you" — accepted only right after OUR
-- practice cast (never for a customer's item in a trade)
-- "Replace the existing enchant?" / "This will bind it to you": add-on code isn't allowed to press Yes
-- (Forever blocks it — tested 2026-11-16), but a SECURE button can click Blizzard's own Yes button on
-- your key press. So while that popup is up for OUR practice cast, every practise button (the Making
-- box, the Level up button, the practise key) turns into "Yes" for one press; the next press casts again.
-- Only within X.PRACTICE_WINDOW seconds of our own cast — never a customer's item in a trade.
X.PRACTICE_WINDOW = 15
local function Ours() return GetTime() <= X.practiceUntil end
X.secureButtons = {}
function X.RegisterSecure(b) X.secureButtons[b] = true end

-- the visible Yes button of a replace/bind popup, or nil
function X.YesButton()
  for _, which in ipairs({ "REPLACE_ENCHANT", "BIND_ENCHANT" }) do
    local f = StaticPopup_FindVisible and StaticPopup_FindVisible(which)
    if not f then
      for i = 1, (STATICPOPUP_NUMDIALOGS or 4) do
        local d = _G["StaticPopup" .. i]
        if d and d:IsShown() and d.which == which then f = d break end
      end
    end
    if f then
      local yes = f.button1 or f.Button1 or (f.ButtonContainer and f.ButtonContainer.Button1)
        or (f.GetName and f:GetName() and _G[f:GetName() .. "Button1"])
      if yes then return yes end
    end
  end
end

-- point every practise button at Yes while our popup is up; back to casting when it's gone
function X.SecureSync()
  if InCombatLockdown and InCombatLockdown() then return end
  local yes = Ours() and X.YesButton() or nil
  local changed = (yes ~= nil) ~= (X.pendingYes ~= nil)
  X.pendingYes = yes
  for b in pairs(X.secureButtons) do
    if yes then
      b:SetAttribute("type", "click"); b:SetAttribute("clickbutton", yes)
    elseif b:GetAttribute("type") == "click" then
      b:SetAttribute("type", rawget(b, "mmcType")); b:SetAttribute("clickbutton", nil)
    end
  end
  if changed then ns.Fire("EnchantChanged") end
end
-- a secure button's own click: was it the "Yes" press? (then don't also cast)
function X.WasYesPress(b)
  if b:GetAttribute("type") == "click" then C_Timer.After(0.2, X.SecureSync) return true end
  return false
end

ns.RegisterEvent("REPLACE_ENCHANT", function() C_Timer.After(0, X.SecureSync) end)
ns.RegisterEvent("BIND_ENCHANT", function() C_Timer.After(0, X.SecureSync) end)
if hooksecurefunc and StaticPopup_Show then
  hooksecurefunc("StaticPopup_Show", function(which)
    if which == "REPLACE_ENCHANT" or which == "BIND_ENCHANT" then C_Timer.After(0, X.SecureSync) end
  end)
end
-- keep checking while a practice cast is fresh (the popup can close any way)
local watch = CreateFrame("Frame")
local acc = 0
watch:SetScript("OnUpdate", function(_, e)
  acc = acc + e
  if acc < 0.15 then return end
  acc = 0
  if Ours() or X.pendingYes then X.SecureSync() end
end)

-- the practise KEY: a secure button you bind (Esc › Options › Key Bindings › Moe Money Crafts)
local key = CreateFrame("Button", "MoeMoneyCraftsPracticeButton", UIParent, "SecureActionButtonTemplate")
key:SetSize(1, 1); key:SetPoint("TOPLEFT", UIParent, "TOPLEFT", -10, 10); key:SetAlpha(0)
key:RegisterForClicks("AnyUp")
key:SetScript("PostClick", function(self) if not X.WasYesPress(self) then X.PracticeNext() end end)
X.RegisterSecure(key)
_G["BINDING_NAME_CLICK MoeMoneyCraftsPracticeButton:LeftButton"] = "Enchanting: practise (and say Yes to 'replace')"

-- ---------------------------------------------------------------- the shop box (on screen while open)
local box
local function BuildBox()
  local K = ns.UI.Kit
  local C = K.C
  box = CreateFrame("Frame", "MoeMoneyCraftsEnchantShop", UIParent, "BackdropTemplate")
  box:SetSize(260, 116)
  box:SetFrameStrata("MEDIUM")
  box:SetClampedToScreen(true)
  box:SetMovable(true); box:EnableMouse(true); box:RegisterForDrag("LeftButton")
  box:SetScript("OnDragStart", box.StartMoving)
  box:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    local p, _, rp, x, y = self:GetPoint()
    ns.char.enchBox = { p, rp, x, y }
  end)
  K.Paint(box, C.bg, C.border)
  box.title = K.Text(box, 13, C.accent)
  box.title:SetPoint("TOPLEFT", 10, -8)
  box.title:SetText("Enchant shop")
  local close = K.Button(box, 20, 20, "×", 13)
  close:SetPoint("TOPRIGHT", -6, -6)
  close:SetScript("OnClick", function() X.Close() end)
  close:HookScript("OnEnter", function(self) GameTooltip:SetOwner(self, "ANCHOR_TOP"); GameTooltip:AddLine("Close the shop (stops ads and whisper replies)"); GameTooltip:Show() end)
  close:HookScript("OnLeave", function() GameTooltip:Hide() end)
  box.status = K.Text(box, 12, C.text)
  box.status:SetPoint("TOPLEFT", 10, -30); box.status:SetPoint("TOPRIGHT", -10, -30)
  box.post = K.Button(box, 240, 28, "Post ad", 13)
  box.post:SetPoint("TOPLEFT", 10, -50)
  box.post:SetScript("OnClick", function() X.Post() end)
  box.post:HookScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine("Post the ad")
    local ad = X.BuildAd()
    if ad then GameTooltip:AddLine(ad, 1, 1, 1, true) end
    GameTooltip:AddLine("The game only lets add-ons post when you click or press a key. Set a key: Options › Key Bindings › Moe Money Crafts.", 0.6, 0.6, 0.6, true)
    GameTooltip:Show()
  end)
  box.post:HookScript("OnLeave", function() GameTooltip:Hide() end)
  box.tally = K.Text(box, 11, C.dim)
  box.tally:SetPoint("BOTTOMLEFT", 10, 10); box.tally:SetPoint("BOTTOMRIGHT", -10, 10)
  local tick = 0
  box:SetScript("OnUpdate", function(_, e) tick = tick + e; if tick >= 1 then tick = 0; X.RefreshBox() end end)
  box:Hide()
end

function X.RefreshBox()
  if not box then return end
  local why = X.QuietReason()
  local left = X.nextPost - time()
  if why then
    box.status:SetText("|cfff5cc55Quiet — " .. why .. "|r")
    box.post:SetLabel("Post ad"); box.post:Disable()
  elseif #X.pending > 0 then
    box.status:SetText("|cff66d17aPosted in " .. (X.lastChannel or "Trade") .. "|r — press again for " .. X.pending[1].name)
    box.post:SetLabel("|cff66d17aPost in " .. X.pending[1].name .. "|r"); box.post:Enable()
  elseif left > 0 then
    box.status:SetText(string.format("Next ad in %d:%02d  |cff9a9da4(last: %s)|r", math.floor(left / 60), left % 60, X.lastChannel or "—"))
    box.post:SetLabel("Post ad now"); box.post:Enable()
  else
    box.status:SetText("|cff66d17aReady to post|r — click or press your key")
    box.post:SetLabel("|cff66d17aPost ad|r"); box.post:Enable()
  end
  local t = X.TallyToday()
  local gained = (X.openSkill and (ns.Professions.Skill(X.LINE) or 0) - X.openSkill) or 0
  box.tally:SetText(string.format("Today: %d enchant%s · %s received%s", t.enchants, t.enchants == 1 and "" or "s",
    ns.FormatMoney(t.money, true), gained > 0 and (" · +" .. gained .. " skill") or ""))
end

ns.On("EnchantShop", function(open)
  if not box then BuildBox() end
  if open then
    box:ClearAllPoints()
    local pos = ns.char.enchBox
    if pos then box:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4]) else box:SetPoint("TOP", UIParent, "TOP", 0, -140) end
    box:SetScale(ns.Scale())
    box:Show()
    X.RefreshBox()
  else
    box:Hide()
  end
end)
ns.On("SizeChanged", function() if box then box:SetScale(ns.Scale()) end end)
X.Box = function() return box end
