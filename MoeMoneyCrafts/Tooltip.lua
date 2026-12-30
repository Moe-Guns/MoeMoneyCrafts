-- Moe Money Crafts — adds craft cost and profit to the tooltip of any item a recipe makes.
local _, ns = ...
local Tip = {}
ns.Tooltip = Tip

-- the big line: PROFIT +1g 20s each (green) / LOSS -35s each (red), in the tooltip's header font so it
-- stands out at a glance; the font goes back to normal when the tooltip is reused
local bigLines = {} -- [tooltip] = its big lines (closing one tooltip leaves another one's alone)
function Tip.Headline(tooltip, profit, each, tag)
  if not (tooltip and profit) then return end
  local good = profit >= 0
  local Money = ns.FormatMoney
  -- the color is in the text itself: switching to the header font resets a line's color (it came out white)
  local r, g, b = good and 0.25 or 1, good and 0.95 or 0.3, good and 0.35 or 0.3
  local hex = good and "|cff40f259" or "|cffff4d4d"
  local text = hex .. (good and "PROFIT  +" or "LOSS  -") .. Money(math.abs(profit)) .. (each and "  each" or "") .. "|r"
  -- the market tag (Stable / Swings / Falling / Rising) sits on the right of the same line
  if tag then tooltip:AddDoubleLine(text, tag, r, g, b, 1, 1, 1) else tooltip:AddLine(text, r, g, b) end
  Tip.MakeBig(tooltip, r, g, b)
end

-- the line just added, in the tooltip's header font (back to normal when the tooltip is reused)
function Tip.MakeBig(tooltip, r, g, b)
  local name = tooltip.GetName and tooltip:GetName()
  local fs = name and _G[name .. "TextLeft" .. tooltip:NumLines()]
  if fs and fs.SetFontObject and GameTooltipHeaderText then
    fs:SetFontObject(GameTooltipHeaderText)
    if fs.SetTextColor then fs:SetTextColor(r, g, b) end
    bigLines[tooltip] = bigLines[tooltip] or {}
    table.insert(bigLines[tooltip], fs)
    if not Tip.hooked then
      Tip.hooked = {}
    end
    if not Tip.hooked[tooltip] and tooltip.HookScript then
      Tip.hooked[tooltip] = true
      tooltip:HookScript("OnTooltipCleared", function()
        for _, f in ipairs(bigLines[tooltip] or {}) do
          if f.SetFontObject and GameTooltipText then f:SetFontObject(GameTooltipText) end
        end
        bigLines[tooltip] = nil
      end)
    end
  end
end

-- how many of the item a pattern makes are on the AH: live if you just looked, else your last scan
function Tip.Listed(itemID)
  local L = ns.AH and ns.AH.ladders and ns.AH.ladders[itemID]
  if L and L.tiers and (time() - (L.time or 0)) <= 120 then
    local n, cheapest = 0, nil
    for _, t in ipairs(L.tiers) do n = n + (t.qty or 0); cheapest = cheapest and math.min(cheapest, t.price) or t.price end
    return n, cheapest, true
  end
  local p = ns.Prices.Get(itemID)
  if p then return p.listed, p.latest, false end
end

-- itemID -> { spellID, ... } for every recipe that makes it
local makers
local function Makers()
  if makers then return makers end
  makers = {}
  for spellID, data in pairs(ns.RecipeData) do
    local out = data.output and data.output.itemID
    if out and ns.Thresholds[spellID] then
      makers[out] = makers[out] or {}
      table.insert(makers[out], spellID)
    end
  end
  return makers
end

-- pattern / recipe item -> spellID (so hovering a pattern shows what crafting its item earns)
local patterns
local function PatternSpell(itemID)
  if not patterns then
    patterns = {}
    for spellID, sc in pairs(ns.RecipeScrolls or {}) do
      if type(sc) == "table" and sc[1] and ns.RecipeData[spellID] then patterns[sc[1]] = spellID end
    end
  end
  return patterns[itemID]
end

-- the recipe to show: one you know (any of your characters' data on this one), else the first
local function PickRecipe(itemID)
  local list = Makers()[itemID]
  if not list then return nil end
  for _, spellID in ipairs(list) do
    local line = ns.RecipeData[spellID].skillLine
    if ns.Professions.KnownDifficulty(line, spellID) ~= nil then return spellID, line, true end
  end
  local spellID = list[1]
  return spellID, ns.RecipeData[spellID].skillLine, false
end

-- the tooltip in sections, always in the same order: headline, Profit, Market, Your sales, then what
-- you have and the next step
local GOLD = { 0.89, 0.71, 0.29 }
local function Section(tt, title)
  tt:AddLine(" ")
  tt:AddLine(title, GOLD[1], GOLD[2], GOLD[3])
end
local function Line(tt, left, right, r, g, b)
  tt:AddDoubleLine("  " .. left, right, 0.85, 0.85, 0.85, r or 1, g or 1, b or 1)
end
local RED, GREEN, DIM = { 0.92, 0.38, 0.38 }, { 0.4, 0.82, 0.48 }, { 0.6, 0.6, 0.6 }

-- what this item has made you over all your sales (Journalator): everything they brought in after the 5% cut,
-- minus the mats for that many at today's prices (what you paid back then isn't recorded). nil without sales.
function Tip.Earned(row)
  local s = row and row.sale
  if not (s and s.sold and s.sold > 0 and s.mean and row.cost) then return nil end
  local gross = s.soldValue or (s.mean * s.sold)
  local count = s.soldCount or s.sold
  return gross * ns.AH_CUT - count * row.cost / (row.yield or 1), count
end
-- the big green/red line at the top of Profit: "EARNED SO FAR  +27s 21c   (13 sold)"
function Tip.EarnedLine(tt, row)
  -- only for things you make: leather you bought and sold on never "earned" minus the mats of a recipe
  if row.itemID and (Tip.AsItem(row) or not (row.known or ns.Sales.KnownOutputs()[row.itemID])) then return end
  local earned, count = Tip.Earned(row)
  if not earned then return end
  local good = earned >= 0
  local hex = good and "|cff40f259" or "|cffff4d4d"
  tt:AddLine(hex .. "EARNED SO FAR  " .. (good and "+" or "-") .. ns.FormatMoney(math.abs(earned)) .. "|r  |cff9a9da4(" .. count .. " sold)|r",
    good and 0.25 or 1, good and 0.95 or 0.3, good and 0.35 or 0.3)
  Tip.MakeBig(tt, good and 0.25 or 1, good and 0.95 or 0.3, good and 0.35 or 0.3)
end

-- Is making it beside the point? A recipe you don't know that wouldn't pay, or a crafting mat that costs more to
-- make than it sells for: its tooltip is about the item in your hand (sell it, or craft something with it), not
-- about making it. (Rugged Leather said LOSS, CRAFT IT and "don't make more" at once — Moe, 2026-12-28)
function Tip.AsItem(row)
  if row.noItem or not row.itemID or (row.profit and row.profit >= 0) then return false end
  return not row.known or ns.Sales.IsMat(row.itemID)
end

-- Your sales: your own record (Journalator) + what you hold (unless noStock: the tooltip ends with that).
-- Skipped when there's nothing to say.
local function SalesSection(tt, row, noStock)
  if row.noItem then return end
  local S = ns.Sales
  local s = row.sale
  local st = row.itemID and not noStock and S.Stock(row.itemID) or { total = 0 }
  local r = row.itemID and S.Recent(row.itemID)
  local fate = S.Fate(row.itemID, s)
  if not s and st.total == 0 and not fate.pct then return end
  Section(tt, "Your sales")
  for _, l in ipairs(S.FateLines(fate, s)) do Line(tt, l[1], l[2]) end
  if s then
    if s.mean then Line(tt, "Your average", ns.FormatMoney(s.mean, true)) end
  end
  if r and r.lastSold then
    Line(tt, "Last sold", ns.FormatAgo(time() - r.lastSold) .. (r.soldWeek > 0 and ("  · " .. r.soldWeek .. " this week") or ""))
  end
  if st.total > 0 then Line(tt, "Your stock", st.total .. "  |cff9a9da4(" .. S.StockDetail(st) .. ")|r") end
end

-- Market: the AH now, this week, and normally
local function MarketSection(tt, itemID)
  local p = ns.Prices.Get(itemID)
  if not p then return end
  local M = function(c) return ns.FormatMoney(c, true) end
  Section(tt, "Market")
  Line(tt, "Now", M(p.latest) .. (p.listed and (" · " .. p.listed .. " listed") or ""))
  if p.weekDays and p.weekDays >= 2 and p.weekLow then
    local tr = p.trend and p.trend ~= "steady" and ("  · " .. (p.trend == "falling" and "|cffeb6161falling|r" or "|cff8cbfffrising|r")) or ""
    Line(tt, "This week", (p.weekLow == p.weekHigh and M(p.weekLow) or (M(p.weekLow) .. "–" .. M(p.weekHigh))) .. tr)
  end
  if (p.days or 0) >= 3 then
    Line(tt, "Usual", M(p.typical) .. (p.usualListed and (" · ~" .. math.floor(p.usualListed + 0.5) .. " listed") or ""))
  end
  local u = ns.Sales.Undercut(itemID)
  if u then Line(tt, "Undercut", "yours " .. M(u.unit) .. " · lowest " .. M(u.lowest), RED[1], RED[2], RED[3]) end
end

-- the end of the tooltip, the same as a recipe card's: in stock, next step, vendor price. No price to post at: you
-- pick that when you're there (Moe, 2026-12-29). into: what the big line says to make from it, if it does.
local function StockLines(tt, row, into)
  ns.UI.AddStockLines(tt, row, into)
  local de = ns.Sales.Disenchant(row.itemID)
  if de and not de.can and de.value > 0 then
    tt:AddLine("Disenchant ≈ " .. ns.FormatMoney(de.value, true) .. (de.unpriced and "+" or "") .. " (no enchanter)", DIM[1], DIM[2], DIM[3])
  end
end
Tip.SalesSection, Tip.MarketSection = SalesSection, MarketSection
Tip.PickRecipe = PickRecipe -- (the recipe that makes an item: one you know first)

-- what disenchanting it is worth: each mat's chance × average count × its last known price (after the 5% cut),
-- added up, and the mats one per line. nil if it can't be disenchanted.
function Tip.DisenchantLines(tt, itemID, withHeader)
  local de = ns.Sales.Disenchant(itemID)
  if not de then return nil end
  local M = function(c) return ns.FormatMoney(c, true) end
  if withHeader then tt:AddLine("Moe Money Crafts", GOLD[1], GOLD[2], GOLD[3]) end
  tt:AddDoubleLine("  Disenchant (avg, after cut)", "≈ " .. M(de.value) .. (de.unpriced and "+" or ""), 0.85, 0.85, 0.85, 1, 1, 1)
  for _, m in ipairs(de.mats) do
    local n = m.min == m.max and tostring(m.min) or (m.min .. "–" .. m.max)
    local name = ns.UI.Kit.ItemName(m.id)
    tt:AddDoubleLine("    " .. math.floor(m.chance * 100 + 0.5) .. "%  " .. n .. " " .. name,
      m.price and ("@ " .. M(m.price) .. (m.flooded and "  |cffeb6161flooded|r" or "")) or "|cff9a9da4no price yet|r",
      0.7, 0.7, 0.7, 0.7, 0.7, 0.7)
  end
  if not de.mine then tt:AddLine("    You have no enchanter on this character.", 0.6, 0.6, 0.6) end
  return de
end

-- the best thing to do with one: sell on the AH (lower of now / usual, after the cut), disenchant (average,
-- after the cut) or vendor — one big line, the winner first
-- How likely a listing of THIS item sells, from your own record of it (Journalator keeps "of the Wolf" versions apart):
-- (sold + ½) ÷ (sold + expired + 1) — no record = a coin flip, 0 sold / 4 expired = 1 in 10.
-- With no record: gear is a coin flip (who wants it depends on its stats); stackable goods like cloth and herbs
-- nearly always sell at the going price, so they start at 9 in 10.
function Tip.SellOdds(itemID, link)
  local name = type(link) == "string" and link:match("%[(.-)%]") or ns.GetItemInfo(itemID)
  local s = name and ns.Sales.GetByName and ns.Sales.GetByName(name)
  local sold, failed = s and s.sold or 0, s and s.failed or 0
  local classID = C_Item and C_Item.GetItemInfoInstant and select(6, C_Item.GetItemInfoInstant(itemID))
  local gear = classID == 2 or classID == 4
  local prior = gear and 0.5 or 0.9
  return (sold + prior) / (sold + failed + 1), sold, failed, gear
end

-- The best thing to do with one: sell on the AH, disenchant (any character's enchanter) or vendor.
-- The AH is weighed by its odds: a listing sells (price after the cut) or comes back (deposit lost, then the next best
-- thing) — so an item that keeps expiring stops winning. Armor nobody would buy (Tip reason "few buyers") needs the AH to
-- pay 3× the next best thing. One big line for the winner, one colored line for why.
Tip.FEW_BUYERS_MARGIN = 3
Tip.DEAD_AFTER = 3
-- Turn it into something you can make: of the recipes THIS character knows that use this item, the one that gets
-- the most out of each one (what the product sells for, after the cut, minus the recipe's other mats, per one of
-- these). nil if none. { spellID, line, name, each = value per one of this item, qty = how many one craft uses }
local intoCache, intoGen = {}, nil
function Tip.CraftInto(itemID)
  if not (itemID and ns.char and ns.char.known) then return nil end
  if intoGen ~= ns.Engine.gen then intoCache, intoGen = {}, ns.Engine.gen end -- any price changed: work it out again
  local key = itemID
  local hit = intoCache[key]
  if hit and GetTime() - hit.t < 30 then return hit.v or nil end
  local best
  for line, set in pairs(ns.char.known) do
    do
      for spellID in pairs(set) do
        local d = ns.RecipeData[spellID]
        -- a craft on a long cooldown (the Salt Shaker, transmutes, Mooncloth) makes one now and then: never what to
        -- do with a whole stack (18 Deeprock Salt said "14g 24s each")
        local slow = ns.CooldownCrafts and (ns.CooldownCrafts[spellID] or 0) >= 1
        if not slow and d and type(d.output) == "table" and d.output.itemID and d.output.itemID ~= itemID then
          local q
          for _, r in ipairs(d.reagents or {}) do if r.itemID == itemID then q = r.quantity end end
          if q then
            local ok, row = pcall(ns.Engine.Row, line, spellID, ns.Professions.Skill(line) or 0)
            if ok and row and row.value and row.value > 0 and not row.noItem then
              local others, missing = 0, false
              for _, m in ipairs(row.mats or {}) do
                if m.itemID ~= itemID then if m.unit then others = others + m.unit * m.qty else missing = true end end
              end
              if not missing then
                local each = (row.value - others - (row.stationEach or 0) * (row.yield or 1)) / q
                if not best or each > best.each then
                  best = { spellID = spellID, line = line, each = each, qty = q, name = ns.Engine.RecipeName(row) or "?",
                    product = row.itemID, slow = row.sale and row.sale.status == "slow" or nil }
                end
              end
            end
          end
        end
      end
    end
  end
  intoCache[key] = { t = GetTime(), v = best or false }
  return best
end

-- a vendor price the game hasn't loaded yet: ask for it, and draw the tooltip again once it's here
function Tip.Await(tt, itemID, own)
  if ns.Prices.VendorSell(itemID) ~= nil or not (C_Item and C_Item.RequestLoadItemDataByID) then return end
  Tip.waiting = { id = itemID, tt = tt, owner = tt.GetOwner and tt:GetOwner() or nil, own = own }
  pcall(C_Item.RequestLoadItemDataByID, itemID)
end
ns.RegisterEvent("GET_ITEM_INFO_RECEIVED", function(_, itemID)
  local w = Tip.waiting
  if not w or w.id ~= itemID then return end
  Tip.waiting = nil
  if InCombatLockdown() or not w.owner or not w.tt:IsShown() or w.tt:GetOwner() ~= w.owner then return end
  if w.own then
    local enter = w.owner.GetScript and w.owner:GetScript("OnEnter")
    if enter then pcall(enter, w.owner) end
  elseif w.tt.RefreshData then pcall(w.tt.RefreshData, w.tt) end
end)

-- the same big line for something you can make: the recipe list's own answer (Sales.Advice), so both say the same
function Tip.BestMade(tt, row)
  local a = ns.Sales.Advice(row)
  local opts = {}
  -- (the same price as "Sells for" and the recipe list: the lower of now and usual, not just today's)
  local p = row.itemID and ns.Prices.Get(row.itemID)
  local net = a and a.ahNet and (p and p.sell and p.sell * ns.AH_CUT - (a.depositLoss or 0) or a.ahNet)
  if net then opts[#opts + 1] = { k = "ah", v = net, text = "SELL ON AH", next = "AH ", c = { 0.25, 0.95, 0.35 } } end
  if a and a.vendor > 0 then opts[#opts + 1] = { k = "vendor", v = a.vendor, text = "VENDOR IT", next = "vendor ", c = { 1, 0.82, 0.3 } } end
  if a and a.de and a.de.can then opts[#opts + 1] = { k = "de", v = a.de.value, text = "DISENCHANT", next = "disenchant ", c = { 0.75, 0.55, 1 } } end
  local into = Tip.CraftInto(row.itemID)
  if into and into.each > 0 and not into.slow then
    opts[#opts + 1] = { v = into.each, text = into.line == 185 and "COOK IT" or "CRAFT IT", next = "make it ", c = { 0.35, 0.85, 1 }, into = into }
  end
  if #opts == 0 then return nil end
  table.sort(opts, function(x, y) return x.v > y.v end)
  -- a near tie between selling, vendoring and disenchanting goes the way "Next step" says (a copper apart either way)
  local key = a and a.best
  if opts[2] and not opts[1].into and opts[1].k ~= key and opts[2].k == key and opts[1].v - opts[2].v < 2 then opts[1], opts[2] = opts[2], opts[1] end
  local best, other = opts[1], opts[2]
  if best.v <= 0 then return nil end
  if other and other.v <= 0 then other = nil end -- (one that loses money is no runner-up)
  local M = function(c) return ns.FormatMoney(c, true) end
  local c = best.c
  tt:AddDoubleLine(string.format("|cff%02x%02x%02x", c[1] * 255, c[2] * 255, c[3] * 255) .. best.text .. "  " .. M(best.v) .. (best.into and " each" or "") .. "|r",
    other and ("|cff9a9da4next: " .. other.next .. M(other.v) .. "|r") or "", c[1], c[2], c[3], 0.75, 0.75, 0.75)
  Tip.MakeBig(tt, c[1], c[2], c[3])
  if best.into then tt:AddLine("  » " .. best.into.name .. (best.into.qty > 1 and (" (" .. best.into.qty .. " per craft)") or ""), 0.35, 0.85, 1, true) end
  return best.into and "craft" or a.best
end

-- craft it, or sell the mats you have: one line, only when you own some of them
function Tip.CraftOrSell(tt, row)
  local sells, gain, all = ns.Engine.CraftOrSell(row)
  if not sells then return end
  local M = function(c) return ns.FormatMoney(c, true) end
  local good = gain > 0
  tt:AddLine("Your mats" .. (all and "" or " so far") .. " would sell for " .. M(sells) .. ". "
    .. (good and ("Crafting makes " .. M(gain) .. " more.") or gain > -1 and "Crafting makes no more than that." or ("Selling them makes " .. M(-gain) .. " more.")),
    good and GREEN[1] or RED[1], good and GREEN[2] or RED[2], good and GREEN[3] or RED[3], true)
end

-- short = only the big line (our own windows)
function Tip.BestUse(tt, itemID, de, p, bound, link, short)
  p = p or ns.Prices.Get(itemID)
  local M = function(c) return ns.FormatMoney(c, true) end
  local vendor = ns.Prices.VendorSell(itemID) or 0
  local deV = (de and de.value > 0 and not de.unpriced) and de.value or nil
  local fallback = math.max(vendor, deV or 0)
  local net = (not bound) and p and p.sell and p.sell * ns.AH_CUT or nil
  local odds, sold, failed, gear = Tip.SellOdds(itemID, link)
  local few = (not bound) and net and ns.Engine.FewBuyers and ns.Engine.FewBuyers(itemID, link) or nil
  -- 3+ listings of it came back and none sold: the AH price isn't one anyone pays — stop suggesting it
  local dead = (not bound) and net and failed >= Tip.DEAD_AFTER and sold == 0
  local opts = {}
  if net and not dead then
    local dep = ns.Sales.Deposit(itemID) or 0
    local ev = odds * net + (1 - odds) * (fallback - dep)
    opts[#opts + 1] = { k = "ah", v = ev, show = net, text = "SELL ON AH" }
  end
  if deV then opts[#opts + 1] = { k = "de", v = deV, show = deV, text = "DISENCHANT" } end
  if vendor > 0 then opts[#opts + 1] = { k = "vendor", v = vendor, show = vendor, text = "VENDOR IT" } end
  -- make something from it (a recipe you know): worth it when that beats selling it as it is
  local into = Tip.CraftInto(itemID) -- (a soulbound mat can still be crafted)
  if into and into.each > 0 and not into.slow then
    local word = into.line == 185 and "COOK IT" or "CRAFT IT"
    opts[#opts + 1] = { k = "craft", v = into.each, show = into.each, text = word, into = into }
  end
  if #opts == 0 then return nil end -- (one way to sell it is still an answer)
  table.sort(opts, function(a, b) return a.v > b.v end)
  local best = opts[1]
  local held = false -- the AH won on paper but few would buy it: not by 3×, so the next best thing
  if best.k == "ah" and few and opts[2] and best.v < Tip.FEW_BUYERS_MARGIN * opts[2].v then
    table.remove(opts, 1); table.insert(opts, 2, best); best = opts[1]; held = true
  end
  local next = opts[2]
  local col = { ah = { 0.25, 0.95, 0.35 }, de = { 0.75, 0.55, 1 }, vendor = { 1, 0.82, 0.3 }, craft = { 0.35, 0.85, 1 } }
  local c = col[best.k]
  local hex = string.format("|cff%02x%02x%02x", c[1] * 255, c[2] * 255, c[3] * 255)
  local right = ""
  if next then
    local nv = next.k == "ah" and next.show or next.v
    right = (next.k == "ah" and ("AH " .. M(nv)) or next.k == "de" and ("disenchant " .. M(nv)) or next.k == "craft" and ("make it " .. M(nv)) or ("vendor " .. M(nv)))
  elseif dead then right = "AH " .. M(net) .. " (not selling)" end
  tt:AddDoubleLine(hex .. best.text .. "  " .. M(best.show) .. (best.k == "craft" and " each" or "") .. "|r", right ~= "" and ("|cff9a9da4next: " .. right .. "|r") or "", c[1], c[2], c[3], 0.75, 0.75, 0.75)
  Tip.MakeBig(tt, c[1], c[2], c[3])
  if short then return best.k, held and "few" or nil end
  -- what to make, and by how much it beats the next best way
  local craftOpt
  for _, o in ipairs(opts) do if o.k == "craft" then craftOpt = o end end
  if craftOpt then
    local into = craftOpt.into
    if best.k == "craft" then
      local gain = next and (into.each - (next.k == "ah" and next.show or next.v)) or nil
      tt:AddLine("  » " .. into.name .. (into.qty > 1 and (" (" .. into.qty .. " per craft)") or "") .. (gain and gain > 0 and ("  |cff66d17a+" .. M(gain) .. " each over " .. (next.k == "ah" and "the AH" or next.k == "de" and "disenchanting" or "vendoring") .. "|r") or "")
        .. "  |cff9a9da4· you know it|r", 0.35, 0.85, 1, true)
    else
      tt:AddLine("  Making " .. into.name .. " gets " .. M(into.each) .. " each — less than " .. (best.k == "ah" and "the AH" or best.k == "de" and "disenchanting" or "vendoring") .. ".", 0.6, 0.6, 0.6, true)
    end
  end
  -- why, in color: what decided it (glance at this when the advice surprises you)
  local why, wc
  if bound then why, wc = "Soulbound — it can't go on the AH.", { 0.6, 0.6, 0.6 }
  elseif held or (few and best.k ~= "ah") then why, wc = "Few buyers: " .. few .. ".", { 0.92, 0.38, 0.38 }
  elseif dead then why, wc = "Expired " .. failed .. "× on you, never sold — that AH price isn't selling.", { 0.96, 0.6, 0.25 }
  elseif failed > 0 and sold == 0 then why, wc = "Expired " .. failed .. "× on you, never sold — the AH odds are low.", { 0.96, 0.6, 0.25 }
  elseif failed > 0 and best.k ~= "ah" then why, wc = "Sold " .. sold .. ", expired " .. failed .. " — not worth the deposit risk.", { 0.96, 0.6, 0.25 }
  elseif best.k == "ah" and sold > 0 then why, wc = "Sells: " .. sold .. " sold, " .. failed .. " expired.", { 0.4, 0.82, 0.48 }
  elseif best.k == "ah" and gear then why, wc = "No sales of this one yet — counted as a 50/50 listing.", { 0.6, 0.6, 0.6 } end
  if why then tt:AddLine("  " .. why, wc[1], wc[2], wc[3], true) end
  if best.k == "de" and de and not de.mine then tt:AddLine("  (needs an enchanter — mail it to one)", 0.6, 0.6, 0.6) end
  return best.k, held and "few" or nil
end

-- itemID: an item (or a pattern); recipeSpell: a recipe link someone sent you ([Tailoring: Green Woolen Bag])
local function Add(tooltip, itemID, recipeSpell, link, bound)
  if ns.db.tooltip == false or Tip.suppress or not (itemID or recipeSpell) then return end
  Tip.waiting = nil
  if itemID and not recipeSpell then Tip.Await(tooltip, itemID) end
  local spellID, line, known, pattern
  if recipeSpell then
    spellID, pattern = recipeSpell, true
    line = ns.RecipeData[spellID].skillLine
    known = ns.Professions.KnownDifficulty(line, spellID) ~= nil
    itemID = ns.RecipeData[spellID].output and ns.RecipeData[spellID].output.itemID
  else
    spellID, line, known = PickRecipe(itemID)
    pattern = false
  end
  if not spellID then
    spellID = PatternSpell(itemID)
    if not spellID then
      -- not something you craft: the market read, and what disenchanting it is worth (if it can be)
      -- gear with a random "of the …" suffix: the price of THIS version, not the cheapest of all of them
      local vkey = ns.Prices.VariantKey(link)
      local p = vkey and ns.Prices.Get(itemID, vkey) or ns.Prices.Get(itemID)
      local mt = ns.Prices.MarketText(p)
      if mt then tooltip:AddDoubleLine("|cffe2b54aMoe Money Crafts|r market" .. (vkey and p and "  |cff9a9da4(this version)|r" or ""), mt, 1, 1, 1, 1, 1, 1) end
      -- the best of selling it on the AH, disenchanting it (any character's enchanter) or vendoring it
      local de = ns.Sales.Disenchant(itemID)
      local hasVendor = (ns.Prices.VendorSell(itemID) or 0) > 0
      if not mt and (de or hasVendor) then tooltip:AddLine("Moe Money Crafts", GOLD[1], GOLD[2], GOLD[3]) end
      local best = Tip.BestUse(tooltip, itemID, de, p, bound, link)
      if de then Tip.DisenchantLines(tooltip, itemID, false) end
      if mt or de or best then tooltip:Show() end
      return
    end
    pattern = true
    line = ns.RecipeData[spellID].skillLine
    known = ns.Professions.KnownDifficulty(line, spellID) ~= nil
  end
  local ok, row = pcall(ns.Engine.Row, line, spellID, ns.Professions.Skill(line) or 0)
  if not ok or not row then return end
  local K = ns.UI.Kit
  local yield = row.yield or 1
  local showMarket = not pattern or recipeSpell -- hovering a pattern: its item's market isn't what you're hovering
  local ends = showMarket and not bound and row.itemID and not row.noItem -- ends with in stock / next step / vendor price
  tooltip:AddLine(" ")
  if pattern then
    tooltip:AddLine("Moe Money Crafts — crafting " .. (ns.Engine.RecipeName(row) or "this") ..
      (known and "  |cff66d17a(you know it)|r" or ""), GOLD[1], GOLD[2], GOLD[3], true)
  else
    tooltip:AddLine("Moe Money Crafts" .. (known and "" or "  |cff9a9da4(you don't know this recipe)|r"), GOLD[1], GOLD[2], GOLD[3])
  end
  -- a mat, or something you can't make that wouldn't pay: what to do with the ones you have
  if not pattern and Tip.AsItem(row) then
    Tip.BestUse(tooltip, itemID, ns.Sales.Disenchant(itemID), nil, bound, link)
    if known and row.cost then
      tooltip:AddLine("  Making it loses " .. ns.FormatMoney(-row.profit / yield, true) .. " each (mats " .. ns.FormatMoney(row.cost / yield, true) .. ").", 0.6, 0.6, 0.6, true)
    end
    MarketSection(tooltip, itemID)
    SalesSection(tooltip, row)
    local scan = ns.Prices.LastScanTime()
    if scan then tooltip:AddLine(" "); tooltip:AddLine("Prices from scan " .. ns.FormatAgo(time() - scan), 0.6, 0.6, 0.6) end
    tooltip:Show()
    return
  end
  if row.missing or not row.cost then
    tooltip:AddLine("Craft cost: some mats aren't priced yet", 0.6, 0.6, 0.6)
    local use = not pattern and not bound and Tip.BestMade(tooltip, row) or nil
    if showMarket and itemID then MarketSection(tooltip, itemID) end
    SalesSection(tooltip, row, ends)
    if ends then StockLines(tooltip, row, use == "craft" and Tip.CraftInto(row.itemID) or nil) end
    tooltip:Show()
    return
  end
  local each = row.cost / yield
  local extra = (row.stationEach or 0) / yield + (row.depositLoss or 0)
  local info = row.itemID and ns.Prices.Get(row.itemID)
  local stab = row.valueSrc ~= "vendor" and ns.Prices.Stability(info) or nil

  -- headline: PROFIT / LOSS each, with the market tag; when the price moves, the worst case this week
  if not row.noItem and row.unitValue then
    local profit = row.unitValue - each - extra
    Tip.Headline(tooltip, profit, true, stab and ns.Prices.STABILITY_TAG[stab])
    if stab and stab ~= "stable" and stab ~= "rising" and info.weekLow and info.weekLow * ns.AH_CUT < row.unitValue * 0.97 then
      local low = math.max(info.weekLow * ns.AH_CUT, ns.Prices.VendorSell(row.itemID) or 0) - each - extra
      tooltip:AddDoubleLine("  at the week's low (" .. ns.FormatMoney(info.weekLow, true) .. ")", K.SignedMoney(low),
        0.75, 0.75, 0.75, low >= 0 and GREEN[1] or RED[1], low >= 0 and GREEN[2] or RED[2], low >= 0 and GREEN[3] or RED[3])
    end
  end

  -- the one you're pointing at: sell, vendor, disenchant or make something from it
  local use = not pattern and not bound and not row.noItem and Tip.BestMade(tooltip, row) or nil
  if known then Tip.CraftOrSell(tooltip, row) end

  -- Profit: what it has made you so far (big), then a receipt per craft
  Section(tooltip, "Profit (per craft)")
  if not row.noItem then Tip.EarnedLine(tooltip, row) end
  if row.noItem then
    Line(tooltip, "Mats", K.Money(each))
    tooltip:Show()
    return
  end
  local src = ({ sold = "your avg sale", AH = "AH", vendor = "vendor" })[row.valueSrc] or "?"
  Line(tooltip, row.valueSrc == "vendor" and "Sells for (vendor)" or "Sells for (after 5% cut)", K.Money(row.unitValue) .. "  |cff9a9da4" .. src .. "|r")
  local anyLive = false
  for _, m in ipairs(row.mats or {}) do if ns.Engine.MatLive(m.itemID) then anyLive = true end end
  Line(tooltip, "Mats" .. (yield > 1 and (" (÷ " .. yield .. " made)") or ""), "-" .. K.Money(each) .. "  |cff9a9da4" .. (anyLive and "live AH" or "last scan") .. "|r", RED[1], RED[2], RED[3])
  if (row.depositLoss or 0) >= 0.5 then Line(tooltip, "Lost deposits", "-" .. K.Money(row.depositLoss) .. "  |cff9a9da4per sale|r", RED[1], RED[2], RED[3]) end
  if row.station then ns.UI.StationLines(tooltip, row) end
  if pattern and row.itemID then
    -- a pattern: the ITEM it makes, not the pattern itself
    local n, cheapest, live = Tip.Listed(row.itemID)
    Line(tooltip, "Item it makes, on the AH", (n and (n .. " listed") or "not on your scan")
      .. (cheapest and (" · cheapest " .. K.Money(cheapest)) or "") .. "  |cff9a9da4" .. (live and "live" or "last scan") .. "|r")
  end
  -- this one is soulbound: what's left is vendor or disenchant
  if showMarket and bound and row.itemID then Tip.BestUse(tooltip, row.itemID, ns.Sales.Disenchant(row.itemID), nil, true) end

  if showMarket then MarketSection(tooltip, itemID) end
  SalesSection(tooltip, row, ends)
  if ends then StockLines(tooltip, row, use == "craft" and Tip.CraftInto(row.itemID) or nil) end
  -- a pattern / recipe: which of your characters already know it, or could learn it
  if pattern then ns.UI.AddWhoKnows(tooltip, line, spellID) end
  local scan = ns.Prices.LastScanTime()
  if scan then tooltip:AddLine(" "); tooltip:AddLine("Prices from scan " .. ns.FormatAgo(time() - scan), 0.6, 0.6, 0.6) end
  tooltip:Show()
end

-- is the hovered item soulbound (its tooltip's first lines say so)?
local BOUND = { Soulbound = true, ["Account Bound"] = true, ["Warbound"] = true, ["Binds to Blizzard account"] = true }
function Tip.IsBound(lines)
  if type(lines) ~= "table" then return false end
  for i = 1, math.min(#lines, 6) do
    local t = lines[i] and lines[i].leftText
    if t and (BOUND[t] or t == ITEM_SOULBOUND or t == ITEM_ACCOUNTBOUND or t == ITEM_BNETACCOUNTBOUND) then return true end
  end
  return false
end

-- an error in our part of a tooltip never breaks the game's tooltip: it's only saved (ns.db.errors)
local function SafeAdd(...)
  local ok, err = pcall(Add, ...)
  if not ok then ns.Report("tooltip", err, true) end
end

local function Valid(tooltip)
  if tooltip == GameTooltip or tooltip == ItemRefTooltip then return true end
  return tooltip.IsForbidden and not tooltip:IsForbidden() and ((tooltip:GetName() or ""):match("^NotGameTooltip") ~= nil)
end

ns.On("Init", function()
  if TooltipDataProcessor and C_TooltipInfo and Enum.TooltipDataType then
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip, data)
      if not Valid(tooltip) then return end
      local info = tooltip.processingInfo
      if info and info.excludeLines then return end
      local itemID = data and data.id
      local link = data and data.hyperlink
      if not link and TooltipUtil and TooltipUtil.GetDisplayedItem then
        local ok, _, l = pcall(TooltipUtil.GetDisplayedItem, tooltip)
        link = ok and l or nil
      end
      if not itemID and link then itemID = tonumber(link:match("item:(%d+)")) end
      SafeAdd(tooltip, itemID, nil, link, Tip.IsBound(data and data.lines))
    end)
    -- recipe links ([Tailoring: Green Woolen Bag] in chat / someone's profession window) are spells
    if Enum.TooltipDataType.Spell then
      TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Spell, function(tooltip, data)
        if not Valid(tooltip) then return end
        local id = data and data.id
        if id and ns.RecipeData[id] and ns.Thresholds[id] then SafeAdd(tooltip, nil, id) end
      end)
    end
  else
    for _, tt in ipairs({ GameTooltip, ItemRefTooltip }) do
      if tt then
        tt:HookScript("OnTooltipSetItem", function(self)
          local _, link = self:GetItem()
          local lines = {}
          local name = self:GetName()
          for i = 1, math.min(self:NumLines() or 0, 6) do
            local fs = name and _G[name .. "TextLeft" .. i]
            lines[#lines + 1] = { leftText = fs and fs:GetText() }
          end
          SafeAdd(self, link and tonumber(link:match("item:(%d+)")), nil, link, Tip.IsBound(lines))
        end)
        pcall(tt.HookScript, tt, "OnTooltipSetSpell", function(self)
          local _, id = self:GetSpell()
          if id and ns.RecipeData[id] and ns.Thresholds[id] then SafeAdd(self, nil, id) end
        end)
      end
    end
  end
end)

ns.On("TooltipToggle", function()
  ns.db.tooltip = (ns.db.tooltip == false)
  ns.Print("Item tooltip info " .. (ns.db.tooltip and "on" or "off") .. ".")
end)
