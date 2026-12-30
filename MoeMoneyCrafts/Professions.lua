-- Moe Money Crafts — your professions, the recipes you know, and what trainers offer.
local _, ns = ...
local Prof = {}
ns.Professions = Prof

-- crafting professions with recipes worth pricing (gathering-only lines left out)
local CRAFTING = { [171] = true, [164] = true, [185] = true, [333] = true, [202] = true,
  [129] = true, [165] = true, [186] = true, [197] = true }
Prof.CRAFTING = CRAFTING

local NAMES = {}
ns.On("Init", function()
  for name, line in pairs(ns.ProfessionSkillLines or {}) do NAMES[line] = name end
end)
function Prof.Name(line) return NAMES[line] or ("Profession " .. tostring(line)) end

-- { {line, name, icon, rank, max, skill} } for this character, primary professions first
function Prof.List()
  local list = {}
  local slots = { GetProfessions() }
  for i = 1, 6 do
    local index = slots[i]
    if index then
      local name, icon, rank, maxRank, _, _, line, modifier = GetProfessionInfo(index)
      line = (line and CRAFTING[line]) and line or (name and ns.ProfessionSkillLines[name])
      if line and CRAFTING[line] then
        list[#list + 1] = { line = line, name = name or Prof.Name(line), icon = icon,
          rank = rank or 0, max = maxRank or 0, skill = (rank or 0) + (modifier or 0) }
      end
    end
  end
  return list
end

function Prof.Get(line)
  for _, p in ipairs(Prof.List()) do if p.line == line then return p end end
end

function Prof.Skill(line)
  local p = Prof.Get(line)
  return p and p.skill
end

-- has this character's profession window been read at least once?
function Prof.Scanned(line) return ns.char.known[line] ~= nil end

-- difficulty: 0 orange, 1 yellow, 2 green, 3 grey, nil if not known
function Prof.KnownDifficulty(line, spellID)
  local set = ns.char.known[line]
  return set and set[spellID]
end

-- ---------------------------------------------------------------- read the open profession window
local function BaseLine()
  local base = C_TradeSkillUI.GetBaseProfessionInfo and C_TradeSkillUI.GetBaseProfessionInfo()
  if not base then return nil end
  if base.professionID and CRAFTING[base.professionID] then return base.professionID end
  if base.parentProfessionID and CRAFTING[base.parentProfessionID] then return base.parentProfessionID end
end
-- just which profession is open, before its recipes are read (nil while the game is still loading it)
function Prof.ReadOpenLine()
  local T = C_TradeSkillUI
  if not (Prof.windowOpen and T) then return nil end
  if (T.IsTradeSkillLinked and T.IsTradeSkillLinked()) or (T.IsTradeSkillGuild and T.IsTradeSkillGuild())
    or (T.IsNPCCrafting and T.IsNPCCrafting()) or (T.IsTradeSkillReady and not T.IsTradeSkillReady()) then return nil end
  local open = BaseLine()
  if open then Prof.openLine = open end
  return open
end
local function ScanOpenProfession()
  if not (C_TradeSkillUI and C_TradeSkillUI.GetAllRecipeIDs) then return end
  if C_TradeSkillUI.IsTradeSkillLinked and C_TradeSkillUI.IsTradeSkillLinked() then return end
  if C_TradeSkillUI.IsTradeSkillGuild and C_TradeSkillUI.IsTradeSkillGuild() then return end
  if C_TradeSkillUI.IsNPCCrafting and C_TradeSkillUI.IsNPCCrafting() then return end
  local ids = C_TradeSkillUI.GetAllRecipeIDs() or {}
  local found = {}
  for _, id in ipairs(ids) do
    local data = ns.RecipeData[id]
    local info = data and C_TradeSkillUI.GetRecipeInfo(id)
    if info and info.learned then
      found[data.skillLine] = found[data.skillLine] or {}
      found[data.skillLine][id] = info.relativeDifficulty or -1
    end
  end
  -- which profession is open right now (for the Craft buttons)
  local open = BaseLine()
  if not open then
    local most = 0
    for line, set in pairs(found) do
      local n = 0
      for _ in pairs(set) do n = n + 1 end
      if n > most then open, most = line, n end
    end
  end
  -- only while a profession window is really open (the list can update after it closed)
  Prof.openLine = Prof.windowOpen and open or nil
  ns.char.needsRescan = nil
  local changed = false
  for line, set in pairs(found) do
    -- keep the item crafts (the Salt Shaker): the game's recipe list doesn't have them, and dropping them here
    -- made the box flip between [Buy][Make] and "At the AH" for Refined Deeprock Salt every update (Moe, 2026-12-15)
    local old = ns.char.known[line]
    for spellID in pairs(ns.ItemCrafts or {}) do
      if old and old[spellID] ~= nil and set[spellID] == nil then set[spellID] = old[spellID] end
    end
    ns.char.known[line] = set
    ns.char.scannedAt[line] = Prof.Skill(line)
    changed = true
  end
  if changed then ns.Fire("DataChanged", "recipes") end
  -- what each recipe needs nearby (Tanning Rack…), straight from the game
  if ns.Engine and ns.Engine.LearnStations then
    local mine = {}
    for _, id in ipairs(ids) do if ns.RecipeData[id] then mine[#mine + 1] = id end end
    pcall(ns.Engine.LearnStations, mine)
  end
end
Prof.ScanOpenProfession = ScanOpenProfession

local scanSoon = ns.Debounce(0.4, ScanOpenProfession)
Prof.windowOpen = false
ns.RegisterEvent("TRADE_SKILL_SHOW", function() Prof.windowOpen = true; scanSoon() end)
ns.RegisterEvent("TRADE_SKILL_LIST_UPDATE", scanSoon)
-- learning a recipe (from a pattern or a trainer) updates the lists right away
local function MarkLearned(spellID)
  local data = spellID and ns.RecipeData[spellID]
  if not data then return false end
  local set = ns.char.known[data.skillLine]
  if not set then return false end -- that profession's window hasn't been read yet
  if set[spellID] == nil then set[spellID] = -1 end -- color comes from the data until the window is read again
  ns.Fire("DataChanged", "recipes")
  return true
end
Prof.MarkLearned = MarkLearned

local function NeedRescan()
  ns.char.needsRescan = true
  ns.Fire("DataChanged", "recipes")
end

ns.RegisterEvent("NEW_RECIPE_LEARNED", function(_, spellID)
  if not MarkLearned(spellID) then NeedRescan() end
  scanSoon()
end)
ns.RegisterEvent("LEARNED_SPELL_IN_TAB", function(_, spellID) MarkLearned(spellID) end)

-- "You have learned how to create a new item: Crispy Bat Wing."
local LEARN_PATTERN = ERR_LEARN_RECIPE_S and ("^" .. ERR_LEARN_RECIPE_S:gsub("%%s", "(.-)"):gsub("%.$", "%%.?") .. "$")
ns.RegisterEvent("CHAT_MSG_SYSTEM", function(_, msg)
  msg = ns.Readable(msg)
  if not (LEARN_PATTERN and msg) then return end
  local name = msg:match(LEARN_PATTERN)
  if not name then return end
  for _, p in ipairs(Prof.List()) do
    local id = ns.RecipeNames[p.line] and ns.RecipeNames[p.line][name]
    if type(id) == "number" and MarkLearned(id) then return end
  end
  NeedRescan() -- learned something we couldn't place: ask for the window
end)
ns.RegisterEvent("TRADE_SKILL_CLOSE", function()
  Prof.windowOpen = false
  Prof.openLine = nil
  ns.Fire("DataChanged", "tradeskill")
end)

-- can we craft this profession's recipes right now? Its window must be open on a profession page —
-- not closed (the game keeps answering about the last profession) and not on the overview page (K).
function Prof.CanCraft(line)
  if not (line and Prof.windowOpen and Prof.openLine == line) then return false end
  local pf = _G.ProfessionsFrame
  local book = pf and type(pf.BookPage) == "table" and pf.BookPage.IsShown and pf.BookPage:IsShown()
  if book then return false end
  return true
end

-- spell that opens a profession's window
function Prof.SpellName(line)
  if line == 186 then return GetSpellInfo and GetSpellInfo(2656) or "Smelting" end
  local p = Prof.Get(line)
  return p and p.name or Prof.Name(line)
end
ns.RegisterEvent("SKILL_LINES_CHANGED", function() ns.Fire("DataChanged", "skill") end)

-- ---------------------------------------------------------------- read a trainer (confirmed trainer recipes)
local KINDS = { available = true, unavailable = true, used = true }

-- the trainer you're talking to right now: { line, services = { [spellID] = { index, kind, cost, skill } } }
Prof.trainer = nil

local function ScanTrainer()
  if not GetNumTrainerServices then return end
  local n = GetNumTrainerServices() or 0
  local added = 0
  local open = { services = {} }
  for i = 1, n do
    local values = { GetTrainerServiceInfo(i) }
    local name = values[1]
    local isRecipe, kind = false, nil
    for _, v in ipairs(values) do if type(v) == "string" and KINDS[v] then isRecipe, kind = true, v end end
    local skillName, skillRank = GetTrainerServiceSkillReq(i)
    local line = skillName and ns.ProfessionSkillLines[skillName]
    if isRecipe and name and line and ns.RecipeNames[line] then
      local spellID = ns.RecipeNames[line][name]
      if type(spellID) == "number" then
        ns.db.trainer[line] = ns.db.trainer[line] or {}
        ns.db.trainer[line][spellID] = { cost = GetTrainerServiceCost(i) or 0, skill = skillRank or 0, seen = time() }
        open.line = open.line or line
        open.services[spellID] = { index = i, kind = kind, cost = GetTrainerServiceCost(i) or 0, skill = skillRank or 0 }
        added = added + 1
      end
    end
  end
  if open.line and Prof.trainerShown then
    Prof.RememberTrainer(open.line)
    Prof.trainer = open
    ns.Fire("TrainerChanged", open.line)
  end
  if added > 0 then ns.Fire("DataChanged", "trainer") end
end

local function TrainerOpened()
  Prof.trainerShown = true
  -- Forever's services can arrive a moment after the window opens with no event
  C_Timer.After(0.2, ScanTrainer)
  C_Timer.After(0.6, ScanTrainer)
  C_Timer.After(1.5, ScanTrainer)
end
ns.RegisterEvent("TRAINER_SHOW", TrainerOpened)
ns.RegisterEvent("TRAINER_CLOSED", function()
  Prof.trainerShown = false
  if Prof.trainer then Prof.trainer = nil; ns.Fire("TrainerChanged", nil) end
end)

-- ---------------------------------------------------------------- where trainers stand (for "take me to a trainer")
-- Two sources: trainers you've talked to (remembered here, always works), and — only if Naowh Forever is
-- loaded — its town NPC list (read at runtime, never copied). { name, mapID, x, y } with x/y in 0–100.
local function PlayerSpot()
  local okm, map = pcall(C_Map.GetBestMapForUnit, "player")
  if not (okm and map) then return nil end
  local okp, pos = pcall(C_Map.GetPlayerMapPosition, map, "player")
  if not (okp and pos) then return map end
  local x, y = pos:GetXY()
  return map, x and x * 100, y and y * 100
end

function Prof.RememberTrainer(line)
  local name = UnitName and UnitName("npc")
  local map, x, y = PlayerSpot()
  if not (name and map and x) then return end
  ns.db.trainerSpots = ns.db.trainerSpots or {}
  ns.db.trainerSpots[line] = ns.db.trainerSpots[line] or {}
  ns.db.trainerSpots[line][name] = { mapID = map, x = math.floor(x * 10 + 0.5) / 10, y = math.floor(y * 10 + 0.5) / 10,
    side = (UnitFactionGroup("player") or ""):sub(1, 1) }
end

-- "Enchanting" -> "enchant" (matches Enchanter / Enchanting Trainer), "Alchemy" -> "alchem", "Mining" -> "min"
local function Keyword(line)
  local n = (NAMES[line] or ""):lower()
  return (n:gsub("ing$", ""):gsub("ism$", ""):gsub("y$", ""))
end

function Prof.TrainerSpots(line)
  local list, seen = {}, {}
  local me = (UnitFactionGroup("player") or ""):sub(1, 1)
  for name, t in pairs(ns.db.trainerSpots and ns.db.trainerSpots[line] or {}) do
    if t.side == nil or t.side == "" or t.side == me then
      list[#list + 1] = { name = name, mapID = t.mapID, x = t.x, y = t.y, visited = true }; seen[name] = true
    end
  end
  local key = Keyword(line)
  local naowh = _G.NaowhForever
  if key ~= "" and type(naowh) == "table" and type(naowh.TownNPCs) == "table" then
    for mapID, npcs in pairs(naowh.TownNPCs) do
      if type(npcs) == "table" then
        for _, n in ipairs(npcs) do
          -- { x, y, category, name, title, class, factions, npcID }
          if type(n) == "table" and n[3] == "profession" and type(n[5]) == "string" and n[5]:lower():find(key, 1, true)
            and type(n[4]) == "string" and not seen[n[4]] and (type(n[7]) ~= "string" or n[7]:find(me, 1, true)) then
            list[#list + 1] = { name = n[4], title = n[5], mapID = mapID, x = n[1], y = n[2] }; seen[n[4]] = true
          end
        end
      end
    end
  end
  return list
end

-- where a map spot sits in the world: continent + world x/y (so spots on different maps can be compared)
local function World(mapID, x, y)
  if not (C_Map.GetWorldPosFromMapPos and CreateVector2D) then return nil end
  local ok, cont, pos = pcall(C_Map.GetWorldPosFromMapPos, mapID, CreateVector2D(x / 100, y / 100))
  if not (ok and cont and pos) then return nil end
  local wx, wy = pos:GetXY()
  return cont, wx, wy
end

-- the closest trainer for a profession: same continent by real distance; your zone first if that can't be measured
function Prof.NearestTrainer(line)
  local list = Prof.TrainerSpots(line)
  if #list == 0 then return nil end
  local map, px, py = PlayerSpot()
  local pc, pwx, pwy
  if map and px then pc, pwx, pwy = World(map, px, py) end
  local best, bestD
  for _, t in ipairs(list) do
    local d
    local c, wx, wy = World(t.mapID, t.x, t.y)
    if pc and c then
      d = (c == pc) and math.sqrt((wx - pwx) ^ 2 + (wy - pwy) ^ 2) or (1e9 + math.sqrt(wx * wx + wy * wy))
    elseif t.mapID == map and px then
      d = math.sqrt((t.x - px) ^ 2 + (t.y - py) ^ 2)
    else
      d = 2e9
    end
    if t.visited then d = d * 0.999 end -- a trainer you've used wins a tie
    if not bestD or d < bestD then best, bestD = t, d end
  end
  return best
end

-- learn a recipe from the open trainer (one click = one recipe)
function Prof.Learn(spellID)
  local t = Prof.trainer
  local s = t and t.services[spellID]
  if not s or s.kind ~= "available" or not BuyTrainerService then return false end
  if GetMoney and GetMoney() < (s.cost or 0) then
    ns.Print("Not enough gold to learn that: it costs " .. ns.FormatMoney(s.cost) .. ".")
    return false
  end
  BuyTrainerService(s.index)
  return true
end
ns.RegisterEvent("TRAINER_UPDATE", ns.Debounce(0.3, ScanTrainer))

function Prof.TrainerInfo(line, spellID)
  return ns.db.trainer[line] and ns.db.trainer[line][spellID]
end
