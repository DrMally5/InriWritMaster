-- Inri's WritMaster
-- Cheapest-reputation planner for the Azeroth Commerce Authority / Durotar Supply and Logistics.
-- Prices come from Auctionator (optional). Everything is nil-safe when price data is missing.

local ADDON, WM = ...
_G.InriWritMaster = WM

local CALLER = "InriWritMaster"         -- Auctionator caller id
local GOLD = 10000
local floor, max, min, huge = math.floor, math.max, math.min, math.huge
local fmt = string.format
-- Separator dot. The default Cyrillic font has no U+00B7 (it shows as a square), so ruRU uses U+2219.
local SEP = (GetLocale and GetLocale() == "ruRU") and "\226\136\153" or "\194\183"
WM.SEP = SEP

---------------------------------------------------------------------------
-- Colours / theme
---------------------------------------------------------------------------
local C = {
  bg      = { 0.04, 0.04, 0.05, 0.94 },
  panel   = { 0.08, 0.075, 0.07, 0.95 },
  border  = { 0.55, 0.45, 0.25, 1 },
  line    = { 0.55, 0.45, 0.25, 0.35 },
  rowAlt  = { 1, 1, 1, 0.045 },
  hover   = { 0.83, 0.69, 0.22, 0.10 },
  sel     = { 0.83, 0.69, 0.22, 0.20 },
}
local HEX = { gold = "ffd4af37", white = "ffe8e8e8", grey = "ff8a8a8a", green = "ff55d455", red = "ffd45555",
              orange = "ffe0a040", blue = "ff70a8ff" }
local function col(c, s) return "|c" .. (HEX[c] or c) .. tostring(s) .. "|r" end

local function Print(...)
  local msg = strjoin(" ", tostringall(...))
  DEFAULT_CHAT_FRAME:AddMessage(col("gold", "WritMaster") .. ": " .. msg)
end

---------------------------------------------------------------------------
-- Saved variables
---------------------------------------------------------------------------
local DEFAULTS = {
  learned = {},        -- [questID] = {name, mapID, x, y}
  recipes = {},        -- [itemID] = {yield, {{reagentID, qty}, ...}}
  vendorCost = {},     -- [itemID] = favor cost seen at a vendor
  settings = { tier = "ALL", ownedOnly = false, hideDone = false, craftOnly = false, sort = "eff", sortAsc = false, autoAH = true, autoCamp = true, minimap = true, minimapAngle = 200, arrow = true, tooltips = true, tipShift = true, prof = "MINE", scale = 1, loginSummary = true, perDay = 10, preferTSM = false,
               vendorProf = 1 },
  pos = nil,
}
local CHAR_DEFAULTS = { known = {}, routeSkip = {}, view = {} }
-- list view settings kept per character (tab, filters, sort); everything else stays account-wide
local VIEW_KEYS = { "tier", "ownedOnly", "hideDone", "planOnly", "craftOnly", "sort", "sortAsc", "prof", "vendorProf" }    -- known: [itemID] = true for recipes this character knows; routeSkip: [questID] = expiry time

local function fill(dst, src)
  for k, v in pairs(src) do
    if type(v) == "table" then
      if type(dst[k]) ~= "table" then dst[k] = {} end
      fill(dst[k], v)
    elseif dst[k] == nil then
      dst[k] = v
    end
  end
  return dst
end

---------------------------------------------------------------------------
-- Approximate vendor buy prices for common crafting reagents (copper).
-- These are not on the AH, so craft costs use these. Edit if your vendor differs.
---------------------------------------------------------------------------
WM.VENDOR_REAGENTS = {
  [2320] = 10, [2321] = 100, [4291] = 300, [8343] = 400, [14341] = 500,     -- threads
  [3371] = 4, [3372] = 40, [8925] = 200, [18256] = 2000,                    -- vials
  [2880] = 100, [3466] = 200, [4289] = 50, [2324] = 25, [3857] = 500,       -- flux, salt, bleach, coal
  [6260] = 50, [2604] = 50, [4340] = 35, [2325] = 250, [6261] = 1000,       -- dyes
  [4342] = 2500, [4341] = 500, [2605] = 100, [10290] = 2500,
  [159] = 5, [17038] = 1000,
}

---------------------------------------------------------------------------
-- Lookups
---------------------------------------------------------------------------
WM.byQuest, WM.byWrit, WM.byItem = {}, {}, {}
for _, w in ipairs(WM.WRITS) do
  WM.byQuest[w.q] = w
  WM.byWrit[w.w] = w
  WM.byItem[w.i] = w
end

local GetItemInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
local function ItemName(id)
  if not id then return "?" end
  local name = GetItemInfo(id)
  if name then return name end
  if C_Item and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, id) end
  return nil
end
local function ItemLink(id)
  local _, link = GetItemInfo(id)
  return link
end
local function ItemIcon(id)
  if C_Item and C_Item.GetItemIconByID then
    local ok, icon = pcall(C_Item.GetItemIconByID, id)
    if ok and icon then return icon end
  end
  if GetItemIcon then return GetItemIcon(id) end
  return 134400
end

---------------------------------------------------------------------------
-- Money
---------------------------------------------------------------------------
local function Money(c, short)
  if not c then return col("grey", "—") end
  c = floor(c + 0.5)
  local g, s, cp = floor(c / GOLD), floor((c % GOLD) / 100), c % 100
  if g > 0 then
    if g >= 100 then return fmt("%s%s", col("white", g), col("gold", "g")) end
    return fmt("%s%s %s%s", col("white", g), col("gold", "g"), col("white", short and fmt("%02d", s) or s), col("ffc0c0c0", "s"))
  elseif s > 0 then
    return fmt("%s%s %s%s", col("white", s), col("ffc0c0c0", "s"), col("white", cp), col("ffb87333", "c"))
  end
  return fmt("%s%s", col("white", cp), col("ffb87333", "c"))
end
-- net cost after the writ's gold reward: a cost as usual, or a green "+" amount when the gold back is bigger
local function NetMoney(c, short)
  if not c then return col("grey", "—") end
  if c <= 0 then return col("green", "+") .. Money(-c, short) end
  return Money(c, short)
end
WM.NetMoney = NetMoney

---------------------------------------------------------------------------
-- Auctionator pricing (nil-safe)
---------------------------------------------------------------------------
local function HasAuctionator()
  return type(Auctionator) == "table" and type(Auctionator.API) == "table"
     and type(Auctionator.API.v1) == "table" and type(Auctionator.API.v1.GetAuctionPriceByItemID) == "function"
end
WM.HasAuctionator = HasAuctionator

local priceCache, priceCacheTime = {}, 0
-- TradeSkillMaster as a second price source
local function HasTSM()
  return type(TSM_API) == "table" and type(TSM_API.GetCustomPriceValue) == "function"
end
WM.HasTSM = HasTSM
local TSM_SOURCES = { "DBMinBuyout", "DBRecent", "DBMarket" }
local function TSMPrice(id)
  if not HasTSM() then return nil end
  for _, src in ipairs(TSM_SOURCES) do
    local ok, v = pcall(TSM_API.GetCustomPriceValue, src, "i:" .. id)
    if ok and type(v) == "number" and v > 0 then return v end
  end
end
local function AuctionatorPrice(id)
  if not HasAuctionator() then return nil end
  local ok, p = pcall(Auctionator.API.v1.GetAuctionPriceByItemID, CALLER, id)
  if ok and type(p) == "number" and p > 0 then return p end
end

local function AuctionatorAge(id)
  if not HasAuctionator() or type(Auctionator.API.v1.GetAuctionAgeByItemID) ~= "function" then return nil end
  local ok, d = pcall(Auctionator.API.v1.GetAuctionAgeByItemID, CALLER, id)
  if ok and type(d) == "number" then return d end
end

-- WritMaster's own prices, from its built-in scan (for players without Auctionator). Account-wide,
-- per realm and faction, because Alliance and Horde have separate auction houses.
local function Today() return floor(time() / 86400) end
local function OwnKey()
  local f = UnitFactionGroup and UnitFactionGroup("player")
  return (GetRealmName and GetRealmName() or "?") .. "-" .. (f == "Horde" and "Horde" or "Alliance")
end
WM.OwnKey = OwnKey
local function OwnTable()
  if not WM.db then return nil end
  WM.db.prices = WM.db.prices or {}
  local k = OwnKey()
  WM.db.prices[k] = WM.db.prices[k] or {}
  return WM.db.prices[k]
end
function WM.SetOwnPrice(id, p)
  local t = OwnTable()
  if t and id and p and p > 0 then t[id] = { p, Today() } end
end
local function OwnPrice(id)
  local t = OwnTable()
  local v = t and t[id]
  if type(v) == "table" and v[1] then return v[1], max(0, Today() - (v[2] or 0)) end
end

-- AH price and where it came from: Auctionator or WritMaster's own scan (whichever saw it more
-- recently), with TSM as a fallback; "Prefer TSM" puts TSM first.
-- Returns price, source ("Auctionator" | "scan" | "TSM"), age in days (nil for TSM: its data comes from the TSM app)
local function PriceInfo(id)
  if not id then return nil end
  local now = GetTime()
  if now - priceCacheTime > 30 then wipe(priceCache); priceCacheTime = now end
  local v = priceCache[id]
  if v ~= nil then if v then return v[1], v[2], v[3] end return nil end
  local p, src, age
  local ap, aa = AuctionatorPrice(id), nil
  if ap then aa = AuctionatorAge(id) end
  local op, oa = OwnPrice(id)
  local function local_()
    if ap and op then
      if (oa or 99) < (aa or 99) then return op, "scan", oa end
      return ap, "Auctionator", aa
    elseif ap then return ap, "Auctionator", aa
    elseif op then return op, "scan", oa end
  end
  if WM.db and WM.db.settings.preferTSM then
    p = TSMPrice(id); if p then src = "TSM" else p, src, age = local_() end
  else
    p, src, age = local_()
    if not p then p = TSMPrice(id); if p then src = "TSM" end end
  end
  priceCache[id] = p and { p, src, age } or false
  return p, src, age
end
WM.PriceInfo = PriceInfo
local function AHPrice(id) return (PriceInfo(id)) end
WM.AHPrice = AHPrice
function WM.ClearPriceCache() wipe(priceCache) end

-- age in days of the price actually used for an item (nil when it comes from TSM or there is none)
local function AHAge(id)
  local p, src, age = PriceInfo(id)
  if p and src ~= "TSM" then return age end
end

-- Freshness of writ prices: the typical (median) age of the writ and item prices in use, so one rarely
-- listed item can't make everything look old. nil when nothing has an age (no prices, or all from TSM).
local function WritPriceAge()
  local ages = {}
  for _, w in ipairs(WM.WRITS) do
    for _, id in ipairs({ w.w, w.i }) do local a = AHAge(id); if a then ages[#ages + 1] = a end end
  end
  if #ages == 0 then return nil end
  table.sort(ages)
  return ages[floor((#ages + 1) / 2)]
end
WM.WritPriceAge = WritPriceAge

-- Reagent price: vendor price if it is a vendor reagent, else AH.
local function ReagentPrice(id)
  local v = WM.VENDOR_REAGENTS[id]
  local ah = AHPrice(id)
  if v and ah then return min(v, ah), "vendor" end
  if v then return v, "vendor" end
  return ah, "AH"
end

-- Craft cost per one crafted item, or nil if any reagent is unpriced.
local function CraftCost(itemID)
  local r = WM.db.recipes[itemID]
  if not r or not r[2] then return nil end
  local total, parts = 0, {}
  for _, rg in ipairs(r[2]) do
    local p, src = ReagentPrice(rg[1])
    parts[#parts + 1] = { rg[1], rg[2], p, src }
    if not p then return nil, parts end
    total = total + p * rg[2]
  end
  return total / max(1, r[1] or 1), parts
end

---------------------------------------------------------------------------
-- Player state: bags, reputation, favor, faction
---------------------------------------------------------------------------
WM.owned = {}
local function ScanBags()
  wipe(WM.owned)
  local getSlots = (C_Container and C_Container.GetContainerNumSlots) or GetContainerNumSlots
  local getID = (C_Container and C_Container.GetContainerItemID) or GetContainerItemID
  local getInfo = C_Container and C_Container.GetContainerItemInfo
  if not getSlots or not getID then return end
  local lastBag = (NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4)
  for bag = 0, lastBag do
    local n = getSlots(bag) or 0
    for slot = 1, n do
      local id = getID(bag, slot)
      if id then
        local count = 1
        if getInfo then
          local info = getInfo(bag, slot)
          if type(info) == "table" and info.stackCount then count = info.stackCount end
        elseif GetContainerItemInfo then
          local _, c = GetContainerItemInfo(bag, slot)
          count = c or 1
        end
        WM.owned[id] = (WM.owned[id] or 0) + count
      end
    end
  end
  -- planned crates that left your bags (filled or handed in) come off today's plan, so Buy next and
  -- the shopping list don't buy them, or their fill, a second time. Only once the bags have loaded.
  -- (not while something is on the cursor: a split stack isn't in the bags for a moment)
  if WM.bagsReady and WM.AddCrate and WM.cdb and WM.cdb.plan and WM.cdb.plan.c and not (GetCursorInfo and GetCursorInfo()) then
    local seen = WM.crateSeen or {}
    WM.crateSeen = seen
    for id in pairs(WM.cdb.plan.c) do
      local now = WM.owned[id] or 0
      if seen[id] and now < seen[id] then WM.AddCrate(id, now - seen[id]) end
      seen[id] = now
    end
    for id in pairs(seen) do if not WM.cdb.plan.c[id] then seen[id] = nil end end
  end
end

local function PlayerFaction()
  local f = UnitFactionGroup("player")
  if f ~= "Horde" then f = "Alliance" end
  return f
end

local function GetRep()
  local fid = WM.FACTION[PlayerFaction()]
  if C_Reputation and C_Reputation.GetFactionDataByID then
    local ok, d = pcall(C_Reputation.GetFactionDataByID, fid)
    if ok and type(d) == "table" and d.name then
      return d.name, d.reaction, d.currentStanding, d.currentReactionThreshold, d.nextReactionThreshold
    end
  end
  if GetFactionInfoByID then
    local ok, name, _, standing, bMin, bMax, val = pcall(GetFactionInfoByID, fid)
    if ok and name then return name, standing, val, bMin, bMax end
  end
  return nil
end

local function GetFavor()
  if C_CurrencyInfo and C_CurrencyInfo.GetCurrencyInfo then
    local ok, info = pcall(C_CurrencyInfo.GetCurrencyInfo, WM.FAVOR_CURRENCY)
    if ok and type(info) == "table" then return info.quantity or 0, info.iconFileID end
  end
  return nil
end

local function IsCompleted(q)
  if C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted then
    local ok, v = pcall(C_QuestLog.IsQuestFlaggedCompleted, q)
    return ok and v
  end
  return false
end

-- Writs the player chose to leave out of the route. Skips last until the next daily reset.
local function Now() return (time and time()) or os.time() end
local function RouteSkipped(q)
  local skip = WM.cdb and WM.cdb.routeSkip
  local t = skip and skip[q]
  if not t then return false end
  if t > Now() then return true end
  skip[q] = nil
  return false
end
WM.RouteSkipped = RouteSkipped
function WM.ToggleRouteSkip(q)
  local skip = WM.cdb.routeSkip
  if RouteSkipped(q) then skip[q] = nil; return false end
  local sec = GetQuestResetTime and GetQuestResetTime()
  if not sec or sec <= 0 then sec = 86400 end
  skip[q] = Now() + sec
  return true
end

-- Manual route order: the player dragged stops into their own order. Kept per character until the
-- next daily reset, as a list of stop keys (customer name .. map). New stops go after the saved ones.
local function RouteOrder()
  local o = WM.cdb and WM.cdb.routeOrder
  if type(o) ~= "table" or type(o.keys) ~= "table" then return nil end
  if (o.exp or 0) <= Now() or #o.keys == 0 then WM.cdb.routeOrder = nil; return nil end
  return o.keys
end
WM.RouteOrder = RouteOrder
function WM.SetRouteOrder(keys)
  if not WM.cdb then return end
  if not keys then WM.cdb.routeOrder = nil; return end
  local sec = GetQuestResetTime and GetQuestResetTime()
  if not sec or sec <= 0 then sec = 86400 end
  WM.cdb.routeOrder = { exp = Now() + sec, keys = keys }
end

-- Today's plan: writs picked for this daily reset (per character)
local function PlanKey()
  local sec
  if C_DateAndTime and C_DateAndTime.GetSecondsUntilDailyReset then
    local ok, v = pcall(C_DateAndTime.GetSecondsUntilDailyReset); if ok then sec = v end
  end
  if not sec and GetQuestResetTime then sec = GetQuestResetTime() end
  if not sec then return date("%Y%m%d") end
  return math.floor((time() + sec) / 3600 + 0.5)
end
WM.PlanKey = PlanKey
function WM.Plan()
  local c = WM.cdb
  if not c then return {} end
  local k = PlanKey()
  if not c.plan or c.plan.key ~= k then c.plan = { key = k, q = {}, c = {} } end
  return c.plan.q
end
function WM.CratePlan()
  local c = WM.cdb
  if not c then return {} end
  WM.Plan()
  c.plan.c = c.plan.c or {}
  return c.plan.c
end
-- how many of a crate are planned today (plan entries are true for 1, or a number)
function WM.CrateCount(id)
  local v = WM.CratePlan()[id]
  if v == true then return 1 end
  return tonumber(v) or 0
end
-- add (+1) or remove (-1) one of a crate on today's plan; the crate drops off the plan at 0
function WM.AddCrate(id, d)
  local p = WM.CratePlan()
  local n = WM.CrateCount(id) + d
  p[id] = n > 0 and n or nil
  return n
end
function WM.TogglePlan(q)
  local p = WM.Plan()
  if not p[q] and IsCompleted(q) then
    Print("You already completed that writ. Writs can only be turned in once.")
    return nil
  end
  if p[q] then p[q] = nil else p[q] = true end
  return p[q]
end
-- writs completed for good (one-time quests): done, total for this faction, rep still to earn, per-tier counts
function WM.CompletedCount()
  local faction = PlayerFaction()
  local done, total, left = 0, 0, 0
  local per = { J = { done = 0, total = 0 }, E = { done = 0, total = 0 }, A = { done = 0, total = 0 } }
  for _, w in ipairs(WM.WRITS) do
    if not (w.ao and faction == "Horde") then
      total = total + 1; per[w.t].total = per[w.t].total + 1
      if IsCompleted(w.q) then done = done + 1; per[w.t].done = per[w.t].done + 1 else left = left + w.r end
    end
  end
  return done, total, left, per
end
function WM.PlanCount() local n = 0 for _ in pairs(WM.Plan()) do n = n + 1 end return n end
function WM.CratePlanCount() local n = 0 for id in pairs(WM.CratePlan()) do n = n + WM.CrateCount(id) end return n end
local function ShopLabel()
  -- planned rows (a crate planned 20x counts once), so the label fits the button
  local n = WM.PlanCount()
  for _ in pairs(WM.CratePlan()) do n = n + 1 end
  return n > 0 and ("Shop list (" .. n .. ")") or "Shop list"
end
local function PlanFor(tab) return tab == 2 and WM.CratePlan() or WM.Plan() end

local function Customer(w)
  local l = WM.db.learned[w.q]
  if l and l[2] and not (l.marker and w.c) then return l[1], l[2], l[3], l[4], true end
  if w.c then return w.c[1], w.c[2], w.c[3], w.c[4], false end
  return nil
end

local function ZoneName(map)
  if not map then return nil end
  if WM.ZONES[map] then return WM.ZONES[map] end
  if C_Map and C_Map.GetMapInfo then
    local info = C_Map.GetMapInfo(map)
    if info and info.name then WM.ZONES[map] = info.name; return info.name end
  end
  return "Map " .. map
end

---------------------------------------------------------------------------
-- Writ evaluation
---------------------------------------------------------------------------
local function EvalWrit(w)
  local e = { w = w }
  -- writ cost
  local ownedWrit = (WM.owned[w.w] or 0) > 0
  e.owned = ownedWrit
  -- writs and items in your bags are not free: always price them at AH value
  do
    local named = AHPrice(w.w)
    local sealed = AHPrice(WM.SEALED[w.t])
    if named then
      e.writCost, e.writSrc = named, "AH: named writ"
    elseif sealed then
      e.writCost, e.writSrc = sealed, "AH: sealed writ (random order)"
    end
  end
  -- item cost
  local qty = w.n or 1
  local ah = AHPrice(w.i)
  local known = WM.cdb.known[w.i]
  local craft, parts = CraftCost(w.i)
  e.parts = parts
  e.known = known
  do
    local need = qty
    local ahTotal = ah and ah * need
    local crTotal = (known and craft) and craft * need or nil
    if WM.db.settings.craftOnly and crTotal then ahTotal = nil end
    if ahTotal and crTotal then
      if crTotal < ahTotal then e.itemCost, e.itemSrc = crTotal, "craft" else e.itemCost, e.itemSrc = ahTotal, "AH" end
    elseif crTotal then
      e.itemCost, e.itemSrc = crTotal, "craft"
    elseif ahTotal then
      e.itemCost, e.itemSrc = ahTotal, "AH"
    end
    e.ahTotal, e.crTotal = ahTotal, crTotal
  end
  -- total
  if e.itemCost and e.writCost then
    e.total, e.complete = e.itemCost + e.writCost, true
  elseif e.itemCost or e.writCost then
    e.total, e.complete = (e.itemCost or 0) + (e.writCost or 0), false
  end
  -- the writ pays gold back ("up to", so this is the best case): rep per gold is on the net cost
  e.reward = WM.WRIT_GOLD[w.t] or 0
  if e.total then
    e.net = e.total - e.reward
    e.cpr = e.net / w.r                                  -- copper per 1 rep (net)
    e.eff = e.net > 0 and (w.r / (e.net / GOLD)) or huge -- rep per gold (net)
    -- a missing price (writ or item) is not a profit
    if not e.complete and e.net <= 0 then e.eff = nil end
  end
  e.done = IsCompleted(w.q)
  return e
end

-- writs still open whose gold reward beats the writ + item at current prices: count, total profit, list
function WM.ProfitCount()
  local faction = PlayerFaction()
  local n, gold, list = 0, 0, {}
  for _, w in ipairs(WM.WRITS) do
    if not (w.ao and faction == "Horde") and not IsCompleted(w.q) then
      local e = EvalWrit(w)
      -- only writs you can actually get at that price: the named writ on the AH, or one in your bags
      -- (a sealed writ's price is just an estimate, it gives a random order)
      if e.complete and e.net and e.net < 0 and (e.owned or e.writSrc == "AH: named writ") then
        n = n + 1; gold = gold - e.net; list[#list + 1] = e
      end
    end
  end
  table.sort(list, function(a, b) return a.net < b.net end)
  return n, gold, list
end

-- professions the character knows, as writ profession codes
local PROF_CODE = { [171] = "AL", [164] = "BL", [202] = "EN", [165] = "LW", [197] = "TA" }
local PROF_BY_NAME = { Alchemy = "AL", Blacksmithing = "BL", Engineering = "EN", Leatherworking = "LW", Tailoring = "TA" }
WM.PROF_NAME = { AL = "Alchemy", BL = "Blacksmithing", EN = "Engineering", LW = "Leatherworking", TA = "Tailoring" }
local function MyProfs()
  local set, n = {}, 0
  if GetProfessions and GetProfessionInfo then
    local ok, a, b = pcall(GetProfessions)
    if ok then
      for _, idx in ipairs({ a or false, b or false }) do
        if idx then
          local ok2, name, _, _, _, _, _, skillLine = pcall(GetProfessionInfo, idx)
          local code = ok2 and (PROF_CODE[skillLine] or PROF_BY_NAME[name])
          if code and not set[code] then set[code] = true; n = n + 1 end
        end
      end
    end
  end
  return set, n
end
WM.MyProfs = MyProfs

-- search box text (lower case), shared by the list tabs
local function Matches(...)
  local q = WM.search
  if not q or q == "" then return true end
  for i = 1, select("#", ...) do
    local v = select(i, ...)
    if type(v) == "string" and strlower(v):find(q, 1, true) then return true end
  end
  return false
end

local function WritRows()
  local s = WM.db.settings
  local faction = PlayerFaction()
  local rows, effs = {}, {}
  local mine, nMine = MyProfs()
  local prof = s.prof or "ALL"
  for _, w in ipairs(WM.WRITS) do
    if not (w.ao and faction == "Horde") then
      local e = EvalWrit(w)
      if e.complete and e.eff and e.eff ~= huge and not e.done then effs[#effs + 1] = e.eff end
      local profOK = prof == "ALL" or (prof == "MINE" and (nMine == 0 or mine[w.p])) or prof == w.p
      if profOK and (s.tier == "ALL" or s.tier == w.t) then
        if (not s.ownedOnly or e.owned) and (not s.hideDone or not e.done) and (not s.planOnly or WM.Plan()[w.q]) then
          local cname, map = Customer(w)
          if Matches(ItemName(w.i), cname, map and ZoneName(map), WM.PROF_NAME[w.p]) then rows[#rows + 1] = e end
        end
      end
    end
  end
  -- rank each writ's rep per gold against every writ you could do (0 = worst, 1 = best)
  table.sort(effs)
  for _, e in ipairs(rows) do
    if e.eff == huge then e.pct = 1
    elseif e.complete and e.eff and #effs > 1 then
      local below = 0
      for _, v in ipairs(effs) do if v < e.eff then below = below + 1 else break end end
      e.pct = below / (#effs - 1)
    end
  end
  local key, asc = s.sort, s.sortAsc
  local function rank(e) return e.total == nil and 2 or (e.complete and 0 or 1) end
  table.sort(rows, function(a, b)
    if key == "eff" or key == "total" then
      local ra, rb = rank(a), rank(b)
      if ra ~= rb then return ra < rb end
      if a.cpr and b.cpr and a.cpr ~= b.cpr then
        if key == "eff" then return (a.cpr < b.cpr) ~= asc end
        return (a.net < b.net) ~= (not asc)
      end
    elseif key == "name" then
      local na, nb = ItemName(a.w.i) or "", ItemName(b.w.i) or ""
      if na ~= nb then return (na < nb) ~= (not asc) end
    elseif key == "tier" then
      if a.w.r ~= b.w.r then return (a.w.r < b.w.r) ~= (not asc) end
    elseif key == "prof" then
      if a.w.p ~= b.w.p then return (a.w.p < b.w.p) ~= (not asc) end
    elseif key == "zone" then
      local _, ma = Customer(a.w); local _, mb = Customer(b.w)
      local za, zb = ZoneName(ma) or "~", ZoneName(mb) or "~"
      if za ~= zb then return (za < zb) ~= (not asc) end
    end
    return a.w.q < b.w.q
  end)
  return rows
end

---------------------------------------------------------------------------
-- Waypoints & routing
---------------------------------------------------------------------------
function WM:Waypoint(map, x, y, title, silent)
  if not (map and x and y) then Print("No coordinates known for that target yet."); return end
  WM.arrowTarget = { map = map, x = x, y = y, title = title }
  if WM.UpdateArrow then WM.UpdateArrow() end
  local zone = ZoneName(map) or "?"
  if TomTom and TomTom.AddWaypoint then
    pcall(TomTom.AddWaypoint, TomTom, map, x / 100, y / 100, { title = title, persistent = false, minimap = true, world = true })
  elseif C_Map and C_Map.CanSetUserWaypointOnMap and C_Map.CanSetUserWaypointOnMap(map) and UiMapPoint then
    local ok = pcall(function()
      C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(map, x / 100, y / 100))
      if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then C_SuperTrack.SetSuperTrackedUserWaypoint(true) end
    end)
    if not ok then Print("Could not place a map pin here.") end
  end
  if not silent then Print(fmt("%s — %s %s", col("white", title or "Target"), col("gold", zone), col("white", fmt("(%.1f, %.1f)", x, y)))) end
end

local function WorldPos(map, x, y)
  if not (C_Map and C_Map.GetWorldPosFromMapPos and CreateVector2D) then return nil end
  local ok, cont, pos = pcall(C_Map.GetWorldPosFromMapPos, map, CreateVector2D(x / 100, y / 100))
  if ok and cont and pos then return cont, pos.x, pos.y end
end

local function PlayerWorld()
  if not (C_Map and C_Map.GetBestMapForUnit) then return nil end
  local map = C_Map.GetBestMapForUnit("player")
  if not map then return nil end
  local p = C_Map.GetPlayerMapPosition(map, "player")
  if not p then return nil end
  local px, py = p:GetXY()
  return WorldPos(map, px * 100, py * 100)
end

---------------------------------------------------------------------------
-- Route arrow: a small movable arrow that points at the current waypoint while a delivery
-- route is running (not shown when TomTom is installed, TomTom has its own arrow).
---------------------------------------------------------------------------
local ARROW_TEX = "Interface\\Minimap\\MinimapArrow"
local function ArrowWanted()
  local st = WM.db and WM.db.settings
  return st and st.arrow ~= false and WM.routeActive and WM.arrowTarget ~= nil and not (TomTom and TomTom.AddWaypoint)
end
local function ArrowTick(f, elapsed)
  f.t = (f.t or 0) + elapsed
  if f.t < 0.05 then return end
  f.t = 0
  if not ArrowWanted() then f:Hide() return end
  local tg = WM.arrowTarget
  local pc, px, py = PlayerWorld()
  local tc, tx, ty = WorldPos(tg.map, tg.x, tg.y)
  f.name:SetText(tg.title or "")
  if not (pc and tc) then
    f.arrow:Hide(); f.dist:SetText("|cff8a8a8ano position here|r") return
  end
  if pc ~= tc then
    f.arrow:Hide(); f.dist:SetText("|cffe0a040on the other continent|r") return
  end
  local dx, dy = tx - px, ty - py
  local yards = math.sqrt(dx * dx + dy * dy)
  if yards < 10 then
    f.arrow:Hide(); f.dist:SetText("|cff55d455Arrived|r") return
  end
  f.dist:SetText(yards >= 1000 and fmt("%.1fk yds", yards / 1000) or fmt("%d yds", yards))
  local ok, facing = pcall(GetPlayerFacing)
  if not ok or facing == nil or (WM.Secret and WM.Secret(facing)) then f.arrow:Hide() return end
  -- Work out north and east in world coordinates from the player's own map (map x runs east,
  -- map y runs south), so the arrow does not depend on how the world axes are laid out.
  local map = C_Map.GetBestMapForUnit("player")
  local _, ox, oy = WorldPos(map, 0, 0)
  local _, ex, ey = WorldPos(map, 100, 0)
  local _, sx, sy = WorldPos(map, 0, 100)
  if not (ox and ex and sx) then f.arrow:Hide() return end
  local ux, uy = ex - ox, ey - oy
  local ul = math.sqrt(ux * ux + uy * uy)
  local vx, vy = ox - sx, oy - sy
  local vl = math.sqrt(vx * vx + vy * vy)
  if ul == 0 or vl == 0 then f.arrow:Hide() return end
  local east = (dx * ux + dy * uy) / ul
  local north = (dx * vx + dy * vy) / vl
  -- GetPlayerFacing: 0 = north, growing counter-clockwise (towards west); SetRotation also turns counter-clockwise
  f.arrow:SetRotation(math.atan2(-east, north) - facing)
  f.arrow:Show()
end
local function CreateArrow()
  local f = CreateFrame("Button", "InriWritMasterArrow", UIParent)
  f:SetSize(150, 72)
  f:SetFrameStrata("MEDIUM")
  f:SetClampedToScreen(true)
  f:SetMovable(true); f:EnableMouse(true); f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", function(s) s:StartMoving() end)
  f:SetScript("OnDragStop", function(s)
    s:StopMovingOrSizing()
    local p, _, rp, x, y = s:GetPoint()
    WM.db.arrowPos = { p, rp, x, y }
  end)
  f:RegisterForClicks("RightButtonUp")
  f:SetScript("OnClick", function() WM.db.settings.arrow = false; f:Hide()
    Print("Route arrow off. Turn it back on with /writ arrow or on the Info tab.") end)
  f:SetScript("OnEnter", function(s)
    GameTooltip:SetOwner(s, "ANCHOR_TOP"); GameTooltip:SetText("WritMaster route arrow", 1, 0.82, 0)
    GameTooltip:AddLine("Points at your next route stop. Drag to move, right-click to turn off.", 1, 1, 1, true); GameTooltip:Show()
  end)
  f:SetScript("OnLeave", function() GameTooltip:Hide() end)
  f.arrow = f:CreateTexture(nil, "ARTWORK")
  f.arrow:SetTexture(ARROW_TEX); f.arrow:SetSize(42, 42); f.arrow:SetPoint("TOP", 0, 0)
  f.name = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  f.name:SetPoint("TOP", f.arrow, "BOTTOM", 0, -1); f.name:SetWidth(150); f.name:SetWordWrap(false)
  f.dist = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  f.dist:SetPoint("TOP", f.name, "BOTTOM", 0, -1)
  local pos = WM.db.arrowPos
  if pos then f:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4]) else f:SetPoint("TOP", UIParent, "TOP", 0, -140) end
  f:SetScript("OnUpdate", ArrowTick)
  f:Hide()
  return f
end
-- Show or hide the arrow after the route or the waypoint changed.
function WM.UpdateArrow()
  if not WM.db then return end
  if not ArrowWanted() then if WM.arrowFrame then WM.arrowFrame:Hide() end return end
  WM.arrowFrame = WM.arrowFrame or CreateArrow()
  WM.arrowFrame.t = 1
  WM.arrowFrame:Show()
end

local function Dist(a, b)
  if a.dummy or b.dummy then return 0 end
  local dx, dy = a.wx - b.wx, a.wy - b.wy
  return math.sqrt(dx * dx + dy * dy)
end

-- Path from start through all stops, ending at finish (or anywhere when finish is nil).
-- Nearest neighbour first, then a 2-opt pass that reverses any stretch that makes the trip shorter.
local function TourPath(start, stops, finish)
  local rest, p, cur = {}, { start }, start
  for i, s in ipairs(stops) do rest[i] = s end
  while #rest > 0 do
    local bi, bd = 1, huge
    for i, s in ipairs(rest) do local d = Dist(cur, s); if d < bd then bi, bd = i, d end end
    cur = table.remove(rest, bi); p[#p + 1] = cur
  end
  p[#p + 1] = finish or { dummy = true }
  local n, improved, guard = #p, true, 0
  while improved and guard < 50 do
    improved, guard = false, guard + 1
    for i = 2, n - 2 do
      for j = i + 1, n - 1 do
        if Dist(p[i - 1], p[j]) + Dist(p[i], p[j + 1]) < Dist(p[i - 1], p[i]) + Dist(p[j], p[j + 1]) - 0.01 then
          local x, y = i, j
          while x < y do p[x], p[y] = p[y], p[x]; x, y = x + 1, y - 1 end
          improved = true
        end
      end
    end
  end
  local out, len = {}, 0
  for k = 2, n - 1 do out[#out + 1] = p[k] end
  for k = 1, n - 1 do len = len + Dist(p[k], p[k + 1]) end
  return out, len
end

-- Route row for boarding transport t (one direction of WM.TRANSPORTS) towards continent toCont.
local function DockRow(t, toCont)
  local d = t.from
  return { dock = true, name = fmt("%s to %s", t.kind, t.to[4]), kind = t.kind,
    to = t.to[4] .. (t.via and (" (via " .. t.via .. ")") or ""), from = d[4],
    map = d[1], x = d[2], y = d[3], toCont = toCont, items = {} }
end

-- Best boat/zeppelin from continent ca to cb for going from point a to point b (shortest walk to and from the docks).
local function BestDock(ca, cb, a, b)
  local best, bestLen
  local faction = PlayerFaction()
  for _, t in ipairs(WM.TRANSPORTS or {}) do
    if not t.f or t.f == faction then
      local c1, ax, ay = WorldPos(t.from[1], t.from[2], t.from[3])
      local c2, bx, by = WorldPos(t.to[1], t.to[2], t.to[3])
      if c1 == ca and c2 == cb then
        local len = Dist(a, { wx = ax, wy = ay }) + Dist({ wx = bx, wy = by }, b)
        if not bestLen or len < bestLen then best, bestLen = t, len end
      end
    end
  end
  return best and DockRow(best, cb)
end

-- Puts the stops of an automatic route into the player's saved order, then adds a boat/zeppelin row
-- wherever that order changes continent.
local function ApplyManualOrder(auto, man, cont, cx, cy)
  local byKey, stops, used = {}, {}, {}
  for _, s in ipairs(auto) do if not s.dock then byKey[s.key] = s end end
  for _, k in ipairs(man) do
    local s = byKey[k]
    if s and not used[k] then used[k] = true; stops[#stops + 1] = s end
  end
  for _, s in ipairs(auto) do if not s.dock and not used[s.key] then stops[#stops + 1] = s end end
  if not cont then return stops end
  local out, curCont, cur = {}, cont, { wx = cx, wy = cy }
  for _, s in ipairs(stops) do
    if s.cont and s.cont ~= curCont then
      local d = BestDock(curCont, s.cont, cur, s)
      if d then out[#out + 1] = d end
      curCont = s.cont
    end
    out[#out + 1] = s
    if s.wx then cur = s end
  end
  return out
end

-- Works out the delivery route for the writs in your bags.
-- justDone: quest ID that was just turned in (the quest log may not show it as completed yet).
function WM:BuildRoute(justDone)
  justDone = justDone or WM.lastJustDone
  ScanBags()
  local stops, unknown, needItem, skippedList = {}, {}, {}, {}
  for _, w in ipairs(WM.WRITS) do
    if (WM.owned[w.w] or 0) > 0 and not IsCompleted(w.q) and w.q ~= justDone then
      if RouteSkipped(w.q) then
        skippedList[#skippedList + 1] = w
      elseif (WM.owned[w.i] or 0) < (w.n or 1) then
        needItem[#needItem + 1] = w
      else
        local name, map, x, y = Customer(w)
        if map then
          local key = name .. map
          stops[key] = stops[key] or { key = key, name = name, map = map, x = x, y = y, items = {} }
          table.insert(stops[key].items, w)
        else
          unknown[#unknown + 1] = w
        end
      end
    end
  end
  local list = {}
  for _, s in pairs(stops) do list[#list + 1] = s end

  -- Order: nearest neighbour from the player, untangled with 2-opt. Stops on the other continent are
  -- reached by the best boat or zeppelin for the player's faction (shortest total trip).
  local cont, cx, cy = PlayerWorld()
  local ordered = {}
  WM.routeCrossing = nil
  if cont then
    local here, there, nocoord, otherCont = {}, {}, {}, nil
    for _, s in ipairs(list) do
      s.cont, s.wx, s.wy = WorldPos(s.map, s.x, s.y)
      if not s.cont then nocoord[#nocoord + 1] = s
      elseif s.cont == cont then here[#here + 1] = s
      else there[#there + 1] = s; otherCont = otherCont or s.cont end
    end
    local start = { wx = cx, wy = cy }
    local function add(p) for _, s in ipairs(p) do ordered[#ordered + 1] = s end end
    if #there == 0 then
      add((TourPath(start, here)))
    else
      local best
      local faction = PlayerFaction()
      for _, t in ipairs(WM.TRANSPORTS or {}) do
        if not t.f or t.f == faction then
          local ca, ax, ay = WorldPos(t.from[1], t.from[2], t.from[3])
          local cb, bx, by = WorldPos(t.to[1], t.to[2], t.to[3])
          local from, to
          if ca == cont and cb == otherCont then
            from, to = { wx = ax, wy = ay, dock = t.from }, { wx = bx, wy = by, dock = t.to }
          end
          if from then
            local p1, l1 = TourPath(start, here, from)
            local p2, l2 = TourPath(to, there)
            if not best or l1 + l2 < best.len then best = { len = l1 + l2, p1 = p1, p2 = p2, from = from, to = to, t = t } end
          end
        end
      end
      if best then
        add(best.p1)
        ordered[#ordered + 1] = DockRow(best.t, otherCont)
        add(best.p2)
      else
        add((TourPath(start, here)))
        add((TourPath({ wx = there[1].wx, wy = there[1].wy }, there)))
      end
    end
    add(nocoord)
  else
    table.sort(list, function(a, b) return (ZoneName(a.map) or "") < (ZoneName(b.map) or "") end)
    ordered = list
  end
  local man = RouteOrder()
  if man then
    ordered = ApplyManualOrder(ordered, man, cont, cx, cy)
    if #ordered == 0 then WM.SetRouteOrder(nil) end
  end
  local deliveries = 0
  for _, s in ipairs(ordered) do if not s.dock then deliveries = deliveries + 1 end end
  WM.routeActive = deliveries > 0
  if ordered[1] and ordered[1].dock then WM.routeCrossing = ordered[1].toCont end
  local R = { ordered = ordered, unknown = unknown, needItem = needItem, skipped = skippedList, deliveries = deliveries }
  WM.lastRoute = R
  if WM.UpdateArrow then WM.UpdateArrow() end
  return R
end

-- quiet: called automatically after a turn-in; prints one line and moves the waypoint to the next stop.
-- Otherwise prints the whole route in chat (and shows it in the window when that is open on the route).
function WM:Route(quiet, justDone)
  local R = self:BuildRoute(justDone)
  local ordered, unknown, needItem, deliveries, skipped = R.ordered, R.unknown, R.needItem, R.deliveries, #R.skipped
  local ui = WM.UI
  if ui and ui.frame and ui.frame:IsShown() and ui.tab == 5 then WM:Refresh() end
  if deliveries == 0 then
    if quiet then
      Print(col("gold", "Route done.") .. (#needItem == 0 and "" or (#needItem == 1 and " 1 writ still needs its item." or fmt(" %d writs still need their item.", #needItem))))
      return
    end
    if #unknown == 0 and #needItem == 0 then
      Print(skipped > 0 and fmt("Nothing to deliver: %d writs are skipped (Alt-click a writ to bring it back).", skipped)
        or "No undelivered Craftsman's Writs in your bags.")
      return
    end
  end

  if quiet then
    local n = ordered[1]
    if n then
      local what = n.dock and fmt("%s %s", col("gold", "Next:"), col("white", n.name .. " from " .. n.from))
        or fmt("%s %s", col("gold", "Next stop:"), col("white", n.name))
      Print(fmt("%s — %s %s%s", what, col("gold", ZoneName(n.map) or "?"),
        col("white", fmt("(%.1f, %.1f)", n.x, n.y)), col("grey", fmt("  %d left", deliveries))))
      self:Waypoint(n.map, n.x, n.y, n.name, true)
    end
    return
  end

  if deliveries > 0 then
    Print(col("gold", "Delivery route") .. fmt(" (%d stops)", deliveries) .. col("grey", "  the next stop is set automatically after each turn-in"))
  else
    Print(col("gold", "Delivery route:") .. " nothing ready to deliver.")
  end
  local lastZone, i = nil, 0
  for _, s in ipairs(ordered) do
    if s.dock then
      DEFAULT_CHAT_FRAME:AddMessage(fmt("  %s %s", col("orange", "Take the " .. s.kind:lower() .. " to " .. s.to .. ":"),
        col("white", fmt("%s, %s (%.1f, %.1f)", s.from, ZoneName(s.map) or "?", s.x, s.y))))
      lastZone = nil
    else
      local zone = ZoneName(s.map)
      if zone ~= lastZone then DEFAULT_CHAT_FRAME:AddMessage("  " .. col("gold", zone)); lastZone = zone end
      local names = {}
      for _, w in ipairs(s.items) do names[#names + 1] = col("green", ItemName(w.i) or ("item " .. w.i)) end
      i = i + 1
      DEFAULT_CHAT_FRAME:AddMessage(fmt("   %d. %s (%.1f, %.1f): %s", i, col("white", s.name), s.x, s.y, table.concat(names, ", ")))
    end
  end
  for _, w in ipairs(unknown) do
    DEFAULT_CHAT_FRAME:AddMessage("   ? " .. col("orange", ItemName(w.i) or w.i) .. col("grey", " — customer not known yet; it is saved when you turn this writ in"))
  end
  if #needItem > 0 then
    local names = {}
    for _, w in ipairs(needItem) do names[#names + 1] = col("red", ItemName(w.i) or ("item " .. w.i)) end
    DEFAULT_CHAT_FRAME:AddMessage("   " .. col("grey", "Not routed, item missing: ") .. table.concat(names, ", "))
  end
  if skipped > 0 then
    DEFAULT_CHAT_FRAME:AddMessage("   " .. col("grey", fmt("Skipped: %d (Alt-click a writ in the list to bring it back)", skipped)))
  end
  if ordered[1] then self:Waypoint(ordered[1].map, ordered[1].x, ordered[1].y, ordered[1].name) end
end

---------------------------------------------------------------------------
-- Learning: customers, recipes, vendor costs
---------------------------------------------------------------------------
-- Values the game marks as "secret" (Forever restricts some unit info, e.g. in instances or combat)
-- cannot be compared or used as keys by addons; treat them as unknown.
local function Secret(v) return v ~= nil and issecretvalue ~= nil and issecretvalue(v) == true end
WM.Secret = Secret
local function SafeUnitName(unit)
  local ok, n = pcall(UnitName, unit)
  if not ok or n == nil or Secret(n) then return nil end
  return n
end
WM.SafeUnitName = SafeUnitName

-- Runs a function that reads game data; a failure prints one short note per function instead of a Lua error popup.
local reported = {}
local function Guard(label, f, ...)
  local ok, a, b = pcall(f, ...)
  if ok then return a, b end
  if not reported[label] then
    reported[label] = true
    Print(col("orange", label .. " skipped after an error: ") .. tostring(a) .. col("grey", "  (please report it on CurseForge or GitHub)"))
  end
end
WM.Guard = Guard

local function LearnCustomer()
  local q = GetQuestID and GetQuestID()
  if not q or Secret(q) or not WM.byQuest[q] then return end
  local name = SafeUnitName("questnpc") or SafeUnitName("npc") or SafeUnitName("target")
  local map = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
  if not (name and map) then return end
  local p = C_Map.GetPlayerMapPosition(map, "player")
  if not p then return end
  local x, y = p:GetXY()
  local w = WM.byQuest[q]
  local old = WM.db.learned[q]
  WM.db.learned[q] = { name, map, floor(x * 1000 + 0.5) / 10, floor(y * 1000 + 0.5) / 10 }
  if not w.c and not old then
    Print(fmt("Learned customer for %s: %s in %s.", col("white", ItemName(w.i) or q), col("gold", name), ZoneName(map)))
  end
end

-- Read customer positions from quest map markers for writs that are in the quest log.
local ZONE_MAPS = {}
-- zone and city maps only: the continent maps (1414 Kalimdor, 1415 Eastern Kingdoms) give continent coordinates
for m = 1411, 1458 do if m ~= 1414 and m ~= 1415 then ZONE_MAPS[#ZONE_MAPS + 1] = m end end
ZONE_MAPS[#ZONE_MAPS + 1] = 2548   -- Riverglades
ZONE_MAPS[#ZONE_MAPS + 1] = 2482   -- Mount Hyjal
local function LearnFromQuestLog()
  if not (C_QuestLog and C_QuestLog.GetQuestsOnMap and C_QuestLog.GetLogIndexForQuestID) then return 0 end
  local want, any = {}, false
  for q, w in pairs(WM.byQuest) do
    if not w.c and not WM.db.learned[q] and C_QuestLog.GetLogIndexForQuestID(q) then want[q] = w; any = true end
  end
  if not any then return 0 end
  -- a quest can show up on several maps (neighbouring zones report it near their edge):
  -- keep the hit closest to the middle of its map, which is the zone the customer is really in
  local best = {}
  for _, map in ipairs(ZONE_MAPS) do
    local ok, quests = pcall(C_QuestLog.GetQuestsOnMap, map)
    if ok and type(quests) == "table" then
      for _, info in ipairs(quests) do
        if want[info.questID] and info.x and info.y and info.x > 0 and info.x < 1 and info.y > 0 and info.y < 1 then
          local d = (info.x - 0.5) ^ 2 + (info.y - 0.5) ^ 2
          local b = best[info.questID]
          if not b or d < b.d then best[info.questID] = { d = d, map = map, x = info.x, y = info.y } end
        end
      end
    end
  end
  local n = 0
  for q, b in pairs(best) do
    WM.db.learned[q] = { "Quest marker", b.map, floor(b.x * 1000 + 0.5) / 10, floor(b.y * 1000 + 0.5) / 10, marker = true }
    n = n + 1
  end
  if n > 0 then Print(fmt("Mapped %d writ customer(s) from your quest log.", n)) end
  return n
end
WM.LearnFromQuestLog = LearnFromQuestLog

local function ScanTradeSkill()
  local found = 0
  local db, known = WM.db.recipes, WM.cdb.known
  -- modern API
  if C_TradeSkillUI and C_TradeSkillUI.GetAllRecipeIDs and C_TradeSkillUI.GetRecipeSchematic then
    local ok, ids = pcall(C_TradeSkillUI.GetAllRecipeIDs)
    if ok and type(ids) == "table" and #ids > 0 then
      for _, rid in ipairs(ids) do
        local okI, info = pcall(C_TradeSkillUI.GetRecipeInfo, rid)
        local okS, sch = pcall(C_TradeSkillUI.GetRecipeSchematic, rid, false)
        if okS and type(sch) == "table" and sch.outputItemID and WM.byItem[sch.outputItemID] then
          local reagents = {}
          for _, slot in ipairs(sch.reagentSlotSchematics or {}) do
            local basic = (slot.reagentType == nil) or (Enum and Enum.CraftingReagentType and slot.reagentType == Enum.CraftingReagentType.Basic) or slot.reagentType == 1
            local first = slot.reagents and slot.reagents[1]
            if basic and first and first.itemID then reagents[#reagents + 1] = { first.itemID, slot.quantityRequired or 1 } end
          end
          db[sch.outputItemID] = { sch.quantityMin or 1, reagents }
          if okI and type(info) == "table" and info.learned then known[sch.outputItemID] = true; found = found + 1 end
        end
      end
      return found
    end
  end
  -- classic API
  if GetNumTradeSkills and GetTradeSkillItemLink then
    for i = 1, (GetNumTradeSkills() or 0) do
      local _, kind = GetTradeSkillInfo(i)
      if kind ~= "header" and kind ~= "subheader" then
        local link = GetTradeSkillItemLink(i)
        local id = link and tonumber(link:match("item:(%d+)"))
        if id and WM.byItem[id] then
          local reagents = {}
          for j = 1, (GetTradeSkillNumReagents(i) or 0) do
            local _, _, count = GetTradeSkillReagentInfo(i, j)
            local rl = GetTradeSkillReagentItemLink(i, j)
            local rid = rl and tonumber(rl:match("item:(%d+)"))
            if rid then reagents[#reagents + 1] = { rid, count or 1 } end
          end
          local made = GetTradeSkillNumMade and GetTradeSkillNumMade(i) or 1
          db[id] = { made or 1, reagents }
          known[id] = true
          found = found + 1
        end
      end
    end
  end
  return found
end

local function ScanMerchant()
  if not GetMerchantNumItems then return end
  local n, found = 0, 0
  for i = 1, GetMerchantNumItems() do
    local link = GetMerchantItemLink(i)
    local id = link and tonumber(link:match("item:(%d+)"))
    if id and GetMerchantItemCostInfo then
      for j = 1, (GetMerchantItemCostInfo(i) or 0) do
        local _, value, clink, cname = GetMerchantItemCostItem(i, j)
        local isFavor = (clink and clink:find("currency:" .. WM.FAVOR_CURRENCY)) or (cname and cname:find("Merchant's Favor"))
        if isFavor and value then
          found = found + 1
          if WM.db.vendorCost[id] ~= value then n = n + 1 end
          WM.db.vendorCost[id] = value
        end
      end
    end
  end
  if n > 0 then Print(fmt("Updated %d Merchant's Favor prices from this vendor.", n)) end
  return found
end
WM.ScanMerchant = ScanMerchant

---------------------------------------------------------------------------
-- UI helpers
---------------------------------------------------------------------------
local BACKDROP = {
  bgFile = "Interface\\Buttons\\WHITE8x8",
  edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
  edgeSize = 12, insets = { left = 3, right = 3, top = 3, bottom = 3 },
}
local FLAT = { bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 }

local function Skin(f, bg, border, flat)
  if not f.SetBackdrop then Mixin(f, BackdropTemplateMixin) end
  f:SetBackdrop(flat and FLAT or BACKDROP)
  f:SetBackdropColor(unpack(bg or C.bg))
  f:SetBackdropBorderColor(unpack(border or C.border))
end

local function Button(parent, text, w, h, onClick)
  local b = CreateFrame("Button", nil, parent, "BackdropTemplate")
  b:SetSize(w, h or 18)
  Skin(b, { 0.10, 0.09, 0.08, 1 }, { 0.40, 0.33, 0.18, 1 }, true)
  b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  b.text:SetPoint("CENTER")
  b.text:SetText(text)
  b:SetScript("OnEnter", function(s) s:SetBackdropBorderColor(0.83, 0.69, 0.22, 1) end)
  b:SetScript("OnLeave", function(s) if not s.active then s:SetBackdropBorderColor(0.40, 0.33, 0.18, 1) end end)
  b:SetScript("OnClick", onClick)
  function b:SetActive(on)
    self.active = on
    self.text:SetTextColor(on and 1 or 0.9, on and 0.82 or 0.9, on and 0.25 or 0.9)
    self:SetBackdropBorderColor(on and 0.83 or 0.40, on and 0.69 or 0.33, on and 0.22 or 0.18, 1)
    self:SetBackdropColor(on and 0.18 or 0.10, on and 0.15 or 0.09, on and 0.08 or 0.08, 1)
  end
  return b
end

local function Line(parent, y, x1, x2)
  local t = parent:CreateTexture(nil, "ARTWORK")
  t:SetColorTexture(unpack(C.line))
  t:SetHeight(1)
  t:SetPoint("TOPLEFT", x1 or 8, y)
  t:SetPoint("TOPRIGHT", x2 or -8, y)
  return t
end

---------------------------------------------------------------------------
-- Generic list widget
---------------------------------------------------------------------------
local ROW_H, VISIBLE = 18, 17

local function CreateList(parent, top, bottom)
  local L = CreateFrame("Frame", nil, parent)
  L:SetPoint("TOPLEFT", 8, top)
  L:SetPoint("BOTTOMRIGHT", -8, bottom)
  L.offset, L.data, L.cols, L.multi = 0, {}, {}, false
  L.header = CreateFrame("Frame", nil, L)
  L.header:SetPoint("TOPLEFT"); L.header:SetPoint("TOPRIGHT", -10, 0); L.header:SetHeight(ROW_H)
  local hb = L.header:CreateTexture(nil, "BACKGROUND"); hb:SetAllPoints(); hb:SetColorTexture(0.83, 0.69, 0.22, 0.07)
  local hl = L.header:CreateTexture(nil, "BORDER"); hl:SetPoint("BOTTOMLEFT"); hl:SetPoint("BOTTOMRIGHT"); hl:SetHeight(1)
  hl:SetColorTexture(0.55, 0.45, 0.25, 0.5)
  L.headCells = {}
  L.rows = {}
  for i = 1, VISIBLE do
    local r = CreateFrame("Button", nil, L)
    r:SetHeight(ROW_H)
    r:SetPoint("TOPLEFT", 0, -ROW_H * i - 2)
    r:SetPoint("TOPRIGHT", -10, -ROW_H * i - 2)
    r.bg = r:CreateTexture(nil, "BACKGROUND"); r.bg:SetAllPoints()
    r.bg:SetColorTexture(unpack(i % 2 == 0 and C.rowAlt or { 0, 0, 0, 0 }))
    r.hl = r:CreateTexture(nil, "HIGHLIGHT"); r.hl:SetAllPoints(); r.hl:SetColorTexture(unpack(C.hover))
    r.planTex = r:CreateTexture(nil, "BACKGROUND", nil, 1); r.planTex:SetAllPoints(); r.planTex:SetColorTexture(0.83, 0.69, 0.22, 0.13); r.planTex:Hide()
    r.planBar = r:CreateTexture(nil, "ARTWORK", nil, 2); r.planBar:SetPoint("TOPLEFT"); r.planBar:SetPoint("BOTTOMLEFT"); r.planBar:SetWidth(2)
    r.planBar:SetColorTexture(0.83, 0.69, 0.22, 0.95); r.planBar:Hide()
    r.selTex = r:CreateTexture(nil, "BORDER"); r.selTex:SetAllPoints(); r.selTex:SetColorTexture(unpack(C.sel)); r.selTex:Hide()
    r.icon = r:CreateTexture(nil, "ARTWORK"); r.icon:SetSize(14, 14); r.icon:SetPoint("LEFT", 2, 0)
    r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    r.cells = {}
    r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    r:SetScript("OnClick", function(self, btn)
      if L.dragEnded and GetTime() - L.dragEnded < 0.25 then return end   -- mouse-up that ended a drag
      if self.item and L.onClick then L.onClick(self.item, btn) end
    end)
    -- drag to reorder (only where the view sets L.drag = { can = fn(item), pos = fn(item, upperHalf), drop = fn(item, pos) })
    r:RegisterForDrag("LeftButton")
    r:SetScript("OnDragStart", function(self) L:StartDrag(self) end)
    r:SetScript("OnDragStop", function() L:EndDrag() end)
    r:SetScript("OnEnter", function(self)
      L.hoverRow = self
      local st = WM.db and WM.db.settings
      if st and st.tipShift and not IsShiftKeyDown() then return end
      if self.item and L.onEnter then L.onEnter(self, self.item) end
    end)
    r:SetScript("OnLeave", function() L.hoverRow = nil; GameTooltip:Hide() end)
    L.rows[i] = r
  end
  -- drag and drop: a gold line shows where the dragged row will land
  L.dragMark = L:CreateTexture(nil, "OVERLAY")
  L.dragMark:SetHeight(2); L.dragMark:SetColorTexture(1, 0.82, 0, 1); L.dragMark:Hide()
  function L:StartDrag(row)
    local d = self.drag
    if not (d and row.item and d.can(row.item)) then return end
    self.dragSrc, self.dragPos = row.item, nil
    self.selected = row.item.key
    GameTooltip:Hide()
    self:Render()
    self:SetScript("OnUpdate", self.DragUpdate)
  end
  function L.DragUpdate(self)
    local d, pos, row, top = self.drag, nil, nil, nil
    if d and self.dragSrc then
      for _, r in ipairs(self.rows) do
        if r:IsShown() and r.item and r:IsMouseOver() then row = r; break end
      end
      if row then
        local _, cy = GetCursorPosition()
        cy = cy / (row:GetEffectiveScale() or 1)
        local t, b = row:GetTop(), row:GetBottom()
        pos, top = d.pos(row.item, t and b and cy > (t + b) / 2)
      end
    end
    self.dragPos = pos
    if pos then
      self.dragMark:ClearAllPoints()
      self.dragMark:SetPoint("LEFT", row, top and "TOPLEFT" or "BOTTOMLEFT", 0, 0)
      self.dragMark:SetPoint("RIGHT", row, top and "TOPRIGHT" or "BOTTOMRIGHT", 0, 0)
      self.dragMark:Show()
    else
      self.dragMark:Hide()
    end
  end
  function L:EndDrag()
    self:SetScript("OnUpdate", nil)
    self.dragMark:Hide()
    local src, pos, d = self.dragSrc, self.dragPos, self.drag
    self.dragSrc, self.dragPos = nil, nil
    if not src then return end
    self.dragEnded = GetTime()
    if pos and d then d.drop(src, pos) end
  end

  -- Shift pressed/released while hovering a row: show/hide its tooltip
  L:RegisterEvent("MODIFIER_STATE_CHANGED")
  L:SetScript("OnEvent", function(_, _, key, down)
    local st = WM.db and WM.db.settings
    local r = L.hoverRow
    if not (st and st.tipShift and type(r) == "table" and r:IsShown() and r:IsMouseOver() and key and key:find("SHIFT")) then return end
    if down == 1 then
      if r.item and L.onEnter then L.onEnter(r, r.item) end
    else
      GameTooltip:Hide()
    end
  end)
  -- scrollbar
  local sb = CreateFrame("Slider", nil, L, "BackdropTemplate")
  sb:SetPoint("TOPRIGHT", 0, -ROW_H - 2)
  sb:SetPoint("BOTTOMRIGHT", 0, 0)
  sb:SetWidth(8)
  Skin(sb, { 0.06, 0.06, 0.06, 1 }, { 0.25, 0.2, 0.12, 1 }, true)
  sb:SetOrientation("VERTICAL")
  local thumb = sb:CreateTexture(nil, "OVERLAY")
  thumb:SetColorTexture(0.55, 0.45, 0.25, 0.9); thumb:SetSize(6, 28)
  sb:SetThumbTexture(thumb)
  sb:SetMinMaxValues(0, 0); sb:SetValueStep(1); sb:SetObeyStepOnDrag(true)
  sb:SetScript("OnValueChanged", function(_, v) v = floor(v + 0.5); if v ~= L.offset then L.offset = v; L:Render() end end)
  L.sb = sb
  L:EnableMouseWheel(true)
  L:SetScript("OnMouseWheel", function(_, d)
    local maxOff = max(0, #L.data - VISIBLE)
    L.offset = min(maxOff, max(0, L.offset - d * 3))
    sb:SetValue(L.offset)
    L:Render()
  end)

  function L:SetColumns(cols, onSort, sortKey, sortAsc)
    self.cols = cols
    for _, c in ipairs(self.headCells) do c:Hide() end
    local x = 0
    for i, c in ipairs(cols) do
      local h = self.headCells[i]
      if not h then
        h = CreateFrame("Button", nil, self.header)
        h.text = h:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        h.text:SetPoint("TOPLEFT"); h.text:SetPoint("BOTTOMLEFT")
        self.headCells[i] = h
      end
      h:SetSize(c.w, ROW_H); h:ClearAllPoints(); h:SetPoint("LEFT", x, 0)
      -- right-aligned columns keep a gap before the next column
      h.text:SetPoint("RIGHT", h, "RIGHT", c.j == "RIGHT" and -8 or 0, 0)
      h.text:SetJustifyH(c.j or "LEFT")
      if type(h.arrow) ~= "table" then
        h.arrow = h:CreateTexture(nil, "OVERLAY")
        h.arrow:SetTexture("Interface\\ChatFrame\\ChatFrameExpandArrow")
        h.arrow:SetSize(10, 10)
      end
      local active = c.sort and sortKey and c.sort == sortKey
      h.text:SetText(active and col("gold", c.title) or c.title)
      h.arrow:ClearAllPoints()
      if c.j == "RIGHT" then h.arrow:SetPoint("RIGHT", h.text, "RIGHT", -((h.text:GetStringWidth() or 0) + 2), 0)
      else h.arrow:SetPoint("LEFT", h.text, "LEFT", (h.text:GetStringWidth() or 0) + 2, 0) end
      if active then h.arrow:SetRotation(sortAsc and (math.pi / 2) or (-math.pi / 2)); h.arrow:Show() else h.arrow:Hide() end
      h:SetScript("OnClick", c.sort and onSort and function() onSort(c.sort) end or nil)
      h:Show()
      x = x + c.w
    end
    for _, r in ipairs(self.rows) do
      local cx = 0
      for i, c in ipairs(cols) do
        local fs = r.cells[i]
        if not fs then fs = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); fs:SetWordWrap(false); r.cells[i] = fs end
        fs:ClearAllPoints()
        local pad = (i == 1 and c.icon) and 20 or 2
        fs:SetPoint("LEFT", cx + pad, 0)
        fs:SetWidth(c.w - pad - (c.j == "RIGHT" and 8 or 4))
        fs:SetJustifyH(c.j or "LEFT")
        fs:SetAlpha(c.dim and 0.65 or 1)
        fs:Show()
        cx = cx + c.w
      end
      for i = #cols + 1, #r.cells do r.cells[i]:Hide() end
    end
  end

  function L:SetData(data)
    self.data = data or {}
    local maxOff = max(0, #self.data - VISIBLE)
    if self.offset > maxOff then self.offset = maxOff end
    self.sb:SetMinMaxValues(0, maxOff)
    self.sb:SetValue(self.offset)
    if maxOff == 0 then self.sb:Hide() else self.sb:Show() end
    self:Render()
  end

  function L:Render()
    if WM.UpdateShopLabel then WM.UpdateShopLabel() end
    for i, r in ipairs(self.rows) do
      local item = self.data[i + self.offset]
      r.item = item
      if item then
        local cells = self.cellFn(item)
        for c = 1, #self.cols do
          r.cells[c]:SetText(cells[c] or "")
          -- prices a day or more old: price columns are faded so they read as "check before buying"
          local faded = WM.priceStale and self.cols[c].price
          r.cells[c]:SetAlpha(faded and 0.4 or (self.cols[c].dim and 0.65 or 1))
        end
        if self.cols[1] and self.cols[1].icon and cells.icon then r.icon:SetTexture(cells.icon); r.icon:Show() else r.icon:Hide() end
        r:SetAlpha(cells.dim and 0.45 or 1)
        r.planTex:SetShown(cells.planned == true); r.planBar:SetShown(cells.planned == true)
        r.selTex:SetShown((self.selected ~= nil and self.selected == item.key) or (self.multi and self.multi[item.key] == true))
        r:Show()
      else
        r:Hide()
      end
    end
  end
  return L
end

---------------------------------------------------------------------------
-- Main frame
---------------------------------------------------------------------------
local UI = {}
WM.UI = UI

-- row tooltips sit beside the window instead of on top of it
local function RowTipOwner(row)
  local f = UI.frame
  if f then
    GameTooltip:SetOwner(f, "ANCHOR_NONE")
    GameTooltip:ClearAllPoints()
    if (f:GetRight() or 0) + 320 < (UIParent:GetRight() or 99999) then
      GameTooltip:SetPoint("TOPLEFT", f, "TOPRIGHT", 4, 0)
    else
      GameTooltip:SetPoint("TOPRIGHT", f, "TOPLEFT", -4, 0)
    end
  else
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
  end
end
local W, H = 860, 528

local function SavePos(f)
  local p, _, rp, x, y = f:GetPoint()
  WM.db.pos = { p, rp, x, y }
end

local function ShortTier(t) return t == "J" and "Jour" or t == "E" and "Expert" or "Artisan" end
local TIER_COL = { J = "ff1eff00", E = "ff0070dd", A = "ffa335ee" }

local function BuildFrame()
  local f = CreateFrame("Frame", "InriWritMasterFrame", UIParent, "BackdropTemplate")
  f:SetSize(W, H)
  f:SetScale(WM.db.settings.scale or 1)
  f:SetFrameStrata("HIGH")
  f:SetClampedToScreen(true)
  f:SetMovable(true); f:EnableMouse(true); f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", f.StartMoving)
  f:SetScript("OnDragStop", function(s) s:StopMovingOrSizing(); SavePos(s) end)
  Skin(f)
  local pos = WM.db.pos
  if pos then f:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4]) else f:SetPoint("CENTER") end
  tinsert(UISpecialFrames, "InriWritMasterFrame")
  f:Hide()
  UI.frame = f

  -- title and footer bands
  local tb = f:CreateTexture(nil, "BACKGROUND", nil, 1)
  tb:SetPoint("TOPLEFT", 3, -3); tb:SetPoint("TOPRIGHT", -3, -3); tb:SetHeight(29); tb:SetColorTexture(0.83, 0.69, 0.22, 0.06)
  local fb = f:CreateTexture(nil, "BACKGROUND", nil, 1)
  fb:SetPoint("BOTTOMLEFT", 3, 3); fb:SetPoint("BOTTOMRIGHT", -3, 3); fb:SetHeight(66); fb:SetColorTexture(0, 0, 0, 0.35)
  local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  title:SetPoint("TOPLEFT", 12, -10)
  title:SetText(col("gold", "Inri's") .. " " .. col("white", "WritMaster"))
  UI.status = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  UI.status:SetPoint("LEFT", title, "RIGHT", 14, -1)

  local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", 2, 2)
  close:SetScale(0.85)

  -- always-visible toggle: open automatically at the Auction House
  UI.btnAutoAH = Button(f, "", 78, 18, function()
    local st = WM.db.settings
    st.autoAH = not st.autoAH
    WM.UpdateAutoAH()
    if UI.tab == 4 then WM:ShowTab(4) end
  end)
  UI.btnAutoAH:SetPoint("TOPRIGHT", -32, -8)
  UI.btnAutoAH:HookScript("OnEnter", function(s) GameTooltip:SetOwner(s, "ANCHOR_BOTTOM"); GameTooltip:SetText("Auto-open at the Auction House", 1, 0.82, 0)
    GameTooltip:AddLine("When on, WritMaster opens on the Writs tab whenever you open the Auction House and closes with it. Click to switch.", 1, 1, 1, true); GameTooltip:Show() end)
  UI.btnAutoAH:HookScript("OnLeave", function() GameTooltip:Hide() end)

  UI.favor = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  UI.favor:SetPoint("TOPRIGHT", -118, -13)

  Line(f, -32)

  -- tabs
  UI.tabs = {}
  local tabNames = { "Writs", "Crates", "Vendors", "Info" }
  for i, name in ipairs(tabNames) do
    local b = Button(f, name, 74, 20, function() WM:ShowTab(i) end)
    b:SetPoint("TOPLEFT", 10 + (i - 1) * 78, -38)
    UI.tabs[i] = b
  end

  -- filter bar (contents change per tab)
  UI.filters = CreateFrame("Frame", nil, f)
  UI.filters:SetPoint("TOPLEFT", 330, -38); UI.filters:SetPoint("TOPRIGHT", -10, -38); UI.filters:SetHeight(20)

  Line(f, -63)

  -- second filter row: profession buttons (Writs) on the left, search box on the right
  UI.filters2 = CreateFrame("Frame", nil, f)
  UI.filters2:SetPoint("TOPLEFT", 10, -67); UI.filters2:SetPoint("TOPRIGHT", -200, -67); UI.filters2:SetHeight(20)
  local sb = CreateFrame("EditBox", nil, f, "BackdropTemplate")
  sb:SetSize(180, 20); sb:SetPoint("TOPRIGHT", -12, -67)
  Skin(sb, { 0.05, 0.05, 0.05, 1 }, { 0.40, 0.33, 0.18, 1 }, true)
  sb:SetAutoFocus(false); sb:SetFontObject(GameFontHighlightSmall); sb:SetTextInsets(6, 20, 0, 0); sb:SetMaxLetters(40)
  sb.hint = sb:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  sb.hint:SetPoint("LEFT", 6, 0); sb.hint:SetText("Search")
  sb.clear = CreateFrame("Button", nil, sb)
  sb.clear:SetSize(14, 14); sb.clear:SetPoint("RIGHT", -3, 0)
  sb.clear.text = sb.clear:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  sb.clear.text:SetPoint("CENTER"); sb.clear.text:SetText("x")
  sb.clear:SetScript("OnClick", function() sb:SetText(""); sb:ClearFocus() end)
  sb.clear:Hide()
  sb:SetScript("OnTextChanged", function(self)
    local t = strtrim(self:GetText() or "")
    self.hint:SetShown(t == "" and not self:HasFocus()); self.clear:SetShown(t ~= "")
    local q = t ~= "" and strlower(t) or nil
    if q ~= WM.search then WM.search = q; UI.list.offset = 0; WM:Refresh() end
  end)
  sb:SetScript("OnEditFocusGained", function(self) self.hint:Hide() end)
  sb:SetScript("OnEditFocusLost", function(self) self.hint:SetShown(strtrim(self:GetText() or "") == "") end)
  sb:SetScript("OnEscapePressed", function(self) self:SetText(""); self:ClearFocus() end)
  sb:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
  UI.searchBox = sb

  Line(f, -91)

  UI.list = CreateList(f, -96, 74)
  UI.list:SetPoint("BOTTOMRIGHT", -8, 74)

  Line(f, -(H - 70))
  UI.detail1 = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  -- footer text: the first line hangs from the top of the footer, the hint text below it; each
  -- wraps to at most two lines, so the two can never run into each other
  UI.detail1:SetPoint("TOPLEFT", f, "BOTTOMLEFT", 12, 65); UI.detail1:SetPoint("RIGHT", -472, 0); UI.detail1:SetJustifyH("LEFT")
  UI.detail1:SetJustifyV("TOP")
  if UI.detail1.SetMaxLines then UI.detail1:SetMaxLines(2) end
  UI.detail2 = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  -- hint text hangs below the first line (up to two lines), so it can never run into it
  UI.detail2:SetPoint("TOPLEFT", UI.detail1, "BOTTOMLEFT", 0, -2); UI.detail2:SetPoint("RIGHT", -472, 0); UI.detail2:SetJustifyH("LEFT")
  UI.detail2:SetJustifyV("TOP")
  if UI.detail2.SetMaxLines then UI.detail2:SetMaxLines(2) end

  -- footer buttons: one row of equal buttons, equal gaps, counted from the right edge
  local BW = 70
  local function Slot(k) return -(12 + k * (BW + 5)) end
  WM.FooterSlot, WM.FooterButtonWidth = Slot, BW
  UI.btnWay = Button(f, "Waypoint", BW, 20, function() if UI.wayTarget then WM:Waypoint(unpack(UI.wayTarget)) end end)
  UI.btnWay:SetPoint("BOTTOMRIGHT", Slot(2), 12)
  UI.btnShop = Button(f, "Scan all", BW, 20, function() WM:ShopSelected() end)
  UI.btnShop:SetPoint("BOTTOMRIGHT", Slot(1), 12)
  UI.btnShop:HookScript("OnEnter", function(s)
    GameTooltip:SetOwner(s, "ANCHOR_TOP")
    GameTooltip:AddLine(s.text:GetText() or "Search")
    GameTooltip:AddLine(HasAuctionator() and "Searches the Auction House through Auctionator. Results show in Auctionator's Shopping tab, and the prices update here."
      or "Searches the Auction House itself (Auctionator isn't loaded) and keeps the lowest prices. Press again to stop.", 1, 1, 1, true)
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine(col("gold", "Nothing selected:") .. " every row in the list (follows your filters)", 1, 1, 1, true)
    GameTooltip:AddLine(col("gold", "One or more selected:") .. " just those rows", 1, 1, 1, true)
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine(col("grey", "Writs: the writ, the requested item and the sealed writ. Crates: the crate and its fill materials. A long list takes a few minutes; Auctionator's Full Scan refreshes every price at once."), 1, 1, 1, true)
    GameTooltip:Show()
  end)
  UI.btnShop:HookScript("OnLeave", function() GameTooltip:Hide() end)
  UI.btnList = Button(f, "Shop list", BW, 20, function() WM:ShoppingList() end)
  UI.btnList:SetPoint("BOTTOMRIGHT", Slot(3), 12)
  UI.btnList:SetActive(true)   -- primary action: always gold
  UI.btnPlan = Button(f, "Do today", BW, 20, function()
    local m = UI.list.multi
    if m and next(m) then
      local plan, all = PlanFor(UI.tab), true
      for q in pairs(m) do if not plan[q] then all = false end end
      for q in pairs(m) do plan[q] = ((not all) and not (UI.tab == 1 and IsCompleted(q))) or nil end
      WM:Refresh(); return
    end
    local e = UI.selected
    if not (e and e.key) then Print("Select a row first (Ctrl-click to pick several, or Shift-click rows).") return end
    local plan = PlanFor(UI.tab)
    if UI.tab == 1 and not plan[e.key] and IsCompleted(e.key) then
      Print("You already completed that writ. Writs can only be turned in once.") return
    end
    if plan[e.key] then plan[e.key] = nil else plan[e.key] = true end
    WM:Refresh()
  end)
  UI.btnPlan:SetPoint("BOTTOMRIGHT", Slot(4), 12)
  UI.btnDropAll = Button(f, "Drop all", BW, 20, function()
    local plan = PlanFor(UI.tab); for k in pairs(plan) do plan[k] = nil end
    UI.list.multi = false
    WM:Refresh()
  end)
  UI.btnDropAll:SetPoint("BOTTOMRIGHT", Slot(5), 12)
  UI.btnDropAll:HookScript("OnEnter", function(s) GameTooltip:SetOwner(s, "ANCHOR_TOP"); GameTooltip:SetText("Drop all", 1, 0.82, 0)
    GameTooltip:AddLine(UI.tab == 2 and "Removes every crate from today's list." or "Removes every writ from today's list.", 1, 1, 1, true); GameTooltip:Show() end)
  UI.btnDropAll:HookScript("OnLeave", function() GameTooltip:Hide() end)
  UI.btnPlan:HookScript("OnEnter", function(s) GameTooltip:SetOwner(s, "ANCHOR_TOP"); GameTooltip:SetText("Do today", 1, 0.82, 0)
    GameTooltip:AddLine("Adds the selected writ(s) or crate(s) to today's list (or removes them). Ctrl-click rows to select several first, or Shift-click a row to toggle it directly. The list clears at daily reset.", 1, 1, 1, true); GameTooltip:Show() end)
  UI.btnPlan:HookScript("OnLeave", function() GameTooltip:Hide() end)
  UI.btnList:HookScript("OnEnter", function(s) GameTooltip:SetOwner(s, "ANCHOR_TOP"); GameTooltip:SetText("Shop list", 1, 0.82, 0)
    GameTooltip:AddLine("Creates an Auctionator shopping list called 'WritMaster' for today's writs and crates: the writ or crate itself if you don't have it, plus the item (or its materials if crafting is cheaper) and the cheapest crate filling. With nothing planned it uses the writs in your bags. It is refreshed automatically when you open the Auction House.", 1, 1, 1, true); GameTooltip:Show() end)
  UI.btnList:HookScript("OnLeave", function() GameTooltip:Hide() end)
  UI.btnAuto = Button(f, "Auto order", BW, 20, function() WM:AutoRouteOrder() end)
  UI.btnAuto:SetPoint("BOTTOMRIGHT", Slot(3), 12)
  UI.btnAuto:HookScript("OnEnter", function(s) GameTooltip:SetOwner(s, "ANCHOR_TOP"); GameTooltip:SetText("Auto order", 1, 0.82, 0)
    GameTooltip:AddLine("Forgets the order you dragged the stops into and goes back to the shortest route.", 1, 1, 1, true); GameTooltip:Show() end)
  UI.btnAuto:HookScript("OnLeave", function() GameTooltip:Hide() end)
  UI.btnAuto:Hide()
  -- Buy next (only while the Auction House is open): one step of the shopping list per press
  UI.btnBuy = Button(f, "Buy next", BW, 20, function(_, mouse) if WM.BuyPress then WM.BuyPress(mouse) end end)
  UI.btnBuy:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  UI.btnBuy:SetPoint("BOTTOMRIGHT", Slot(0), 34)
  UI.btnBuy:HookScript("OnEnter", function(s) GameTooltip:SetOwner(s, "ANCHOR_TOP"); GameTooltip:SetText("Buy next", 1, 0.82, 0)
    GameTooltip:AddLine("Buys today's shopping list one item at a time. Press it again for each step: it finds the item, then Confirm buys it. Ore, leather and other stackables are bought in one go; writs and crates one copy per press.", 1, 1, 1, true)
    GameTooltip:AddLine("Never pays more than the price WritMaster planned with +25%: dearer items are skipped. Shift-click: buy the skipped item anyway (Confirm shows the total first). Right-click: skip this item. You can bind a key in Key Bindings > AddOns.", 0.6, 0.6, 0.6, true)
    GameTooltip:Show() end)
  UI.btnBuy:HookScript("OnLeave", function() GameTooltip:Hide() end)
  UI.buyText = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  UI.buyText:SetPoint("RIGHT", UI.btnBuy, "LEFT", -8, 0); UI.buyText:SetWidth(330); UI.buyText:SetJustifyH("RIGHT"); UI.buyText:SetWordWrap(false)
  UI.btnBuy:Hide(); UI.buyText:Hide()
  UI.btnRoute = Button(f, "Route", BW, 20, function() WM:RouteButton() end)
  UI.btnRoute:SetPoint("BOTTOMRIGHT", Slot(0), 12)

  UI.list.onEnter = function(row, item) if UI.tooltipFn then UI.tooltipFn(row, item) end end
  UI.list.onClick = function(item, btn) if UI.clickFn then UI.clickFn(item, btn) end end

  f:HookScript("OnHide", function() if WM.UpdateFillButton then WM.UpdateFillButton(false) end end)
  f:SetScript("OnShow", function()
    ScanBags()
    local ok, err = pcall(LearnFromQuestLog)
    if not ok then Print(col("red", "quest log scan failed: ") .. tostring(err)) end
    WM:Refresh()
  end)
end

-- filter widgets (rebuilt per tab)
local filterWidgets = {}
local filterWidgets2, groupBoxes = {}, {}
local function ClearFilters()
  for _, w in ipairs(filterWidgets) do w:Hide() end wipe(filterWidgets)
  for _, w in ipairs(filterWidgets2) do w:Hide() end wipe(filterWidgets2)
  for _, w in ipairs(groupBoxes) do w:Hide() end wipe(groupBoxes)
end
local function NextX2()
  local x = 0
  for _, o in ipairs(filterWidgets2) do x = x + o:GetWidth() + 4 end
  return x
end
-- a plain text label (not a button) that starts a bracketed group on the second filter row
local function BeginGroup2(text, w, tip)
  local l = CreateFrame("Frame", nil, UI.filters2)
  l:SetPoint("LEFT", NextX2(), 0)
  l.text = l:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  l.text:SetPoint("LEFT", 7, 0); l.text:SetText(text)
  l.text:SetTextColor(0.78, 0.66, 0.38)
  -- size the label to its text so it never touches the first option
  local tw = l.text:GetStringWidth()
  l:SetSize(math.max(w, (type(tw) == "number" and tw or 0) + 14), 20)
  UI.inGroup2 = true
  if tip then
    l:EnableMouse(true)
    l:SetScript("OnEnter", function(s) GameTooltip:SetOwner(s, "ANCHOR_BOTTOM"); GameTooltip:SetText(tip, 1, 1, 1, 1, true); GameTooltip:Show() end)
    l:SetScript("OnLeave", function() GameTooltip:Hide() end)
  end
  l.groupStart = true
  filterWidgets2[#filterWidgets2 + 1] = l
  return #filterWidgets2
end
-- draw a thin box around the label and its buttons, then leave a gap before the next group
local function EndGroup2(first)
  UI.inGroup2 = false
  local a, b = filterWidgets2[first], filterWidgets2[#filterWidgets2]
  local box = CreateFrame("Frame", nil, UI.filters2, "BackdropTemplate")
  Skin(box, { 0, 0, 0, 0.25 }, { 0.40, 0.33, 0.18, 0.8 }, true)
  box:SetPoint("TOPLEFT", a, "TOPLEFT", 0, 0); box:SetPoint("BOTTOM", a, "BOTTOM", 0, 0); box:SetPoint("RIGHT", b, "RIGHT", 2, 0)
  box:SetFrameLevel(math.max(0, UI.filters2:GetFrameLevel()))
  groupBoxes[#groupBoxes + 1] = box
  local gap = CreateFrame("Frame", nil, UI.filters2); gap:SetSize(10, 20)
  filterWidgets2[#filterWidgets2 + 1] = gap
end
local function AddFilter2(text, w, onClick, active, tip)
  -- options inside a bracketed group are a little shorter so the box frames them evenly
  local b = Button(UI.filters2, text, w, UI.inGroup2 and 16 or 20, onClick)
  b:SetPoint("LEFT", NextX2(), 0)
  b:SetActive(active)
  if tip then
    b:HookScript("OnEnter", function(s) GameTooltip:SetOwner(s, "ANCHOR_BOTTOM"); GameTooltip:SetText(tip, 1, 1, 1, 1, true); GameTooltip:Show() end)
    b:HookScript("OnLeave", function() GameTooltip:Hide() end)
  end
  filterWidgets2[#filterWidgets2 + 1] = b
  return b
end
local function AddFilter(text, w, onClick, active, tip)
  local b = Button(UI.filters, text, w, 20, onClick)
  local x = 0
  for _, o in ipairs(filterWidgets) do x = x + o:GetWidth() + 4 end
  b:SetPoint("LEFT", x, 0)
  b:SetActive(active)
  if tip then
    b:HookScript("OnEnter", function(s) GameTooltip:SetOwner(s, "ANCHOR_BOTTOM"); GameTooltip:SetText(tip, 1, 1, 1, 1, true); GameTooltip:Show() end)
    b:HookScript("OnLeave", function() GameTooltip:Hide() end)
  end
  filterWidgets[#filterWidgets + 1] = b
  return b
end

---------------------------------------------------------------------------
-- Header status
---------------------------------------------------------------------------
function WM.UpdateAutoAH()
  local b = UI.btnAutoAH
  if not b then return end
  local on = WM.db and WM.db.settings.autoAH
  b.text:SetText(on and col("gold", "AH auto: on") or col("grey", "AH auto: off"))
  b:SetActive(on and true or false)
end

local function UpdatePriceStale()
  local age = WritPriceAge()
  WM.priceStale = (age and age >= 1) and true or false
end

local function UpdateHeader()
  local name, reaction, cur, lo, hi = GetRep()
  local camp = WM.CAMP[PlayerFaction()]
  local standing = reaction and _G["FACTION_STANDING_LABEL" .. reaction] or "?"
  -- today's plan at a glance: what is left, what it costs, what can be delivered now
  local pn, prep, pcost, ready, need, buy = 0, 0, 0, 0, 0, 0
  for q in pairs(WM.Plan()) do
    local w = WM.byQuest[q]
    if w and not IsCompleted(q) then
      local e = EvalWrit(w)
      pn = pn + 1; prep = prep + w.r
      if (WM.owned[w.w] or 0) > 0 then
        if (WM.owned[w.i] or 0) >= (w.n or 1) then ready = ready + 1 else need = need + 1; pcost = pcost + (e.itemCost or 0) end
      else
        buy = buy + 1; pcost = pcost + (e.total or 0)
      end
    end
  end
  local today
  if pn > 0 then
    local parts = {}
    if ready > 0 then parts[#parts + 1] = col("green", ready .. " ready") end
    if need > 0 then parts[#parts + 1] = col("orange", need .. " need item") end
    if buy > 0 then parts[#parts + 1] = col("white", buy .. " to buy") end
    today = fmt("%s %d writs, %s rep%s  %s", col("gold", "Today:"), pn, col("white", prep),
      pcost > 0 and (", " .. Money(pcost, true)) or "", table.concat(parts, col("grey", " " .. SEP .. " ")))
  end
  if name and cur and hi and lo then
    local rep = fmt("%s  %s", col("gold", standing), col("white", fmt("%d / %d", cur - lo, max(1, hi - lo))))
    -- with a plan, the camp name makes way for the summary
    UI.status:SetText(today and (rep .. "   " .. today) or fmt("%s  %s", col("grey", camp.name), rep))
  else
    UI.status:SetText(col("grey", camp.name .. " — not discovered yet"))
  end
  local fav, icon = GetFavor()
  local ah = ""
  do
    -- freshness of writ prices: typical age of the prices in use
    local age = WritPriceAge()
    if not age and not HasTSM() and not HasAuctionator() then
      local t = OwnTable()
      if not (t and next(t)) then ah = col("orange", "no prices yet: press Scan all at the AH   ") end
    end
    -- Auctionator only records the calendar day an item was seen (local midnight), so 1 just means "yesterday"
    if age and age >= 2 then ah = col("orange", fmt("prices %dd old   ", age))
    elseif age == 1 then ah = col("grey", "prices 1d old   ") end
  end
  local reset = WM.ResetText and WM.ResetText() or ""
  WM.UpdateAutoAH()
  UI.favor:SetText(ah .. reset .. (fav and fmt("%s %s", col("white", fav), icon and ("|T" .. icon .. ":12|t") or col("gold", "Favor")) or ""))
end

---------------------------------------------------------------------------
-- Tab 1: Writs
---------------------------------------------------------------------------
local WRIT_COLS = {
  { title = "Requested item", w = 196, icon = true, sort = "name" },
  { title = "", w = 20, j = "CENTER" },
  { title = "Prof", w = 34, sort = "prof" },
  { title = "Qty", w = 26, j = "CENTER" },
  { title = "Tier", w = 44, sort = "tier" },
  { title = "Rep", w = 36, j = "RIGHT" },
  { title = "Writ", w = 76, j = "RIGHT", dim = true, price = true },
  { title = "Item", w = 82, j = "RIGHT", dim = true, price = true },
  { title = "Net cost", w = 82, j = "RIGHT", sort = "total", price = true },
  { title = "Rep/gold", w = 70, j = "RIGHT", sort = "eff", price = true },
  { title = "Customer zone", w = 168, sort = "zone" },
}

local function SrcTag(src)
  if src == "in bags" then return col("green", "+") end
  if src == "craft" then return col("blue", "c") end
  if src and src:find("sealed") then return col("orange", "~") end
  return ""
end

-- bought on the AH, waiting in the mailbox
local TEX_MAIL = "|TInterface\\Minimap\\Tracking\\Mailbox:13|t"
WM.LEGEND = "|TInterface\\RaidFrame\\ReadyCheck-Ready:12|t ready  |TInterface\\RaidFrame\\ReadyCheck-Waiting:12|t no item  |TInterface\\Minimap\\Tracking\\Mailbox:12|t in mail  |TInterface\\RaidFrame\\ReadyCheck-NotReady:12|t skipped  |TInterface\\MoneyFrame\\UI-GoldIcon:10|t buy  ~ sealed  c crafted  * partial"

local function WritCells(e)
  local w = e.w
  local name = ItemName(w.i) or ("item " .. w.i)
  local nameCol = e.owned and "green" or "white"
  local zone
  local cname, map = Customer(w)
  zone = map and (ZoneName(map) .. col("grey", " " .. SEP .. " " .. cname)) or (w.zh and (ZoneName(w.zh) .. col("grey", " " .. SEP .. " see marker")))
    or col("grey", e.owned and "learned on turn-in" or "unknown")
  -- status: ready to deliver / writ but no item / skipped in route / planned but still to buy
  local status = ""
  if not e.done then
    if e.owned then
      if RouteSkipped(w.q) then status = "|TInterface\\RaidFrame\\ReadyCheck-NotReady:13|t"
      elseif (WM.owned[w.i] or 0) >= (w.n or 1) then status = "|TInterface\\RaidFrame\\ReadyCheck-Ready:13|t"
      elseif WM.InMail and (WM.owned[w.i] or 0) + WM.InMail(w.i) >= (w.n or 1) then status = TEX_MAIL
      else status = "|TInterface\\RaidFrame\\ReadyCheck-Waiting:13|t" end
    elseif WM.InMail and WM.InMail(w.w) > 0 then status = TEX_MAIL
    elseif WM.Plan()[w.q] then status = "|TInterface\\MoneyFrame\\UI-GoldIcon:11|t" end
  end
  local eff
  if e.done then eff = col("grey", "done")
  elseif e.eff == huge then eff = col("green", "profit")
  elseif e.eff then
    local c = "grey"
    if e.complete and e.pct then
      -- red (poor) > yellow > green (best value), relative to every writ you can do
      local t = e.pct
      local r, g, b
      if t < 0.5 then r, g, b = 0.90, 0.35 + t * 1.0, 0.30 else r, g, b = 0.90 - (t - 0.5) * 1.1, 0.85, 0.30 + (t - 0.5) * 0.1 end
      c = fmt("ff%02x%02x%02x", floor(r * 255), floor(g * 255), floor(b * 255))
    elseif e.complete then c = "white" end
    eff = col(c, fmt(e.eff >= 100 and "%.0f" or "%.1f", e.eff))
  else eff = col("grey", "—") end
  return {
    (WM.Plan()[w.q] and col("gold", "> ") or "") .. col(nameCol, name) .. (e.done and col("grey", " (done)") or ""),
    status,
    col("grey", w.p),
    (w.n or 1) > 1 and col("white", w.n) or "",
    col(TIER_COL[w.t], ShortTier(w.t)),
    col("white", w.r),
    Money(e.writCost, true) .. SrcTag(e.writSrc),
    Money(e.itemCost, true) .. SrcTag(e.itemSrc),
    e.done and col("grey", "—") or e.complete and NetMoney(e.net, true) or (e.total and (Money(e.total, true) .. col("grey", "*")) or col("grey", "—")),
    eff,
    zone,
    icon = ItemIcon(w.i),
    dim = e.done,
    planned = WM.Plan()[w.q] == true,
  }
end

local function WritTooltip(row, e)
  local w = e.w
  RowTipOwner(row)
  GameTooltip:SetText(ItemName(w.i) or ("item " .. w.i), 1, 1, 1)
  GameTooltip:AddDoubleLine(col("gold", "Craftsman's Writ"), fmt("%s " .. SEP .. " %s " .. SEP .. " %d rep", WM.PROF_NAME[w.p] or w.p, WM.TIER_NAME[w.t], w.r))
  if w.s then GameTooltip:AddDoubleLine("Skill to craft", tostring(w.s), 0.8, 0.8, 0.8, 1, 1, 1) end
  GameTooltip:AddDoubleLine("Writ cost", Money(e.writCost) .. " " .. col("grey", e.writSrc or "no AH data"))
  local named, sealed = AHPrice(w.w), AHPrice(WM.SEALED[w.t])
  GameTooltip:AddDoubleLine(col("grey", "  named writ on AH"), Money(named))
  GameTooltip:AddDoubleLine(col("grey", "  sealed " .. WM.TIER_NAME[w.t] .. "'s writ"), Money(sealed))
  if e.done then GameTooltip:AddLine(col("red", "Already completed, can't turn in again.")) end
  if not e.done and WM.HaveLines then WM.HaveLines(GameTooltip, w) end
  local lvl = WM.TIER_LEVEL[w.t]
  if lvl and UnitLevel and (UnitLevel("player") or 0) < lvl then
    GameTooltip:AddLine(col("orange", fmt("Needs level %d to accept.", lvl)))
  end
  GameTooltip:AddDoubleLine("Item cost", Money(e.itemCost) .. " " .. col("grey", e.itemSrc or "no data"))
  GameTooltip:AddDoubleLine(col("grey", "  buy on AH"), Money(e.ahTotal))
  if e.parts then
    GameTooltip:AddDoubleLine(col("grey", e.known and "  craft (you know it)" or "  craft (recipe not known)"), Money(e.crTotal))
    for _, p in ipairs(e.parts) do
      GameTooltip:AddDoubleLine(col("grey", fmt("     %dx %s", p[2], ItemName(p[1]) or p[1])), Money(p[3] and p[3] * p[2]) .. col("grey", p[4] == "vendor" and " v" or ""))
    end
  else
    GameTooltip:AddLine(col("grey", "  open your profession window once to price crafting"), 1, 1, 1, true)
  end
  if e.total then
    GameTooltip:AddDoubleLine("Gold reward", "-" .. Money(e.reward) .. col("grey", " up to"))
    GameTooltip:AddDoubleLine("Total cost", Money(e.total))
    if e.net <= 0 and e.complete then GameTooltip:AddDoubleLine(col("green", "Profit"), col("green", "+") .. Money(-e.net) ..
      col("grey", (e.writSrc or ""):find("sealed") and " estimate (sealed writ price), full reward" or " if you get the full reward"))
    elseif e.net <= 0 then GameTooltip:AddDoubleLine("Net cost", col("grey", "missing a price"))
    else GameTooltip:AddDoubleLine("Net cost", Money(e.net)) end
  end
  for _, it in ipairs({ { w.w, "Writ" }, { w.i, "Item" } }) do
    local p, src, age = PriceInfo(it[1])
    if p then
      local when = src == "TSM" and "TSM app data" or (age == 0 and "seen today" or age == 1 and "seen yesterday" or fmt("%d days old", age or 0))
      GameTooltip:AddLine(col("grey", fmt("%s price: %s, %s", it[2], src == "scan" and "WritMaster scan" or src, when)))
    end
  end
  local cname, map, x, y, learned = Customer(w)
  if map then
    GameTooltip:AddDoubleLine("Customer", fmt("%s, %s (%.1f, %.1f)%s", cname, ZoneName(map), x, y, learned and col("grey", " learned") or ""))
  else
    GameTooltip:AddLine(col("orange", "Customer unknown: it is recorded automatically when you turn this writ in."), 1, 1, 1, true)
  end
  if WM.Plan()[w.q] then GameTooltip:AddLine(col("gold", "On today's list")) end
  if e.owned and not e.done then
    if RouteSkipped(w.q) then GameTooltip:AddLine(col("orange", "Left out of the route until the daily reset."))
    elseif (WM.owned[w.i] or 0) >= (w.n or 1) then GameTooltip:AddLine(col("green", "Ready to deliver: writ and item are in your bags."))
    else GameTooltip:AddLine(col("orange", "Writ in your bags, but not the item yet.")) end
  end
  GameTooltip:AddLine(col("grey", "Click: select " .. SEP .. " Ctrl-click: select several " .. SEP .. " Shift-click: add/remove from today " .. SEP .. " Alt-click: skip in route " .. SEP .. " Right-click: waypoint"), 1, 1, 1, true)
  GameTooltip:Show()
end

local function SelectWrit(e)
  local w = e.w
  UI.list.selected = e.key
  UI.selected = e
  local cname, map, x, y = Customer(w)
  UI.detail1:SetText(fmt("%s  %s  %s", col("gold", ItemName(w.i) or w.i),
    col("grey", "x" .. (w.n or 1)),
    map and fmt("deliver to %s, %s (%.1f, %.1f)", col("white", cname), col("gold", ZoneName(map)), x, y)
        or col("orange", "customer not mapped yet: follow the quest marker; it will be saved on turn-in")))
  local nearby = {}
  if map then
    for _, o in ipairs(WM.WRITS) do
      local _, m2 = Customer(o)
      if o ~= w and m2 == map and (WM.owned[o.w] or 0) > 0 then nearby[#nearby + 1] = ItemName(o.i) or o.i end
    end
  end
  UI.detail2:SetText(#nearby > 0 and ("Also in this zone from your bags: " .. table.concat(nearby, ", "))
    or WM.LEGEND)
  UI.wayTarget = map and { map, x, y, cname } or nil
  UI.btnPlan.text:SetText(WM.Plan()[w.q] and "Drop" or "Do today")
  UI.btnWay:SetEnabled(map ~= nil)
  UI.list:Render()
end

local function ShowMulti()
  local m = UI.list.multi
  if not (m and next(m)) then return end
  if UI.tab == 2 then
    local n, fav, cost, plan, all = 0, 0, 0, WM.CratePlan(), true
    for id in pairs(m) do
      for _, r in ipairs(UI.list.data) do
        if r.key == id then n = n + 1; fav = fav + (r.c.favor or 0); cost = cost + (r.total or 0) end
      end
      if not plan[id] then all = false end
    end
    UI.detail1:SetText(fmt("%s %d crates, %s Favor for about %s", col("gold", "Selected:"), n, col("white", fav), Money(cost)))
    UI.detail2:SetText("Ctrl-click to add or remove rows. Click a row without Ctrl to go back to one.")
    UI.btnPlan.text:SetText(all and "Drop" or "Do today")
    UI.list:Render()
    return
  end
  local n, rep, cost, plan, all = 0, 0, 0, WM.Plan(), true
  for q in pairs(m) do
    local w = WM.byQuest[q]
    if w then
      local e = EvalWrit(w)
      n = n + 1; rep = rep + w.r; cost = cost + (e.total or 0)
      if not plan[q] then all = false end
    end
  end
  UI.detail1:SetText(fmt("%s %d writs, %s rep for about %s", col("gold", "Selected:"), n, col("white", rep), Money(cost)))
  UI.detail2:SetText("Ctrl-click to add or remove rows. Click a row without Ctrl to go back to one.")
  UI.btnPlan.text:SetText(all and "Drop" or "Do today")
  UI.wayTarget = nil; UI.btnWay:SetEnabled(false)
  UI.list:Render()
end

local function ShowWrits()
  local s = WM.db.settings
  ClearFilters()
  for _, t in ipairs({ { "ALL", "All" }, { "J", "Jour" }, { "E", "Expert" }, { "A", "Artisan" } }) do
    AddFilter(t[2], 52, function() s.tier = t[1]; ShowWrits() end, s.tier == t[1])
  end
  AddFilter("Owned", 52, function() s.ownedOnly = not s.ownedOnly; ShowWrits() end, s.ownedOnly, "Only writs that are in your bags.")
  AddFilter("Hide done", 64, function() s.hideDone = not s.hideDone; ShowWrits() end, s.hideDone, "Hide writs you already completed. Each writ can only be turned in once.")
  AddFilter("Today", 50, function() s.planOnly = not s.planOnly; ShowWrits() end, s.planOnly,
    "Only the writs you picked for today (Shift-click a row or use the Do today button).")
  AddFilter("Craft", 46, function() s.craftOnly = not s.craftOnly; ShowWrits() end, s.craftOnly,
    "Prefer crafting cost over AH price for recipes you know.")
  local _, nMine = MyProfs()
  for _, t in ipairs({ { "ALL", "All", 36 }, { "MINE", "Mine", 46 }, { "AL", "Alch", 40 }, { "BL", "Smith", 44 },
                       { "EN", "Eng", 36 }, { "LW", "LW", 32 }, { "TA", "Tail", 36 } }) do
    local tip = t[1] == "MINE" and (nMine > 0 and "Only writs for the crafting professions this character knows."
      or "Only writs for your crafting professions. This character has none of the five writ professions, so all writs are shown.")
      or (t[1] == "ALL" and "Writs for every profession.") or ("Only " .. WM.PROF_NAME[t[1]] .. " writs.")
    AddFilter2(t[2], t[3], function() s.prof = t[1]; UI.list.offset = 0; ShowWrits() end, (s.prof or "ALL") == t[1], tip)
  end

  UI.list:SetColumns(WRIT_COLS, function(key)
    -- a new column starts in its natural order: best rep per gold first, everything else A-Z / cheapest first
    if s.sort == key then s.sortAsc = not s.sortAsc else s.sort, s.sortAsc = key, key ~= "eff" end
    ShowWrits()
  end, s.sort, s.sortAsc)
  UI.list.cellFn = WritCells
  UI.tooltipFn = WritTooltip
  UI.clickFn = function(e, btn)
    if btn == "LeftButton" and IsAltKeyDown and IsAltKeyDown() then
      local on = WM.ToggleRouteSkip(e.w.q)
      Print(fmt("%s %s", col("white", ItemName(e.w.i) or e.w.i), on and "is left out of the route until the daily reset." or "is back in the route."))
      ShowWrits(); return
    end
    if btn == "LeftButton" and IsShiftKeyDown and IsShiftKeyDown() then
      WM.TogglePlan(e.w.q); UI.selected = nil; UI.list.selected = nil; UI.list.multi = false; ShowWrits(); return
    end
    if btn == "LeftButton" and IsControlKeyDown and IsControlKeyDown() then
      local m = UI.list.multi or {}
      UI.list.multi = m
      if UI.selected and UI.selected.w then m[UI.selected.w.q] = true end
      if m[e.w.q] then m[e.w.q] = nil else m[e.w.q] = true end
      UI.selected, UI.list.selected = nil, nil
      if next(m) then ShowMulti() else UI.list.multi = false; ShowWrits() end
      return
    end
    UI.list.multi = false
    SelectWrit(e)
    if btn == "RightButton" and UI.wayTarget then WM:Waypoint(unpack(UI.wayTarget)) end
  end
  local rows = WritRows()
  for _, e in ipairs(rows) do e.key = e.w.q end
  UI.list:SetData(rows)
  UI.btnRoute:Show(); UI.btnShop:Show(); UI.btnWay:Show(); UI.btnList:Show(); UI.btnPlan:Show(); UI.btnDropAll:Show(); UI.btnDropAll:SetEnabled(next(PlanFor(UI.tab)) ~= nil); UI.btnPlan.text:SetText("Do today")
  UI.btnList.text:SetText(ShopLabel())
  if not UI.selected or not UI.selected.w then
    local own = 0
    for _, w in ipairs(WM.WRITS) do
      if (WM.owned[w.w] or 0) > 0 and not IsCompleted(w.q) then own = own + 1 end
    end
    local cdone, ctotal, repLeft = WM.CompletedCount()
    local progress = fmt("%s %d / %d writs, %s rep left to earn", col("gold", "Completed:"), cdone, ctotal, col("white", repLeft))
    local pn, pg = WM.ProfitCount()
    if pn > 0 then progress = progress .. fmt(". %s %d writs (+%s)", col("green", "Profitable now:"), pn, Money(pg)) end
    local pn, prep, pcost, pdone, pdoneRep = 0, 0, 0, 0, 0
    for q in pairs(WM.Plan()) do
      local w = WM.byQuest and WM.byQuest[q]
      if w then
        local e = EvalWrit(w)
        pn = pn + 1
        if e.done then pdone = pdone + 1; pdoneRep = pdoneRep + w.r else prep = prep + w.r; pcost = pcost + (e.total or 0) end
      end
    end
    if pn > 0 and pdone == pn then
      UI.detail1:SetText(fmt("%s all %d writs turned in, %s rep earned. Drop all to plan more.", col("gold", "Today:"), pn, col("green", pdoneRep)) .. "\n" .. progress)
    elseif pn > 0 then
      UI.detail1:SetText(fmt("%s %d of %d writs left, %s rep for about %s%s", col("gold", "Today:"), pn - pdone, pn, col("white", prep), Money(pcost),
        pdone > 0 and col("grey", fmt("  (%d turned in, %d rep)", pdone, pdoneRep)) or "") .. "\n" .. progress)
    else
      UI.detail1:SetText(progress .. col("grey", fmt(". In bags: %d. Shift-click to plan.", own)))
    end
    local age = WritPriceAge()
    if age and age >= 1 then
      UI.detail2:SetText(col("orange", age == 1 and "Prices are from yesterday." or fmt("Prices are %d days old.", age)) ..
        " Press Scan all at the AH to refresh.")
    else
      UI.detail2:SetText(WM.LEGEND)
    end
    UI.btnWay:SetEnabled(false)
  end
end

-- Label for the Search button: "Scan all" with nothing selected, "Search AH" otherwise.
function WM.UpdateShopLabel()
  if not (UI.btnShop and UI.list) then return end
  local m = UI.list.multi
  local sel = (m and next(m)) or (UI.selected and (UI.selected.w or UI.selected.c))
  UI.btnShop.text:SetText(sel and "Search AH" or "Scan all")
end

-- Search the AH (via Auctionator) for the selected rows, or every row in the list when nothing is selected.
function WM:ShopSelected()
  local useAuctionator = HasAuctionator() and type(Auctionator.API.v1.MultiSearchExact) == "function"
  -- a built-in scan is running: pressing again stops it
  if WM.NativeScanRunning and WM.NativeScanRunning() then WM.StopNativeScan(true) return end
  local terms, seen, missing = {}, {}, 0
  local ids, seenId = {}, {}
  local function add(id)
    if not id then return end
    if not seenId[id] then seenId[id] = true; ids[#ids + 1] = id end
    local n = ItemName(id)
    if not n then missing = missing + 1 elseif not seen[n] then seen[n] = true; terms[#terms + 1] = n end
  end
  local function addWrit(w, owned)
    add(w.i)
    if not owned then add(w.w); add(WM.SEALED[w.t]) end
  end
  local function addCrate(c)
    add(c.id)
    for _, o in ipairs(c.opts) do add(o[1]) end
  end
  local m = UI.list.multi
  local data = UI.list.data or {}
  local all = false
  if UI.tab == 2 then
    if m and next(m) then
      for _, r in ipairs(data) do if r.c and m[r.key] then addCrate(r.c) end end
    elseif UI.selected and UI.selected.c then
      addCrate(UI.selected.c)
    else
      all = true
      for _, r in ipairs(data) do if r.c then addCrate(r.c) end end
    end
  else
    if m and next(m) then
      for q in pairs(m) do
        local w = WM.byQuest and WM.byQuest[q]
        if w then addWrit(w, (WM.owned[w.w] or 0) > 0) end
      end
    elseif UI.selected and UI.selected.w then
      addWrit(UI.selected.w, UI.selected.owned)
    else
      all = true
      for _, r in ipairs(data) do if r.w then addWrit(r.w, r.owned) end end
    end
  end
  -- no Auctionator: WritMaster searches the AH itself and keeps the prices
  if not useAuctionator then
    if #ids == 0 then Print("Nothing to search in this list.") return end
    if WM.StartNativeScan then WM.StartNativeScan(ids) end
    return
  end
  if #terms == 0 then
    Print(missing > 0 and "Item names are still loading. Press it again in a moment." or "Nothing to search in this list."); return
  end
  -- with the amount still needed, so buying from Auctionator's results starts at that amount, not at
  -- everything listed (MultiSearchAdvanced; older Auctionator versions only have MultiSearchExact)
  local ok, err
  local api = Auctionator.API.v1
  if type(api.MultiSearchAdvanced) == "function" then
    local needBy = {}
    local okN, list = pcall(WM.ShopNeeds, WM)
    if okN and type(list) == "table" then for _, x in ipairs(list) do needBy[x.name] = x.qty end end
    local adv = {}
    for i, n in ipairs(terms) do adv[i] = { searchString = n, isExact = true, quantity = needBy[n] or 1 } end
    ok, err = pcall(api.MultiSearchAdvanced, CALLER, adv)
  else
    ok, err = pcall(api.MultiSearchExact, CALLER, terms)
  end
  if not ok then Print("Open the Auction House first. (" .. tostring(err) .. ")"); return end
  if all or #terms > 3 then
    local msg = fmt("Searching %d items in Auctionator's Shopping tab.", #terms)
    if missing > 0 then msg = msg .. fmt(" %d names were still loading; press again to include them.", missing) end
    if #terms > 40 then msg = msg .. " This takes a few minutes. Auctionator's Full Scan refreshes every price at once." end
    Print(msg)
  end
end

---------------------------------------------------------------------------
-- Tab 2: Crates
---------------------------------------------------------------------------
local CRATE_COLS = {
  { title = "Waylaid crate", w = 190, icon = true },
  { title = "Lvl", w = 34, j = "CENTER" },
  { title = "Favor", w = 46, j = "RIGHT" },
  { title = "Cheapest fill", w = 220 },
  { title = "Fill cost", w = 80, j = "RIGHT", price = true },
  { title = "Crate AH", w = 76, j = "RIGHT", price = true },
  { title = "Total", w = 80, j = "RIGHT", price = true },
  { title = "Favor/gold", w = 74, j = "RIGHT", price = true },
  { title = "Have", w = 34, j = "CENTER" },
}

local function EvalCrate(c)
  local e = { c = c, key = c.id }
  for _, o in ipairs(c.opts) do
    local p = AHPrice(o[1])
    -- materials in your bags are not free: always price the full stack at AH value
    local cost = p and p * o[2] or nil
    if cost and (not e.fill or cost < e.fill) then e.fill, e.opt = cost, o end
  end
  e.crate = AHPrice(c.id)
  e.have = WM.owned[c.id] or 0
  -- a crate in your bags is not free either
  if e.fill and e.crate then e.total = e.fill + e.crate end
  if e.total and c.favor then e.eff = e.total > 0 and c.favor / (e.total / GOLD) or huge end
  return e
end

local ShowCrates
function ShowCrates()
  ClearFilters()
  local note = AddFilter("Crates give Merchant's Favor, not rep", 230, function() end, false,
    "Reputation comes from writs. Crates are for Favor (recipes, mount, pet, toy, titles). After Friendly, a Forged Delivery Receipt turns an empty crate into 50 rep.")
  note:SetActive(false)
  UI.list:SetColumns(CRATE_COLS)
  UI.list.cellFn = function(e)
    local c = e.c
    local fill
    if e.opt then
      local have = WM.owned[e.opt[1]] or 0
      fill = fmt("%d x %s", e.opt[2], ItemName(e.opt[1]) or e.opt[1])
      if have > 0 then fill = fill .. col("green", fmt(" (have %d)", min(have, e.opt[2]))) end
    else
      fill = col("grey", "no AH data for any option")
    end
    local eff = e.eff == huge and col("green", "free") or (e.eff and col("white", fmt("%.1f", e.eff)) or col("grey", "—"))
    return {
      (WM.CratePlan()[c.id] and col("gold", WM.CrateCount(c.id) > 1 and fmt("%dx ", WM.CrateCount(c.id)) or "> ") or "") .. col("white", c.name), col("grey", c.lvl), c.favor and col("gold", c.favor) or col("grey", "?"),
      fill, Money(e.fill, true), Money(e.crate, true), Money(e.total, true), eff,
      e.have > 0 and col("green", e.have) or col("grey", "0"),
      icon = ItemIcon(c.id),
      planned = WM.CratePlan()[c.id] ~= nil,
    }
  end
  UI.tooltipFn = function(row, e)
    local c = e.c
    RowTipOwner(row)
    GameTooltip:SetText("Waylaid Crate: " .. c.name, 1, 0.82, 0)
    GameTooltip:AddDoubleLine("Tier / level", c.tier .. " / " .. c.lvl)
    GameTooltip:AddDoubleLine("Merchant's Favor (white crate)", c.favor and tostring(c.favor) or "unconfirmed")
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine(col("gold", "Fill with ONE of:"))
    for _, o in ipairs(c.opts) do
      local p = AHPrice(o[1])
      GameTooltip:AddDoubleLine(fmt("  %d x %s", o[2], ItemName(o[1]) or o[1]), Money(p and p * o[2]) ..
        ((WM.owned[o[1]] or 0) > 0 and col("green", fmt(" (have %d)", WM.owned[o[1]])) or ""))
    end
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine(col("grey", "Turn in to " .. WM.CAMP[PlayerFaction()].intake .. " at " .. WM.CAMP[PlayerFaction()].where), 1, 1, 1, true)
    local cn = WM.CrateCount(c.id)
    if cn > 0 then GameTooltip:AddLine(col("gold", cn > 1 and fmt("On today's list: %d crates", cn) or "On today's list")) end
    GameTooltip:AddLine(col("grey", "Click: select " .. SEP .. " Ctrl-click: select several"), 1, 1, 1, true)
    GameTooltip:AddLine(col("grey", "Shift-click: add one to today " .. SEP .. " Shift-right-click: remove one"), 1, 1, 1, true)
    GameTooltip:Show()
  end
  UI.clickFn = function(e, btn)
    if IsShiftKeyDown and IsShiftKeyDown() and (btn == "LeftButton" or btn == "RightButton") then
      WM.AddCrate(e.key, btn == "LeftButton" and 1 or -1)
      UI.selected, UI.list.selected, UI.list.multi = nil, nil, false; ShowCrates(); return
    end
    if btn == "LeftButton" and IsControlKeyDown and IsControlKeyDown() then
      local m = UI.list.multi or {}
      UI.list.multi = m
      if UI.selected and UI.selected.key then m[UI.selected.key] = true end
      if m[e.key] then m[e.key] = nil else m[e.key] = true end
      UI.selected, UI.list.selected = nil, nil
      if next(m) then ShowMulti() else UI.list.multi = false; ShowCrates() end
      return
    end
    UI.list.multi = false
    UI.selected = e; UI.list.selected = e.key
    UI.btnPlan.text:SetText(WM.CratePlan()[e.key] and "Drop" or "Do today")
    UI.list:Render()
  end
  local rows = {}
  for _, c in ipairs(WM.CRATES) do
    local names = { c.name }
    for _, o in ipairs(c.opts) do names[#names + 1] = ItemName(o[1]) end
    if Matches(unpack(names)) then rows[#rows + 1] = EvalCrate(c) end
  end
  table.sort(rows, function(a, b)
    if (a.eff ~= nil) ~= (b.eff ~= nil) then return a.eff ~= nil end
    if a.eff and b.eff and a.eff ~= b.eff then return a.eff > b.eff end
    return a.c.id < b.c.id
  end)
  UI.list:SetData(rows)
  local camp = WM.CAMP[PlayerFaction()]
  local pn, pfav, pcost = 0, 0, 0
  for _, r in ipairs(rows) do
    local cn = WM.CrateCount(r.key)
    if cn > 0 then pn = pn + cn; pfav = pfav + (r.c.favor or 0) * cn; pcost = pcost + (r.total or 0) * cn end
  end
  if pn > 0 then
    UI.detail1:SetText(fmt("%s %d crates, %s Favor for about %s. Hand in to %s.", col("gold", "Today:"), pn, col("white", pfav), Money(pcost), col("white", camp.intake)))
  else
    UI.detail1:SetText(fmt("Hand in filled crates to %s, %s.", col("white", camp.intake), col("gold", camp.where)))
  end
  UI.detail2:SetText("Sorted by Favor per gold. Shift-click: plan one more, Shift-right-click: one less. Fill crate fills the crates in your bags.")
  UI.wayTarget = { camp.map, camp.x, camp.y, camp.intake }
  UI.btnWay:SetEnabled(true); UI.btnShop:Show(); UI.btnRoute:Hide(); UI.btnWay:Show()
  UI.btnList:Show(); UI.btnPlan:Show(); UI.btnDropAll:Show(); UI.btnDropAll:SetEnabled(next(PlanFor(UI.tab)) ~= nil); UI.btnPlan.text:SetText("Do today"); UI.btnList.text:SetText(ShopLabel())
end

---------------------------------------------------------------------------
-- Tab 3: Vendors (everything bought with Merchant's Favor)
---------------------------------------------------------------------------
local VENDOR_COLS = {
  { title = "Item", w = 300, icon = true },
  { title = "Favor", w = 60, j = "RIGHT" },
  { title = "Rep", w = 70, j = "CENTER" },
  { title = "Skill", w = 50, j = "CENTER" },
  { title = "Status", w = 120 },
  { title = "AH value", w = 90, j = "RIGHT" },
  { title = "Notes", w = 140 },
}
local REPNAME = { F = "Friendly", H = "Honored", R = "Revered", E = "Exalted" }

local function ShowVendors()
  local s = WM.db.settings
  ClearFilters()
  for i, v in ipairs(WM.VENDORS) do
    local short = ({ Alchemy = "Alch", Blacksmithing = "Smith", Enchanting = "Ench", Engineering = "Eng", Leatherworking = "LW",
                     Tailoring = "Tail", Cooking = "Cook", ["Supply Officer"] = "Misc", Mount = "Mount", ["Uncertified Scribe"] = "Scribe" })[v.prof] or v.prof
    AddFilter(short, 44, function() s.vendorProf = i; ShowVendors() end, s.vendorProf == i, v.prof)
  end
  local v = WM.VENDORS[s.vendorProf] or WM.VENDORS[1]
  local faction = PlayerFaction()
  local favor = GetFavor() or 0
  local _, reaction = GetRep()
  local REPLVL = { F = 5, H = 6, R = 7, E = 8 }
  UI.list:SetColumns(VENDOR_COLS)
  UI.list.cellFn = function(it)
    local cost = WM.db.vendorCost[it[1]] or it[2]
    local learnedCost = WM.db.vendorCost[it[1]] ~= nil
    local status
    local needRep = it[3] and reaction and REPLVL[it[3]] and reaction < REPLVL[it[3]]
    if not cost then status = col("grey", "cost unknown")
    elseif needRep and favor >= cost then status = col("orange", "needs " .. (REPNAME[it[3]] or it[3]))
    elseif favor >= cost then status = col("green", "affordable")
    else status = col("red", fmt("need %d Favor", cost - favor)) end
    return {
      col("white", ItemName(it[1]) or ("item " .. it[1])),
      cost and (col("gold", cost) .. (learnedCost and "" or col("grey", ""))) or col("grey", "?"),
      it[3] and col("white", REPNAME[it[3]] or it[3]) or col("grey", "—"),
      it[4] and col("white", it[4]) or col("grey", "—"),
      status,
      Money(AHPrice(it[1]), true),
      (it[6] and not (learnedCost and it[6]:find("Favor cost")) and col("orange", it[6])) or (it[5] and col("grey", it[5] == "A" and "Alliance" or "Horde")) or "",
      icon = ItemIcon(it[1]),
      dim = it[5] and ((it[5] == "A") ~= (faction == "Alliance")),
    }
  end
  UI.tooltipFn = function(row, it)
    RowTipOwner(row)
    local link = ItemLink(it[1])
    if link then GameTooltip:SetHyperlink(link) else GameTooltip:SetText(ItemName(it[1]) or ("item " .. it[1])) end
    local cost = WM.db.vendorCost[it[1]] or it[2]
    GameTooltip:AddLine(" ")
    GameTooltip:AddDoubleLine(col("gold", "Merchant's Favor"), cost and tostring(cost) or "unconfirmed")
    if WM.db.vendorCost[it[1]] then GameTooltip:AddLine(col("grey", "Price confirmed at the vendor."))
    else GameTooltip:AddLine(col("grey", "Guide price; confirmed automatically when you open this vendor."), 1, 1, 1, true) end
    GameTooltip:Show()
  end
  UI.clickFn = function(it) UI.list.selected = it.key; UI.list:Render() end
  local rows = {}
  for _, it in ipairs(v.items) do
    if not (it[5] and ((it[5] == "A") ~= (faction == "Alliance"))) and Matches(ItemName(it[1])) then
      it.key = it[1]
      rows[#rows + 1] = it
    end
  end
  table.sort(rows, function(a, b)
    local ca, cb = WM.db.vendorCost[a[1]] or a[2] or 99999, WM.db.vendorCost[b[1]] or b[2] or 99999
    if ca ~= cb then return ca < cb end
    if (a[4] or 0) ~= (b[4] or 0) then return (a[4] or 0) < (b[4] or 0) end
    return a[1] < b[1]
  end)
  UI.list:SetData(rows)
  local npc = faction == "Alliance" and v.ally or v.horde
  local camp = WM.CAMP[faction]
  UI.detail1:SetText(fmt("%s vendor: %s  %s", col("gold", v.prof), col("white", npc[1]),
    npc[2] and col("grey", fmt("(%.1f, %.1f) %s", npc[2], npc[3], ZoneName(camp.map))) or ""))
  UI.detail2:SetText(fmt("You have %s Merchant's Favor. %d items. Prices are confirmed when you open the vendor.", col("white", favor), #rows))
  UI.wayTarget = npc[2] and { camp.map, npc[2], npc[3], npc[1] } or { camp.map, camp.x, camp.y, camp.intake }
  UI.btnWay:SetEnabled(true); UI.btnShop:Hide(); UI.btnRoute:Hide(); UI.btnWay:Show(); UI.btnList:Hide(); UI.btnPlan:Hide(); UI.btnDropAll:Hide()
end

---------------------------------------------------------------------------
-- Tab 4: Info
---------------------------------------------------------------------------
local INFO_COLS = { { title = "Reputation & Merchant's Favor", w = 820 } }
function WM.SetScale(v)
  v = math.max(0.8, math.min(1.5, v or 1))
  WM.db.settings.scale = v
  if UI.frame then UI.frame:SetScale(v) end
end

local function ShowInfo()
  ClearFilters()
  local st = WM.db.settings
  AddFilter("Auto-open at AH", 104, function() st.autoAH = not st.autoAH; WM.UpdateAutoAH(); ShowInfo() end, st.autoAH, "Open the writ list when you open the Auction House.")
  AddFilter("Auto-open at camp", 112, function() st.autoCamp = not st.autoCamp; ShowInfo() end, st.autoCamp, "Open WritMaster when you talk to a camp vendor or the crate hand-in NPC.")
  AddFilter("Minimap", 60, function() st.minimap = not st.minimap; if WM.UpdateMinimap then WM.UpdateMinimap() end; ShowInfo() end, st.minimap)
  AddFilter("Row tips need Shift", 124, function() st.tipShift = not st.tipShift; ShowInfo() end, st.tipShift,
    "Only show the tooltip for a list row while you hold Shift.")
  AddFilter("Tooltips", 60, function() st.tooltips = not st.tooltips; ShowInfo() end, st.tooltips, "Add WritMaster info to item tooltips.")
  AddFilter("Route arrow", 84, function() st.arrow = not st.arrow; WM.UpdateArrow(); ShowInfo() end, st.arrow,
    "A small arrow that points at the next stop while a route is running. Drag it to move it. Not shown when TomTom is installed (TomTom has its own arrow).")
  local g = BeginGroup2("Window size", 66, "Size of the WritMaster window. Also: /writ scale 80 to 150")
  for _, v in ipairs({ 0.9, 1, 1.1, 1.25 }) do
    AddFilter2(fmt("%d%%", v * 100), 40, function() WM.SetScale(v); ShowInfo() end, math.abs((st.scale or 1) - v) < 0.01)
  end
  EndGroup2(g)
  AddFilter2("Prefer TSM", 80, function() st.preferTSM = not st.preferTSM; wipe(priceCache); ShowInfo() end, st.preferTSM,
    HasTSM() and "Use TradeSkillMaster prices first and Auctionator only where TSM has none. Off: Auctionator first, TSM as backup."
    or "TradeSkillMaster isn't loaded. When it is, WritMaster uses its prices wherever Auctionator has none.")
  AddFilter2("Login summary", 100, function() st.loginSummary = not st.loginSummary; ShowInfo() end, st.loginSummary,
    "When you log in, print how many writs in your bags are ready to deliver.")
  UI.list:SetColumns(INFO_COLS)
  UI.list.cellFn = function(it) return { it.text } end
  UI.tooltipFn = nil
  UI.clickFn = nil
  local lines = {}
  local function add(t) lines[#lines + 1] = { text = t, key = #lines + 1 } end
  local faction = PlayerFaction()
  local camp = WM.CAMP[faction]
  local name, reaction, cur = GetRep()
  add(col("gold", camp.name) .. col("grey", "  —  " .. camp.where))
  do
    -- where the numbers come from, so two characters showing different prices makes sense
    local srcs = {}
    if st.preferTSM and HasTSM() then srcs[#srcs + 1] = "TSM (TSM app data)" end
    if HasAuctionator() then srcs[#srcs + 1] = "Auctionator" end
    local own = WM.db.prices and WM.db.prices[OwnKey()]
    if own and next(own) then srcs[#srcs + 1] = "WritMaster's own scan" end
    if not st.preferTSM and HasTSM() then srcs[#srcs + 1] = "TSM as backup" end
    local known = 0
    for _ in pairs(WM.cdb.known or {}) do known = known + 1 end
    add(col("gold", "Prices") .. col("grey", fmt("  %s. %s auction house on %s: each faction has its own AH, so prices differ between Alliance and Horde characters.",
      #srcs > 0 and table.concat(srcs, ", ") or "none yet (press Scan all at the AH)", faction, GetRealmName and GetRealmName() or "this realm")))
    add(col("grey", fmt("  Crafting costs use the recipes this character knows (%d writ recipes), so they can differ between your characters too.", known)))
  end
  if cur then
    local nextGoal
    for _, g in ipairs(WM.REP_GOALS) do if cur < g[2] then nextGoal = g; break end end
    if nextGoal then
      -- goal planner: writs are one-time now, so the plan is "which of the writs you have left, best value first"
      local evals, unpriced = {}, 0
      for _, w in ipairs(WM.WRITS) do
        if not (w.ao and faction == "Horde") and not IsCompleted(w.q) then
          local e = EvalWrit(w)
          if e.complete and e.total then evals[#evals + 1] = e else unpriced = unpriced + 1 end
        end
      end
      table.sort(evals, function(a, b) return a.cpr < b.cpr end)
      local cdone, ctotal, repLeft = WM.CompletedCount()
      add(col("gold", "Goal planner") .. col("grey", fmt("  %d of %d writs left, %s rep. Best value first, net of the gold reward:",
        ctotal - cdone, ctotal, repLeft)))
      if #evals > 0 then
        local shown = 0
        for _, g in ipairs(WM.REP_GOALS) do
          if cur < g[2] and (shown == 0 or g[1] == "Exalted") then
            local need = g[2] - cur
            local rep, gold, n = 0, 0, 0
            for _, e in ipairs(evals) do
              if rep >= need then break end
              rep = rep + e.w.r; gold = gold + e.net; n = n + 1
            end
            if rep >= need then
              add(fmt("  %s: %s rep to go, the %s best-value writs, %s", col("gold", g[1]), col("white", need), col("white", n),
                gold <= 0 and ("which pay you about " .. col("green", "+") .. Money(-gold)) or ("for about " .. Money(gold))))
            else
              add(fmt("  %s: %s rep to go. All %d priced writs left give %s rep (%s %s), %s short.", col("gold", g[1]), col("white", need), n,
                col("white", rep), gold <= 0 and "they pay you" or "for", NetMoney(gold), col("orange", need - rep)))
            end
            shown = shown + 1
          end
        end
        if unpriced > 0 then add("  " .. col("grey", fmt("%d writs left have no price yet (scan them at the AH).", unpriced))) end
        add("  " .. col("grey", "One-time quests also give rep: Shipping Label 2,000, You're Hired! 3,000, Special Deliveries 4,000."))
      else
        add("  " .. col("grey", ctotal - cdone > 0 and "No writ prices yet. Run an Auctionator scan at the Auction House." or "You have completed every writ."))
      end
    else
      add("  " .. col("green", "Exalted. Nice."))
    end
  end
  add(" ")
  for _, l in ipairs(WM.FAVOR_INFO) do add("  " .. col("white", l)) end
  add(" ")
  -- completed writs (one-time quests since the 2026-12-08 hotfix)
  do
    local cdone, ctotal, repLeft, per = WM.CompletedCount()
    add(col("gold", "Completed writs") .. col("grey", fmt("  %d / %d, %s rep left to earn (each writ can be turned in once)", cdone, ctotal, repLeft)))
    local parts = {}
    for _, t in ipairs({ "J", "E", "A" }) do
      parts[#parts + 1] = fmt("%s %d / %d", WM.TIER_NAME[t], per[t].done, per[t].total)
    end
    add("  " .. col("white", table.concat(parts, "     ")))
  end
  add(" ")
  add(col("gold", "Commands"))
  add("  /writ (or /writmaster, /iwm)  toggle window       /writ route  print the delivery route in chat")
  add("  /writ list  Auctionator shopping list       /writ mm  toggle minimap button       /writ scale 80-150  window size")
  add("  Ctrl-click to select several writs, then Do today; Shift-click toggles one. Drop all or /writ clear empties the plan")
  add("  Alt-click a writ to skip it in the route until the daily reset (red cross); Alt-click again to bring it back")
  add("  /writ profit  list the writs that make gold at current prices       /writ scan  re-read bags       /writ reset  reset window position")
  add("  /writ forget  clear learned customers")
  add("  /writ vendor  print a camp vendor's Favor prices (with the vendor window open)")
  add(" ")
  add(col("gold", "Tips"))
  add("  Route button: your route in the window, next stop in gold, boats included. Click a stop for a waypoint.")
  add("  The next stop is set by itself after each turn-in and when you arrive on the other continent.")
  add("  At the AH, Buy next buys today's list one item at a time (press, then Confirm). Fill crate fills the crates in your bags, one per press.")
  add("  While a route runs, a small arrow points at the next stop (drag to move, right-click or /writ arrow to turn off).")
  add("  Drag stops in the route to do them in your own order (kept until the daily reset). Auto order or /writ route auto undoes it.")
  add("  Open each profession window once so WritMaster can price crafting from materials.")
  add("  Customers for writs marked 'unknown' are saved automatically the first time you turn one in.")
  add("  Run an Auctionator full scan (or browse the AH) to refresh prices.")
  add(" ")
  local ver = (C_AddOns and C_AddOns.GetAddOnMetadata or GetAddOnMetadata or function() end)(ADDON, "Version")
  if not ver or ver:find("@") then ver = "dev" end
  add(col("gold", "About") .. col("grey", "   Inri's WritMaster " .. ver .. "  " .. SEP .. "  Author: Inri"))
  add("  |cff04cca4Development is done by a hardworking AI (& 1 lazy human)|r")
  add("  " .. col("white", "Ideas, bugs or a missing customer?") .. col("grey", "  github.com/DrMally5/InriWritMaster/issues  " .. SEP .. "  requests get built"))
  UI.list:SetData(lines)
  UI.detail1:SetText(fmt("Camp: %s", col("white", camp.where)))
  UI.detail2:SetText("Data decoded from your Questie database and Forever guides. Unconfirmed values are marked and learned in game.")
  UI.wayTarget = { camp.map, camp.x, camp.y, camp.intake }
  UI.btnWay:SetEnabled(true); UI.btnShop:Hide(); UI.btnRoute:Show(); UI.btnWay:Show(); UI.btnList:Hide(); UI.btnPlan:Hide(); UI.btnDropAll:Hide()
end

---------------------------------------------------------------------------
-- Route view (the Route button shows the delivery route in the list area)
---------------------------------------------------------------------------
local ROUTE_COLS = {
  { title = "#", w = 30, j = "CENTER" },
  { title = "Stop", w = 190, icon = true },
  { title = "Zone", w = 150 },
  { title = "Where", w = 80 },
  { title = "Deliver", w = 384 },
}
local TEX_READY = "|TInterface\\RaidFrame\\ReadyCheck-Ready:13|t"
local TEX_WAIT = "|TInterface\\RaidFrame\\ReadyCheck-Waiting:13|t"
local TEX_NO = "|TInterface\\RaidFrame\\ReadyCheck-NotReady:13|t"

local function RouteItems(items, c)
  local names = {}
  for _, w in ipairs(items) do names[#names + 1] = col(c, ItemName(w.i) or ("item " .. w.i)) end
  return table.concat(names, ", ")
end

local function ShowRoute()
  ClearFilters()
  local R = WM:BuildRoute()
  WM.routeActive = R.deliveries > 0
  local rows = {}
  local function add(r) r.key = #rows + 1; rows[#rows + 1] = r end
  -- delivered today, grouped per customer
  local done, doneOrder = {}, {}
  for q, d in pairs(WM.delivered or {}) do
    if IsCompleted(q) or q == WM.lastJustDone then
      local k = d.name .. tostring(d.map)
      if not done[k] then done[k] = { d = d, items = {} }; doneOrder[#doneOrder + 1] = k end
      table.insert(done[k].items, WM.byQuest[q])
    end
  end
  for _, k in ipairs(doneOrder) do
    local g = done[k]
    add({ kind = "done", map = g.d.map, x = g.d.x, y = g.d.y, name = g.d.name, cells = { TEX_READY, col("grey", g.d.name),
      col("grey", ZoneName(g.d.map) or ""), "", col("grey", "delivered: " .. RouteItems(g.items, "grey")), dim = true } })
  end
  local n, firstStop, stopKeys = 0, true, {}
  local manual = WM.RouteOrder() ~= nil
  for _, st in ipairs(R.ordered) do
    if st.dock then
      add({ kind = "dock", si = n + 1, map = st.map, x = st.x, y = st.y, name = st.name, cells = { col("orange", ">"),
        col("orange", "Take the " .. st.kind:lower() .. " to " .. st.to), col("gold", ZoneName(st.map) or "?"),
        col("white", fmt("%.1f, %.1f", st.x, st.y)), col("grey", "board at " .. st.from), planned = firstStop } })
    else
      n = n + 1
      stopKeys[n] = st.key
      local icon = st.items[1] and ItemIcon(st.items[1].i)
      add({ kind = "stop", si = n, skey = st.key, map = st.map, x = st.x, y = st.y, name = st.name, items = st.items, cells = { col(firstStop and "gold" or "white", n),
        col("white", st.name), col("gold", ZoneName(st.map) or "?"), col("white", fmt("%.1f, %.1f", st.x, st.y)),
        RouteItems(st.items, "green"), icon = icon, planned = firstStop } })
    end
    firstStop = false
  end
  for _, w in ipairs(R.unknown) do
    add({ kind = "writ", w = w, cells = { col("orange", "?"), col("orange", "customer not known yet"), "", "",
      col("white", ItemName(w.i) or w.i) .. col("grey", "  saved when you turn it in"), icon = ItemIcon(w.i) } })
  end
  for _, w in ipairs(R.needItem) do
    add({ kind = "writ", w = w, cells = { TEX_WAIT, col("grey", (Customer(w)) or "?"), col("grey", ZoneName(select(2, Customer(w))) or ""), "",
      col("red", ItemName(w.i) or w.i) .. col("grey", "  item not in your bags, not routed"), icon = ItemIcon(w.i), dim = true } })
  end
  for _, w in ipairs(R.skipped) do
    add({ kind = "writ", w = w, cells = { TEX_NO, col("grey", (Customer(w)) or "?"), col("grey", ZoneName(select(2, Customer(w))) or ""), "",
      col("orange", ItemName(w.i) or w.i) .. col("grey", "  skipped until the daily reset (Alt-click to bring back)"), icon = ItemIcon(w.i), dim = true } })
  end
  if #rows == 0 then
    add({ kind = "info", cells = { "", col("grey", "No Craftsman's Writs in your bags."), "", "", col("grey", "Buy writs at the AH, then press Route again.") } })
  end

  UI.list:SetColumns(ROUTE_COLS)
  UI.list.cellFn = function(r) return r.cells end
  UI.tooltipFn = function(row, r)
    RowTipOwner(row)
    if r.kind == "stop" then
      GameTooltip:AddLine(r.name, 1, 0.82, 0)
      for _, w in ipairs(r.items) do GameTooltip:AddLine((ItemName(w.i) or w.i) .. ((w.n or 1) > 1 and (" x" .. w.n) or ""), 1, 1, 1) end
      GameTooltip:AddLine(col("grey", "Click: waypoint  " .. SEP .. "  Drag: change the order  " .. SEP .. "  Alt-click: skip in route"), 1, 1, 1, true)
    elseif r.kind == "dock" then
      GameTooltip:AddLine(r.name, 1, 0.82, 0)
      GameTooltip:AddLine("The route continues by itself when you arrive.", 1, 1, 1, true)
      GameTooltip:AddLine(col("grey", "Click: waypoint"), 1, 1, 1)
    elseif r.kind == "writ" then
      GameTooltip:AddLine(ItemName(r.w.i) or r.w.i, 1, 0.82, 0)
      GameTooltip:AddLine(col("grey", "Alt-click: skip in route or bring back"), 1, 1, 1)
    elseif r.kind == "done" then
      GameTooltip:AddLine(r.name, 1, 0.82, 0); GameTooltip:AddLine("Delivered.", 1, 1, 1)
    else return end
    GameTooltip:Show()
  end
  -- drag a stop above or below another one; the order is kept until the daily reset
  UI.list.drag = {
    can = function(r) return r.kind == "stop" and n > 1 end,
    pos = function(r, upper)
      if r.kind == "stop" then
        if upper then return r.si, true end
        return r.si + 1, false
      elseif r.kind == "dock" then
        return r.si, false
      end
    end,
    drop = function(r, pos)
      local from = r.si
      if pos == from or pos == from + 1 then return end
      local keys = {}
      for i, k in ipairs(stopKeys) do keys[i] = k end
      local k = table.remove(keys, from)
      if pos > from then pos = pos - 1 end
      table.insert(keys, pos, k)
      local oldFirst = R.ordered[1]
      if not manual then Print("Route order changed. It is kept until the daily reset; press " .. col("gold", "Auto order") .. " to go back.") end
      WM.SetRouteOrder(keys)
      UI.list.selected = nil
      ShowRoute()
      local t = UI.wayTarget
      local first = WM.lastRoute and WM.lastRoute.ordered[1]
      if t and first ~= oldFirst then WM:Waypoint(t[1], t[2], t[3], t[4], true) end
    end,
  }
  UI.clickFn = function(r, btn)
    if IsAltKeyDown and IsAltKeyDown() then
      local list = r.items or (r.w and { r.w })
      if list then
        for _, w in ipairs(list) do
          local on = WM.ToggleRouteSkip(w.q)
          Print(fmt("%s %s", col("white", ItemName(w.i) or w.i), on and "is left out of the route until the daily reset." or "is back in the route."))
        end
        ShowRoute()
      end
      return
    end
    UI.list.selected = r.key
    if r.map and r.x then
      UI.wayTarget = { r.map, r.x, r.y, r.name }
      WM:Waypoint(r.map, r.x, r.y, r.name)
    end
    UI.list:Render()
  end
  UI.list:SetData(rows)
  local first = R.ordered[1]
  if first then
    UI.detail1:SetText(fmt("%s %d stops. Next: %s, %s", col("gold", "Route:"), R.deliveries, col("white", first.name), col("gold", ZoneName(first.map) or "?")))
    UI.wayTarget = { first.map, first.x, first.y, first.name }
    WM.routeCrossing = first.dock and first.toCont or nil
  else
    UI.detail1:SetText(col("gold", "Route: ") .. col("grey", "nothing ready to deliver."))
    UI.wayTarget = nil
  end
  UI.detail2:SetText(manual and "Your own order (until the daily reset). Drag stops to change it, Auto order to undo."
    or "Click a stop for a waypoint. Drag stops to change the order. Alt-click to skip a writ.")
  UI.btnWay:SetEnabled(UI.wayTarget ~= nil); UI.btnWay:Show(); UI.btnRoute:Show()
  UI.btnShop:Hide(); UI.btnList:Hide(); UI.btnPlan:Hide(); UI.btnDropAll:Hide()
  UI.btnAuto:SetShown(manual)
  if WM.LayoutFooter then WM.LayoutFooter() end
end

-- Buy next button and its line: only while the Auction House is open.
function WM.UpdateBuyUI()
  if not UI.btnBuy then return end
  local open = WM.BuyText and (WM.Buy.ahOpen or (AuctionHouseFrame and AuctionHouseFrame:IsShown())) and true
  UI.btnBuy:SetShown(open and true or false); UI.buyText:SetShown(open and true or false)
  if not open then return end
  local label, line, hot, none = WM.BuyText()
  UI.btnBuy.text:SetText(label)
  UI.btnBuy:SetActive(hot == true or (label == "Buy next" and not none))
  UI.btnBuy:SetEnabled(not none)
  UI.buyText:SetText(line or "")
end

-- Footer buttons that are shown on this tab sit side by side from the right edge, without gaps.
-- (On the Crates tab the first slot holds the Fill crate button.)
function WM.LayoutFooter()
  if not (UI.btnRoute and WM.FooterSlot) then return end
  local k = UI.tab == 2 and 1 or 0
  for _, b in ipairs({ UI.btnRoute, UI.btnShop, UI.btnWay, UI.btnAuto, UI.btnList, UI.btnPlan, UI.btnDropAll }) do
    if b:IsShown() then
      b:ClearAllPoints(); b:SetPoint("BOTTOMRIGHT", WM.FooterSlot(k), 12)
      k = k + 1
    end
  end
end

-- Back to the automatic (shortest) route order.
function WM:AutoRouteOrder()
  WM.SetRouteOrder(nil)
  Print("Route back to the automatic order.")
  if UI.frame and UI.frame:IsShown() and UI.tab == 5 then
    ShowRoute()
    local t = UI.wayTarget
    if t then WM:Waypoint(t[1], t[2], t[3], t[4], true) end
  end
end

-- Route button in the window: show the route (and point at the first stop), or go back to the writs.
function WM:RouteButton()
  if UI.tab == 5 then WM:ShowTab(1) return end
  WM:ShowTab(5)
  local t = UI.wayTarget
  if t then WM:Waypoint(t[1], t[2], t[3], t[4]) end
end

---------------------------------------------------------------------------
-- Tab switching / refresh
---------------------------------------------------------------------------
local TAB_FN = { ShowWrits, ShowCrates, ShowVendors, ShowInfo, ShowRoute }
for i, f in ipairs(TAB_FN) do TAB_FN[i] = function()
  UpdatePriceStale()
  if UI.list then UI.list.drag = nil end
  if UI.btnAuto then UI.btnAuto:Hide() end
  f()
  if WM.UpdateFillButton then WM.UpdateFillButton(UI.tab == 2, UI.frame) end
  WM.LayoutFooter()
end end
function WM:ShowTab(i)
  if not UI.frame then return end
  UI.tab = i
  if WM.cdb and WM.cdb.view and i ~= 5 then WM.cdb.view.tab = i end
  UI.list.offset, UI.list.selected, UI.selected, UI.list.multi = 0, nil, nil, false
  for j, b in ipairs(UI.tabs) do b:SetActive(j == i or (i == 5 and j == 1)) end
  if UI.btnRoute then UI.btnRoute.text:SetText(i == 5 and "Writs" or "Route") end
  if UI.searchBox then
    WM.search = nil; UI.searchBox:SetText(""); UI.searchBox:ClearFocus()
    UI.searchBox:SetShown(i ~= 4 and i ~= 5)
    UI.searchBox.hint:SetText(({ "Search item, customer, zone", "Search crate or material", "Search item" })[i] or "Search")
  end
  TAB_FN[i]()
  UpdateHeader()
  if WM.UpdateBuyUI then WM.UpdateBuyUI() end
end

function WM:Refresh()
  if not (UI.frame and UI.frame:IsShown()) then return end
  local sel = UI.selected
  TAB_FN[UI.tab or 1]()
  if sel and sel.w and UI.tab == 1 then
    for _, e in ipairs(UI.list.data) do if e.key == sel.w.q then SelectWrit(e) break end end
  end
  if sel and sel.c and UI.tab == 2 and not (UI.list.multi and next(UI.list.multi)) then
    for _, e in ipairs(UI.list.data) do if e.key == sel.key then UI.selected = e; UI.list.selected = e.key
      UI.btnPlan.text:SetText(WM.CratePlan()[e.key] and "Drop" or "Do today"); UI.list:Render() break end end
  end
  if UI.tab == 1 or UI.tab == 2 then ShowMulti() end
  UpdateHeader()
  if WM.UpdateBuyUI then WM.UpdateBuyUI() end
end

local pending = false
function WM:QueueRefresh()
  if pending then return end
  pending = true
  C_Timer.After(0.4, function() pending = false; WM:Refresh() end)
end

function WM:Toggle()
  if not UI.frame then BuildFrame() end
  if UI.frame:IsShown() then UI.frame:Hide() else UI.frame:Show(); WM:ShowTab(UI.tab or (WM.cdb and WM.cdb.view.tab) or 1) end
end

function InriWritMaster_OnCompartmentClick() WM:Toggle() end

function WM:Open(tab)
  if not UI.frame then BuildFrame() end
  if not UI.frame:IsShown() then UI.frame:Show() end
  WM:ShowTab(tab or UI.tab or (WM.cdb and WM.cdb.view.tab) or 1)
end

-- shared helpers for Features.lua
WM.H = { EvalWrit = EvalWrit, Customer = Customer, ItemName = ItemName, ItemLink = ItemLink, Money = Money, Print = Print,
         col = col, ZoneName = ZoneName, CraftCost = CraftCost, ScanBags = ScanBags, IsCompleted = IsCompleted,
         PlayerFaction = PlayerFaction, ReagentPrice = ReagentPrice, UI = UI, EvalCrate = EvalCrate }

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local ev = CreateFrame("Frame")
ev:RegisterEvent("ADDON_LOADED")
ev:RegisterEvent("PLAYER_LOGIN")
ev:SetScript("OnEvent", function(_, event, arg1)
  if event == "ADDON_LOADED" and arg1 == ADDON then
    InriWritMasterDB = fill(InriWritMasterDB or {}, DEFAULTS)
    InriWritMasterCharDB = fill(InriWritMasterCharDB or {}, CHAR_DEFAULTS)
    WM.db, WM.cdb = InriWritMasterDB, InriWritMasterCharDB
    -- move the view settings into this character's saved data (first login copies the shared values),
    -- then route reads and writes of those keys there
    local st, view = WM.db.settings, WM.cdb.view
    setmetatable(st, nil)
    for _, k in ipairs(VIEW_KEYS) do
      if view[k] == nil then view[k] = rawget(st, k) end
      rawset(st, k, nil)
    end
    local isView = {}
    for _, k in ipairs(VIEW_KEYS) do isView[k] = true end
    setmetatable(st, {
      __index = function(_, k) if isView[k] then return view[k] end end,
      __newindex = function(t, k, v) if isView[k] then view[k] = v else rawset(t, k, v) end end,
    })
    -- settings from older versions that no longer exist
    for _, k in ipairs({ "ownedWritFree", "crateUseBags", "crateBags" }) do WM.db.settings[k] = nil end
    -- v1.0.13: quest-log scans used to read the continent maps too and saved continent coordinates
    -- over built-in customers; drop those so the built-in or turn-in locations are used again
    for q, l in pairs(WM.db.learned or {}) do
      if type(l) == "table" and (l.marker == false or l[2] == 1414 or l[2] == 1415 or (l.marker and WM.byQuest[q] and WM.byQuest[q].c)) then
        WM.db.learned[q] = nil
      end
    end
  elseif event == "PLAYER_LOGIN" then
    -- bag contents can still be loading right after login: start tracking used crates a bit later
    C_Timer.After(5, function() ScanBags(); WM.bagsReady = true; ScanBags() end)
    -- say hello once, not on every login
    if not WM.db.welcomed then
      Print("loaded. Type " .. col("white", "/writ") .. " or click the minimap button to open.")
      WM.db.welcomed = true
    end
    ScanBags()
    for _, e in ipairs({ "BAG_UPDATE_DELAYED", "QUEST_COMPLETE", "QUEST_TURNED_IN", "TRADE_SKILL_SHOW", "TRADE_SKILL_LIST_UPDATE",
                         "MERCHANT_SHOW", "GET_ITEM_INFO_RECEIVED", "QUEST_ACCEPTED", "QUEST_LOG_UPDATE", "UPDATE_FACTION", "CURRENCY_DISPLAY_UPDATE",
                         "AUCTION_HOUSE_CLOSED", "ZONE_CHANGED_NEW_AREA" }) do
      pcall(ev.RegisterEvent, ev, e)
    end
    -- refresh as soon as Auctionator stores new prices (full scan or a search)
    if HasAuctionator() then
      local api = Auctionator.API.v1
      local reg = api.RegisterForDBUpdate or api.RegisterForDBUpdates
      if type(reg) == "function" then
        pcall(reg, CALLER, function() wipe(priceCache); priceCacheTime = 0; WM:QueueRefresh() end)
      end
    end
    -- warm item cache for names
    for _, w in ipairs(WM.WRITS) do ItemName(w.i) end
    for _, s in pairs(WM.SEALED) do ItemName(s) end
  elseif event == "BAG_UPDATE_DELAYED" then
    ScanBags(); WM:QueueRefresh()
  elseif event == "QUEST_COMPLETE" then
    Guard("Customer learning", LearnCustomer)
  elseif event == "QUEST_ACCEPTED" or event == "QUEST_LOG_UPDATE" then
    if not WM.qlPending then
      WM.qlPending = true
      C_Timer.After(1, function() WM.qlPending = false; if (Guard("Quest log scan", LearnFromQuestLog) or 0) > 0 then WM:QueueRefresh() end end)
    end
  elseif event == "ZONE_CHANGED_NEW_AREA" then
    -- crossed to the other continent on a boat or zeppelin: point at the first stop there
    if WM.routeActive and WM.routeCrossing and PlayerWorld() == WM.routeCrossing then
      WM.routeCrossing = nil
      C_Timer.After(1, function() WM:Route(true) end)
    end
  elseif event == "QUEST_TURNED_IN" then
    if WM.byQuest[arg1] then
      WM:QueueRefresh()
      -- keep an active route going: wait for the bag update, then point at the next stop
      local w = WM.byQuest[arg1]
      local cname, cmap, cx, cy = Customer(w)
      WM.delivered = WM.delivered or {}
      WM.delivered[arg1] = { name = cname or "?", map = cmap, x = cx, y = cy }
      WM.lastJustDone = arg1
      if WM.routeActive then local q = arg1; C_Timer.After(1, function() WM:Route(true, q) end) end
    end
  elseif event == "TRADE_SKILL_SHOW" or event == "TRADE_SKILL_LIST_UPDATE" then
    C_Timer.After(0.5, function()
      local before = 0
      for _ in pairs(WM.cdb.known) do before = before + 1 end
      local n = Guard("Recipe scan", ScanTradeSkill)
      local after = 0
      for _ in pairs(WM.cdb.known) do after = after + 1 end
      -- only mention it when something new was learned, not on every profession window open
      if n and n > 0 and after > before then Print(fmt("Priced %d writ recipes you know.", n)) end
      WM:QueueRefresh()
    end)
  elseif event == "MERCHANT_SHOW" then
    -- item data can arrive late on the first visit, so scan again a moment later
    local function scan() Guard("Vendor price scan", ScanMerchant) end
    C_Timer.After(0.3, scan); C_Timer.After(2, scan)
  elseif event == "AUCTION_HOUSE_CLOSED" then
    wipe(priceCache); WM:QueueRefresh()
  else
    WM:QueueRefresh()
  end
end)

---------------------------------------------------------------------------
-- Slash commands
---------------------------------------------------------------------------
SLASH_INRIWRITMASTER1 = "/writmaster"
SLASH_INRIWRITMASTER2 = "/writ"
SLASH_INRIWRITMASTER3 = "/iwm"
SlashCmdList.INRIWRITMASTER = function(msg)
  msg = strlower(strtrim(msg or ""))
  if msg == "route" then WM:Route()
  elseif msg == "route auto" or msg == "route reset" then WM:AutoRouteOrder()
  elseif msg == "profit" then
    local n, gold, list = WM.ProfitCount()
    if n == 0 then Print("No writ you have left makes a profit at current prices (writ + item cost more than the gold reward).")
    else
      Print(fmt("%d writs make a profit at current prices, %s in total (if you get the full gold reward):", n, Money(gold)))
      for i = 1, math.min(15, n) do
        local e = list[i]
        Print(fmt("  %s %s  %s", col("green", "+") .. Money(-e.net), col("white", ItemName(e.w.i) or e.w.i), col("grey", fmt("(%s, cost %s)", WM.TIER_NAME[e.w.t], Money(e.total)))))
      end
      if n > 15 then Print(fmt("  ...and %d more. Sort the Writs tab by Net cost to see them all.", n - 15)) end
    end
  elseif msg == "arrow" then
    local st = WM.db.settings
    st.arrow = not st.arrow; WM.UpdateArrow()
    Print(st.arrow and "Route arrow on (shows while a route is running)." or "Route arrow off.")
    if st.arrow and WM.arrowFrame == nil and not WM.routeActive then Print("Start a route with the Route button to see it.") end
  elseif msg == "scan" then ScanBags(); wipe(priceCache); Print("Bags rescanned."); WM:Refresh()
  elseif msg == "reset" then WM.db.pos = nil; if UI.frame then UI.frame:ClearAllPoints(); UI.frame:SetPoint("CENTER") end
    WM.db.arrowPos = nil; if WM.arrowFrame then WM.arrowFrame:ClearAllPoints(); WM.arrowFrame:SetPoint("TOP", UIParent, "TOP", 0, -140) end
  elseif msg == "forget" then wipe(WM.db.learned); Print("Learned customer locations cleared.")
  elseif msg == "list" then WM:ShoppingList()
  elseif msg == "vendor" then
    -- diagnostics: what the merchant API reports for the open vendor
    if not (MerchantFrame and MerchantFrame:IsShown()) then Print("Open a camp vendor first, then type /writ vendor.") return end
    local found = ScanMerchant() or 0
    Print(fmt("Vendor has %d items, %d priced in Merchant's Favor.", GetMerchantNumItems() or 0, found))
    for i = 1, min(3, GetMerchantNumItems() or 0) do
      local link = GetMerchantItemLink(i)
      local parts = {}
      for j = 1, (GetMerchantItemCostInfo(i) or 0) do
        local _, value, clink, cname = GetMerchantItemCostItem(i, j)
        parts[#parts + 1] = fmt("%s x%s (%s)", tostring(cname), tostring(value), clink and clink:match("(%a+:%d+)") or "no link")
      end
      Print(fmt("  %s: %s", link or ("item " .. i), #parts > 0 and table.concat(parts, ", ") or "gold only"))
    end
  elseif msg == "clear" then if WM.cdb then WM.cdb.plan = nil end; Print("Today's list cleared."); if UI.list then UI.list.multi = false end; WM:Refresh()
  elseif msg == "prices" then
    -- price source check: Auctionator vs TSM for the three sealed writs
    Print(fmt("Auctionator %s, TSM %s. Using %s first.", HasAuctionator() and col("green", "loaded") or col("red", "not loaded"),
      HasTSM() and col("green", "loaded") or col("red", "not loaded"), WM.db.settings.preferTSM and "TSM" or "Auctionator"))
    for _, t in ipairs({ "J", "E", "A" }) do
      local id = WM.SEALED[t]
      Print(fmt("  %s: Auctionator %s   TSM %s", ItemName(id) or id, Money(AuctionatorPrice(id)), Money(TSMPrice(id))))
    end
  elseif msg:match("^scale") then
    local n = tonumber(msg:match("(%d+)"))
    if not n then Print("Usage: /writ scale 80 to 150 (percent). Now " .. floor((WM.db.settings.scale or 1) * 100 + 0.5) .. "%.")
    else WM.SetScale(n / 100); Print(fmt("Window size %d%%.", floor(WM.db.settings.scale * 100 + 0.5))) end
  elseif msg == "mm" or msg == "minimap" then WM.db.settings.minimap = not WM.db.settings.minimap; if WM.UpdateMinimap then WM.UpdateMinimap() end
  elseif msg == "help" then
    Print("/writ, /writ route, /writ route auto, /writ profit, /writ arrow, /writ list, /writ clear, /writ mm, /writ scale, /writ prices, /writ scan, /writ vendor, /writ reset, /writ forget")
  else
    local ok, err = xpcall(function() WM:Toggle() end, function(e) return tostring(e) .. "\n" .. (debugstack and debugstack(2, 6, 0) or "") end)
    if not ok then Print(col("red", "error opening window:") .. " " .. tostring(err)) end
  end
end
