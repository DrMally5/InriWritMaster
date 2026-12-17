-- Inri's WritMaster: "Buy next" at the Auction House.
-- Works through today's shopping list one item at a time. Blizzard only lets addons buy on a real
-- click or key press, so every step is a press of the same button:
--   commodities (ore, leather, herbs...): press 1 asks the AH for the price of the whole amount,
--     press 2 confirms the purchase.
--   other items (writs, crates...): the item is searched right away, each press buys one copy.
-- Nothing is bought above the price WritMaster planned with (+25%, at least 1s more per item).
-- The pattern is the one AH Flips (InriAHData) and DE Flipper use in Forever.
local ADDON, WM = ...
local H = WM.H
local fmt, floor, max = string.format, math.floor, math.max
local col, Money = H.col, H.Money

local B = { state = "idle" }   -- idle | searching | quoting | confirm | buying
WM.Buy = B
local MARGIN, MIN_SLACK = 1.25, 100

---------------------------------------------------------------------------
-- In the mail: AH purchases go to the mailbox, so bag counts don't show them yet. Every AH purchase
-- is counted (Buy next, Auctionator or any other addon), per character.
-- [itemID] = { n = bought, base = bag count when the first one was bought, t = time }.
-- AH mail is kept for 30 days, so an entry is dropped after that.
---------------------------------------------------------------------------
local MAIL_DAYS = 30
local function Bought()
  local c = WM.cdb
  if not c then return {} end
  -- v3: no longer cleared at the daily reset (mail stays until you loot it)
  if type(c.bought) ~= "table" or c.bought.v ~= 3 then
    local old = type(c.bought) == "table" and c.bought.v == 2 and c.bought.key == (WM.PlanKey and WM.PlanKey()) and c.bought.q or nil
    c.bought = { q = {}, v = 3 }
    if old then for id, p in pairs(old) do if type(p) == "table" then p.t = time(); c.bought.q[id] = p end end end
  end
  local q, now = c.bought.q, time()
  for id, p in pairs(q) do
    if type(p) ~= "table" or (p.t or 0) < now - MAIL_DAYS * 86400 then q[id] = nil end
  end
  return q
end
-- Bags only show bought items once you take them out of the mailbox. Whenever the bag count of a
-- bought item goes up, that many have arrived; when it goes down, you used some (e.g. handed in a
-- crate), which says nothing about the mail. So: still in the mail = bought - arrived.
local function Reconcile(id, p)
  local owned = WM.owned[id] or 0
  if owned > p.base then p.n = p.n - (owned - p.base) end
  p.base = owned
  if p.n <= 0 then Bought()[id] = nil; return 0 end
  return p.n
end
-- Items you have for the shopping list: bags, plus what was bought today and is still in the mail.
function WM.HaveIncludingBought(id)
  local owned = WM.owned[id] or 0
  local p = Bought()[id]
  if not p then return owned end
  return owned + Reconcile(id, p)
end
function WM.ReconcileBought()
  for id, p in pairs(Bought()) do Reconcile(id, p) end
end
local function AddBought(id, n)
  local q = Bought()
  local p = q[id]
  if p then Reconcile(id, p); p = q[id] end
  if p then p.n = p.n + n; p.t = time() else q[id] = { n = n, base = WM.owned[id] or 0, t = time() } end
  if WM.QueueRefresh then WM:QueueRefresh() end
end
-- how many of an item were bought on the AH and are still waiting in the mailbox
function WM.InMail(id)
  local p = id and Bought()[id]
  if not p then return 0 end
  return Reconcile(id, p)
end

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------
local function AHOpen()
  return (AuctionHouseFrame and AuctionHouseFrame:IsShown()) or B.ahOpen == true
end

local function IsCommodity(id)
  if C_AuctionHouse.GetItemCommodityStatus and Enum and Enum.ItemCommodityStatus then
    local ok, st = pcall(C_AuctionHouse.GetItemCommodityStatus, id)
    if ok and st == Enum.ItemCommodityStatus.Commodity then return true end
    if ok and st == Enum.ItemCommodityStatus.Item then return false end
  end
  local stack = C_Item and C_Item.GetItemInfo and select(8, C_Item.GetItemInfo(id))
  return stack ~= nil and stack > 1
end

-- most we pay for one: the planned price + 25%, and at least 1s over it
local function Cap(id)
  local p = WM.AHPrice and WM.AHPrice(id)
  if not p then return nil end
  return max(floor(p * MARGIN), p + MIN_SLACK), p
end

local function NextItem()
  local list = WM:ShopNeeds()
  local left = 0
  local first
  for _, e in ipairs(list) do
    if not (B.skip and B.skip[e.id]) then
      left = left + 1
      first = first or e
    end
  end
  return first, left, #list
end

local function Update()
  if WM.UpdateBuyUI then WM.UpdateBuyUI() end
end

local function Done(msg)
  if msg then H.Print(msg) end
  B.state, B.item, B.auction, B.total, B.tok, B.force = "idle", nil, nil, nil, nil, nil
  Update()
end

local function Timeout(secs, msg)
  local tok = B.tok
  C_Timer.After(secs, function()
    if B.tok ~= tok or B.state == "idle" then return end
    if B.com and (B.state == "confirm" or B.state == "quoting") and C_AuctionHouse.CancelCommoditiesPurchase then
      pcall(C_AuctionHouse.CancelCommoditiesPurchase)
    end
    Done(msg)
  end)
end

-- unit: the price per item the AH asked (nil when skipped by hand)
local function Skip(e, why, unit)
  B.skip = B.skip or {}
  B.skip[e.id] = true
  B.lastSkip = { id = e.id, name = e.name, qty = B.qty or e.qty, unit = unit, cap = B.cap }
  if not why then Done(fmt("%s skipped until you reopen the AH.", col("white", e.name))) return end
  Done(fmt("%s %s %s", col("white", e.name), why, col("grey", "Skipped until you reopen the AH. Shift-click Buy next to buy it anyway.")))
end

---------------------------------------------------------------------------
-- Non-commodities: search the item (once the game knows the item key), pick the cheapest copy
---------------------------------------------------------------------------
local function Search()
  local e = B.item
  local key = C_AuctionHouse.MakeItemKey(e.id)
  B.state, B.tok = "searching", {}
  B.sentAt, B.refreshed = nil, false
  local tries, tok = 0, B.tok
  local function send()
    if B.tok ~= tok or B.state ~= "searching" then return end
    -- the AH ignores a search for an item key the client hasn't loaded yet
    local ok, info = pcall(C_AuctionHouse.GetItemKeyInfo, key)
    if (not ok or not info) and tries < 8 then
      tries = tries + 1
      C_Timer.After(0.25, send)
      return
    end
    B.sentAt = GetTime()
    local sorts = { { sortOrder = Enum and Enum.AuctionHouseSortOrder and Enum.AuctionHouseSortOrder.Buyout or 1, reverseSort = false } }
    local ok2, err = pcall(C_AuctionHouse.SendSearchQuery, key, sorts, true)
    if not ok2 then Done("Couldn't search the AH: " .. tostring(err)) end
  end
  send()
  Timeout(6, "The AH didn't answer. Press Buy next again.")
  Update()
end

---------------------------------------------------------------------------
-- Press: one step per click or key press
---------------------------------------------------------------------------
local function Confirm()
  local e = B.item
  if B.state ~= "confirm" or not e then return end
  if not AHOpen() then Done("The auction house closed.") return end
  local units = B.com and B.qty or 1
  local pay = B.com and B.total or (B.auction and B.auction.buyout)
  if not pay or pay > B.cap * units then
    if B.com then pcall(C_AuctionHouse.CancelCommoditiesPurchase) end
    Skip(e, fmt("would cost %s, more than %d x %s.", Money(pay or 0), units, Money(B.cap)))
    return
  end
  if GetMoney() < pay then
    if B.com then pcall(C_AuctionHouse.CancelCommoditiesPurchase) end
    Done("Not enough gold for " .. Money(pay) .. ".")
    return
  end
  B.state, B.tok = "buying", {}
  local ok, err
  if B.com then ok, err = pcall(C_AuctionHouse.ConfirmCommoditiesPurchase, e.id, B.qty)
  else ok, err = pcall(C_AuctionHouse.PlaceBid, B.auction.id, B.auction.buyout) end
  if not ok then Done("The buy didn't go through: " .. tostring(err)) return end
  Timeout(10, "No answer from the AH about the purchase. Check your mailbox before buying again.")
  Update()
end

function WM.BuyPress(mouse)
  if not AHOpen() then H.Print("Open the Auction House first.") return end
  if mouse == "RightButton" then
    -- skip the item that's up next (or being bought)
    local e = B.item or NextItem()
    if B.com and (B.state == "confirm" or B.state == "quoting") then pcall(C_AuctionHouse.CancelCommoditiesPurchase) end
    if e then Skip(e) end
    return
  end
  if B.state == "confirm" then Confirm() return end
  if B.state ~= "idle" then H.Print("One moment, still waiting for the AH.") return end
  -- Shift-click: buy the last skipped item anyway, at today's price (Confirm shows the total first)
  local last = B.lastSkip
  B.lastSkip = nil
  if IsShiftKeyDown and IsShiftKeyDown() and last then
    local f
    for _, x in ipairs(WM:ShopNeeds()) do if x.id == last.id then f = x end end
    if not f then H.Print(fmt("%s isn't needed any more.", col("white", last.name))) Update() return end
    if B.skip then B.skip[f.id] = nil end
    B.item, B.qty, B.cap, B.force = f, f.qty, math.huge, true
    B.com = IsCommodity(f.id)
    H.Print(fmt("Buying %s at today's price: check the total before you press Confirm.", col("white", f.name)))
    if B.com then
      B.state, B.tok = "quoting", {}
      local ok, err = pcall(C_AuctionHouse.StartCommoditiesPurchase, f.id, f.qty)
      if not ok then Done("Couldn't ask the AH for a price: " .. tostring(err)) return end
      Timeout(6, "The AH didn't give a price. Press Buy next again.")
      Update()
    else
      Search()
    end
    return
  end
  local e = NextItem()
  while e do
    local cap = Cap(e.id)
    if cap then break end
    B.skip = B.skip or {}
    B.skip[e.id] = true
    B.lastSkip = { id = e.id, name = e.name, qty = e.qty }
    H.Print(fmt("%s has no known AH price, so it isn't bought automatically. %s", col("white", e.name), col("grey", "Shift-click Buy next to buy it anyway.")))
    e = NextItem()
  end
  if not e then
    H.Print("Nothing left to buy on today's list.")
    Update()
    return
  end
  B.item, B.qty, B.cap, B.plan = e, e.qty, Cap(e.id)
  B.com = IsCommodity(e.id)
  if B.com then
    B.state, B.tok = "quoting", {}
    local ok, err = pcall(C_AuctionHouse.StartCommoditiesPurchase, e.id, e.qty)
    if not ok then Done("Couldn't ask the AH for a price: " .. tostring(err)) return end
    Timeout(6, "The AH didn't give a price. Press Buy next again.")
    Update()
  else
    Search()
  end
end

-- key binding (Key Bindings > AddOns > Inri's WritMaster)
local key = CreateFrame("Button", "InriWritMasterBuyButton", UIParent)
key:RegisterForClicks("LeftButtonUp", "RightButtonUp")
key:SetScript("OnClick", function(_, mouse) WM.BuyPress(mouse) end)
_G.BINDING_HEADER_INRIWRITMASTER = "Inri's WritMaster"
_G["BINDING_NAME_CLICK InriWritMasterBuyButton:LeftButton"] = "Buy next / confirm"

-- text for the window: button label and the line beside it
function WM.BuyText()
  local e = B.item
  local scanning = WM.NativeScanText and WM.NativeScanText()
  if scanning and B.state == "idle" then return "Buy next", col("gold", scanning) end
  if B.state == "confirm" and e then
    local n = B.com and B.qty or 1
    return "Confirm", fmt("Buy %s %s for %s %s?", col("white", n .. " x"), col("white", e.name), Money(B.total),
      col("grey", fmt("(%s each)", Money(floor(B.total / max(1, n)))))), true
  elseif B.state == "buying" and e then
    return "Buying...", "Buying " .. e.name .. "..."
  elseif (B.state == "searching" or B.state == "quoting") and e then
    return "Checking...", "Checking the price of " .. e.name .. "..."
  end
  local ls = B.lastSkip
  if ls and B.state == "idle" then
    local what = ls.unit and fmt("now %s each%s", Money(ls.unit), ls.cap and ls.cap < math.huge and (" (limit " .. Money(ls.cap) .. ")") or "")
      or (ls.cap and "skipped" or "no price known")
    return "Buy next", fmt("%s %s, %s. %s", col("orange", "Skipped:"), col("white", fmt("%d x %s", ls.qty or 1, ls.name)), what,
      col("gold", "Shift-click: buy anyway")), false, false
  end
  local nx, left = NextItem()
  if not nx then return "Buy next", col("grey", "Nothing left to buy on today's list."), false, true end
  local cap = Cap(nx.id)
  return "Buy next", fmt("%s %s%s  %s", col("gold", "Next:"), col("white", fmt("%d x %s", nx.qty, nx.name)),
    cap and col("grey", fmt(" (up to %s each)", Money(cap))) or col("orange", " (no price known)"),
    col("grey", fmt("%d item%s to buy", left, left == 1 and "" or "s")))
end

---------------------------------------------------------------------------
-- AH answers
---------------------------------------------------------------------------
local ev = CreateFrame("Frame")
for _, e in ipairs({ "COMMODITY_PRICE_UPDATED", "COMMODITY_PRICE_UNAVAILABLE", "COMMODITY_PURCHASE_SUCCEEDED",
  "COMMODITY_PURCHASE_FAILED", "ITEM_SEARCH_RESULTS_UPDATED", "AUCTION_HOUSE_PURCHASE_COMPLETED",
  "AUCTION_HOUSE_SHOW_ERROR", "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "BAG_UPDATE_DELAYED" }) do
  pcall(ev.RegisterEvent, ev, e)
end

local function Purchased(n)
  local e = B.item
  -- (the purchase itself is counted as "in the mail" by the AH hooks below)
  H.Print(fmt("Bought %d x %s for %s.", n, e.name, Money(B.total or 0)))
  -- Auctionator's WritMaster list is rewritten when you leave the AH: rewriting it now makes
  -- Auctionator search the whole list again
  B.listDirty = true
end

ev:SetScript("OnEvent", function(_, event, a1, a2)
  if event == "BAG_UPDATE_DELAYED" then
    -- track mail arriving in the bags (and items used up) as it happens
    if next(Bought()) then H.ScanBags(); WM.ReconcileBought() end
    return
  elseif event == "AUCTION_HOUSE_SHOW" then
    B.ahOpen, B.skip, B.lastSkip = true, {}, nil
    Update()
    return
  elseif event == "AUCTION_HOUSE_CLOSED" then
    B.ahOpen = false
    if B.listDirty and WM.ShoppingList then B.listDirty = false; pcall(WM.ShoppingList, WM, true) end
    if B.state ~= "idle" then Done() else Update() end
    return
  end
  local e = B.item
  if not e then return end
  if event == "COMMODITY_PRICE_UPDATED" and B.state == "quoting" then
    local total = a2
    if type(total) ~= "number" or (WM.Secret and WM.Secret(total)) then
      pcall(C_AuctionHouse.CancelCommoditiesPurchase); Done("The AH's price answer couldn't be read. Nothing bought.") return
    end
    if total > B.cap * B.qty then
      pcall(C_AuctionHouse.CancelCommoditiesPurchase)
      Skip(e, fmt("costs %s for %d now (%s each), more than your limit of %s each.", Money(total), B.qty,
        Money(floor(total / max(1, B.qty))), Money(B.cap)), floor(total / max(1, B.qty)))
      return
    end
    B.total, B.state, B.tok = total, "confirm", {}
    Timeout(10, "Purchase not confirmed within 10 s: cancelled. Press Buy next to start again.")
    Update()
  elseif event == "COMMODITY_PRICE_UNAVAILABLE" and B.state == "quoting" then
    Skip(e, "isn't for sale in that amount right now.")
  elseif event == "COMMODITY_PURCHASE_SUCCEEDED" and B.state == "buying" and B.com then
    Purchased(B.qty)
    Done()
  elseif event == "COMMODITY_PURCHASE_FAILED" and B.state == "buying" and B.com then
    Done("The AH refused the purchase (probably sold already). Nothing bought. Press Buy next to try again.")
  elseif event == "ITEM_SEARCH_RESULTS_UPDATED" and B.state == "searching" and type(a1) == "table" then
    local okId, match = pcall(function() return a1.itemID == e.id end)
    if not okId or not match then return end
    -- the client's cache answered instantly: ask the server for fresh results before buying from them
    if B.sentAt and GetTime() - B.sentAt < 0.08 and not B.refreshed and C_AuctionHouse.RefreshItemSearchResults then
      B.refreshed, B.sentAt = true, GetTime()
      if pcall(C_AuctionHouse.RefreshItemSearchResults, a1) then return end
    end
    local best, cheapest
    local n = C_AuctionHouse.GetNumItemSearchResults(a1) or 0
    for i = 1, n do
      local r = C_AuctionHouse.GetItemSearchResultInfo(a1, i)
      if r and r.auctionID and r.buyoutAmount and r.buyoutAmount > 0 and not r.containsOwnerItem and not r.containsAccountItem then
        -- buyoutAmount is the price of ONE item; PlaceBid buys one auction (one item)
        local unit = r.buyoutAmount
        if not cheapest or unit < cheapest then cheapest = unit end
        if unit <= B.cap and (not best or unit < best.buyout) then best = { id = r.auctionID, buyout = unit } end
      end
    end
    if not best then
      Skip(e, cheapest and fmt("is %s now, more than your limit of %s.", Money(cheapest), Money(B.cap)) or "isn't on the AH right now.", cheapest)
      return
    end
    B.auction, B.total, B.state, B.tok = best, best.buyout, "confirm", {}
    Timeout(15, "Purchase not confirmed within 15 s: cancelled. Press Buy next to start again.")
    Update()
  elseif event == "AUCTION_HOUSE_PURCHASE_COMPLETED" and B.state == "buying" and not B.com then
    Purchased(1)
    B.qty = B.qty - 1
    if B.qty > 0 then Search() else Done() end   -- next copy: press again to buy it
  elseif event == "AUCTION_HOUSE_SHOW_ERROR" and B.state == "buying" then
    Done("The AH refused the purchase (probably sold already). Nothing bought. Press Buy next to try again.")
  end
end)

---------------------------------------------------------------------------
-- Every AH purchase, whoever makes it (Buy next, Auctionator, another addon or the AH window):
-- count it as "in the mail", and warn before a commodity buy that is bigger than WritMaster needs.
---------------------------------------------------------------------------
local pendCom, pendBid, lastKey = nil, {}, nil
-- how many of an item WritMaster still needs (shopping list), or nil when it isn't one of ours
local function Needed(id)
  local ok, list = pcall(WM.ShopNeeds, WM)
  if ok and type(list) == "table" then
    for _, e in ipairs(list) do if e.id == id then return e.qty end end
  end
  if (WM.byItem and WM.byItem[id]) or (WM.byWrit and WM.byWrit[id]) then return 0 end
  for _, c in ipairs(WM.CRATES or {}) do
    if c.id == id then return 0 end
    for _, o in ipairs(c.opts) do if o[1] == id then return 0 end end
  end
  return nil
end
local function Warn(msg)
  H.Print(col("red", msg))
  if RaidNotice_AddMessage and RaidWarningFrame and ChatTypeInfo then
    pcall(RaidNotice_AddMessage, RaidWarningFrame, "WritMaster: " .. msg, ChatTypeInfo["RAID_WARNING"])
  end
  if PlaySound and SOUNDKIT and SOUNDKIT.RAID_WARNING then pcall(PlaySound, SOUNDKIT.RAID_WARNING) end
end
local function Safe(f) return function(...) pcall(f, ...) end end
if C_AuctionHouse and hooksecurefunc then
  if C_AuctionHouse.StartCommoditiesPurchase then
    hooksecurefunc(C_AuctionHouse, "StartCommoditiesPurchase", Safe(function(id, qty)
      if type(id) ~= "number" or type(qty) ~= "number" or qty <= 1 then return end
      local need = Needed(id)
      if need and qty > need then
        local name = H.ItemName(id) or ("item " .. id)
        Warn(need > 0 and fmt("You're about to buy %d x %s, but your list only needs %d. Check the amount before you confirm.", qty, name, need)
          or fmt("You're about to buy %d x %s, but your list doesn't need any. Check the amount before you confirm.", qty, name))
      end
    end))
  end
  if C_AuctionHouse.ConfirmCommoditiesPurchase then
    hooksecurefunc(C_AuctionHouse, "ConfirmCommoditiesPurchase", Safe(function(id, qty)
      if type(id) == "number" and type(qty) == "number" then pendCom = { id = id, qty = qty } end
    end))
  end
  if C_AuctionHouse.PlaceBid then
    hooksecurefunc(C_AuctionHouse, "PlaceBid", Safe(function(auctionID, bid)
      if type(auctionID) ~= "number" or not lastKey then return end
      local n = C_AuctionHouse.GetNumItemSearchResults(lastKey) or 0
      for i = 1, n do
        local r = C_AuctionHouse.GetItemSearchResultInfo(lastKey, i)
        if r and r.auctionID == auctionID then
          -- a bid below the buyout doesn't buy anything yet
          if not r.buyoutAmount or bid >= r.buyoutAmount then pendBid[auctionID] = lastKey.itemID end
          return
        end
      end
    end))
  end
end
local hk = CreateFrame("Frame")
for _, e in ipairs({ "ITEM_SEARCH_RESULTS_UPDATED", "COMMODITY_PURCHASE_SUCCEEDED", "COMMODITY_PURCHASE_FAILED", "AUCTION_HOUSE_PURCHASE_COMPLETED" }) do
  pcall(hk.RegisterEvent, hk, e)
end
hk:SetScript("OnEvent", function(_, event, a1)
  if event == "ITEM_SEARCH_RESULTS_UPDATED" then
    if type(a1) == "table" then pcall(function() if type(a1.itemID) == "number" then lastKey = a1 end end) end
  elseif event == "COMMODITY_PURCHASE_SUCCEEDED" then
    if pendCom then AddBought(pendCom.id, pendCom.qty) end
    pendCom = nil
  elseif event == "COMMODITY_PURCHASE_FAILED" then
    pendCom = nil
  elseif event == "AUCTION_HOUSE_PURCHASE_COMPLETED" then
    local id = type(a1) == "number" and pendBid[a1]
    if id then pendBid[a1] = nil; AddBought(id, 1) end
  end
end)

---------------------------------------------------------------------------
-- Built-in Scan all (when Auctionator isn't loaded): searches each item with the game's own AH
-- search, one at a time, and keeps the lowest buyout as WritMaster's own price (WM.SetOwnPrice).
-- Searches don't need a click, so it runs by itself; it pauses while Buy next is busy and stops
-- when the AH closes.
---------------------------------------------------------------------------
local S = { queue = nil }
local SPACING, WAIT = 0.35, 4
function WM.NativeScanRunning() return S.queue ~= nil end
local function ScanStatus()
  if WM.UpdateBuyUI then WM.UpdateBuyUI() end
  if WM.QueueRefresh then WM:QueueRefresh() end
end
function WM.StopNativeScan(byHand)
  if not S.queue then return end
  local done, n = S.done or 0, #S.queue
  S.queue, S.cur, S.tok = nil, nil, nil
  if WM.ClearPriceCache then WM.ClearPriceCache() end
  H.Print(fmt("Scan %s: %d of %d items priced.", byHand and "stopped" or "finished", S.found or 0, n))
  ScanStatus()
end
local ScanNext
local function Record(id, price)
  if price and price > 0 then WM.SetOwnPrice(id, price); S.found = (S.found or 0) + 1 end
end
local function Advance()
  S.cur, S.done = nil, (S.done or 0) + 1
  if S.queue and S.done >= #S.queue then WM.StopNativeScan() return end
  C_Timer.After(SPACING, ScanNext)
end
function ScanNext()
  if not S.queue then return end
  if not AHOpen() then WM.StopNativeScan(true) return end
  if B.state ~= "idle" then C_Timer.After(1, ScanNext) return end   -- Buy next first
  local id = S.queue[(S.done or 0) + 1]
  if not id then WM.StopNativeScan() return end
  local key = C_AuctionHouse.MakeItemKey(id)
  local ok, info = pcall(C_AuctionHouse.GetItemKeyInfo, key)
  S.tries = S.tries or 0
  if (not ok or not info) and S.tries < 6 then S.tries = S.tries + 1; C_Timer.After(0.25, ScanNext) return end
  S.tries = 0
  S.cur, S.com, S.tok = id, IsCommodity(id), {}
  local tok = S.tok
  local sorts = { { sortOrder = Enum and Enum.AuctionHouseSortOrder and Enum.AuctionHouseSortOrder.Buyout or 1, reverseSort = false } }
  if not pcall(C_AuctionHouse.SendSearchQuery, key, sorts, true) then Advance() return end
  -- no answer (nothing listed, or throttled): move on
  C_Timer.After(WAIT, function() if S.queue and S.tok == tok and S.cur == id then Advance() end end)
  if (S.done or 0) % 10 == 0 then ScanStatus() end
end
function WM.StartNativeScan(ids)
  if not AHOpen() then H.Print("Open the Auction House first.") return end
  S.queue, S.done, S.found, S.cur, S.tries = ids, 0, 0, nil, 0
  H.Print(fmt("Scanning %d items with the game's AH search (about %d min). Press Scan all again to stop.", #ids, math.ceil(#ids * 0.6 / 60)))
  ScanStatus()
  ScanNext()
end
function WM.NativeScanText()
  if not S.queue then return nil end
  return fmt("Scanning %d / %d (press Scan all to stop)", S.done or 0, #S.queue)
end
local sc = CreateFrame("Frame")
for _, e in ipairs({ "COMMODITY_SEARCH_RESULTS_UPDATED", "ITEM_SEARCH_RESULTS_UPDATED", "AUCTION_HOUSE_CLOSED" }) do pcall(sc.RegisterEvent, sc, e) end
sc:SetScript("OnEvent", function(_, event, a1)
  if not S.queue then return end
  if event == "AUCTION_HOUSE_CLOSED" then WM.StopNativeScan(true) return end
  local id = S.cur
  if not id then return end
  if event == "COMMODITY_SEARCH_RESULTS_UPDATED" and a1 == id then
    local r = C_AuctionHouse.GetNumCommoditySearchResults(id) > 0 and C_AuctionHouse.GetCommoditySearchResultInfo(id, 1)
    Record(id, r and r.unitPrice)
    Advance()
  elseif event == "ITEM_SEARCH_RESULTS_UPDATED" and type(a1) == "table" then
    local okId, match = pcall(function() return a1.itemID == id end)
    if not okId or not match then return end
    local best
    for i = 1, C_AuctionHouse.GetNumItemSearchResults(a1) or 0 do
      local r = C_AuctionHouse.GetItemSearchResultInfo(a1, i)
      if r and r.buyoutAmount and r.buyoutAmount > 0 and (not best or r.buyoutAmount < best) then best = r.buyoutAmount end
    end
    Record(id, best)
    Advance()
  end
end)

---------------------------------------------------------------------------
-- Fill crate: one press = use a Waylaid crate and click its fill stack, like doing it by hand.
-- A crate takes its fill from ONE stack, so split stacks (4 + 4 for an 8x fill) are merged first.
-- Filling must be a real click or key press, so this is a secure button: the macro is set up just
-- before the click (out of combat only).
---------------------------------------------------------------------------
local function Stacks(id)
  local out = {}
  local getSlots = C_Container and C_Container.GetContainerNumSlots
  local getInfo = C_Container and C_Container.GetContainerItemInfo
  if not (getSlots and getInfo) then return out end
  for bag = 0, (NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4) do
    for slot = 1, getSlots(bag) or 0 do
      local i = getInfo(bag, slot)
      if type(i) == "table" and i.itemID == id then
        out[#out + 1] = { bag = bag, slot = slot, n = i.stackCount or 1, locked = i.isLocked }
      end
    end
  end
  return out
end

local function MaxStack(id)
  local m = C_Item and C_Item.GetItemInfo and select(8, C_Item.GetItemInfo(id))
  return tonumber(m) or 1000
end

-- the next crate in your bags that you have the materials for, and the fill to use
-- (planned fill first, otherwise the option you have the most of)
local function NextFill()
  H.ScanBags()
  local best
  for _, c in ipairs(WM.CRATES) do
    if (WM.owned[c.id] or 0) > 0 then
      local planned = H.EvalCrate and H.EvalCrate(c).opt
      for _, o in ipairs(c.opts) do
        local have = WM.owned[o[1]] or 0
        if have >= o[2] and o[2] <= MaxStack(o[1]) then
          local score = (planned and planned[1] == o[1]) and 1e9 or have
          if not best or score > best.score then best = { c = c, o = o, score = score } end
        end
      end
    end
  end
  return best
end

-- smallest stack that holds the whole fill, or nil
local function FillStack(id, need)
  local pick
  for _, s in ipairs(Stacks(id)) do
    if s.n >= need and not s.locked and (not pick or s.n < pick.n) then pick = s end
  end
  return pick
end

-- merge small stacks of id until one holds need; one move at a time (the bags lock while moving)
local merging
local function Merge(id, need, name, tries)
  tries = tries or 0
  if FillStack(id, need) then merging = nil; H.Print(fmt("%s stacked. Press Fill crate again.", name)); return end
  if tries > 12 or InCombatLockdown() or (GetCursorInfo and GetCursorInfo()) then merging = nil; return end
  local st = Stacks(id)
  table.sort(st, function(a, b) return a.n > b.n end)
  local max = MaxStack(id)
  local dst
  for _, s in ipairs(st) do if s.n < max then dst = s; break end end
  local src = st[#st]
  if not dst or not src or src == dst then merging = nil; return end
  for _, s in ipairs(st) do if s.locked then C_Timer.After(0.3, function() Merge(id, need, name, tries + 1) end) return end end
  C_Container.PickupContainerItem(src.bag, src.slot)
  C_Container.PickupContainerItem(dst.bag, dst.slot)
  if GetCursorInfo and GetCursorInfo() then ClearCursor() end
  C_Timer.After(0.4, function() Merge(id, need, name, tries + 1) end)
end

local fill = CreateFrame("Button", "InriWritMasterFillButton", UIParent, "SecureActionButtonTemplate")
fill:RegisterForClicks("AnyUp", "AnyDown")
fill:SetAttribute("type", "macro")
fill:SetAttribute("macrotext", "")
local function FillPreClick(self, _, down)
  if InCombatLockdown() then H.Print("Can't fill crates in combat.") return end
  self:SetAttribute("macrotext", "")
  -- registered for both down and up (so key bindings work either way); act on one of them only
  local useDown = GetCVarBool and GetCVarBool("ActionButtonUseKeyDown")
  if (down and true or false) ~= (useDown and true or false) then return end
  if merging then H.Print("Still stacking, one moment.") return end
  local f = NextFill()
  if not f then H.Print("No crate in your bags that you have the materials for.") return end
  local id, need = f.o[1], f.o[2]
  local name = (H.ItemName(id) or ("item " .. id))
  local s = FillStack(id, need)
  if not s then
    merging = true
    H.Print(fmt("Stacking %s into one stack of %d for %s...", name, need, f.c.name))
    Merge(id, need, name)
    return
  end
  self:SetAttribute("macrotext", fmt("/use item:%d\n/use %d %d", f.c.id, s.bag, s.slot))
  H.Print(fmt("Filling %s with %d x %s.", f.c.name, need, name))
end
fill:SetScript("PreClick", FillPreClick)
_G["BINDING_NAME_CLICK InriWritMasterFillButton:LeftButton"] = "Fill crate"

-- a visible Fill crate button over the Crates tab footer; secure frames can only move out of combat
function WM.UpdateFillButton(show, anchor)
  if InCombatLockdown() then WM.fillPending = { show, anchor } return end
  local b = WM.fillButton
  if show and not b then
    b = CreateFrame("Button", "InriWritMasterFillCrateButton", UIParent, "SecureActionButtonTemplate, BackdropTemplate")
    b:SetSize(WM.FooterButtonWidth or 72, 20)
    b:SetFrameStrata("HIGH"); b:SetFrameLevel(50)
    b:RegisterForClicks("AnyUp", "AnyDown")
    b:SetAttribute("type", "macro")
    b:SetAttribute("macrotext", "")
    b:SetScript("PreClick", FillPreClick)
    if b.SetBackdrop then
      b:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
      -- same look as the window's other buttons
      b:SetBackdropColor(0.10, 0.09, 0.08, 1); b:SetBackdropBorderColor(0.40, 0.33, 0.18, 1)
    end
    b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    b.text:SetPoint("CENTER"); b.text:SetText("Fill crate"); b.text:SetTextColor(0.9, 0.9, 0.9)
    b:SetScript("OnEnter", function(s) if s.SetBackdropBorderColor then s:SetBackdropBorderColor(0.83, 0.69, 0.22, 1) end
      GameTooltip:SetOwner(s, "ANCHOR_TOP"); GameTooltip:SetText("Fill crate", 1, 0.82, 0)
      GameTooltip:AddLine("Fills the next crate in your bags that you have the materials for: one crate per press. Split stacks are merged first (press again after). Not in combat. Bind a key in Key Bindings > AddOns.", 1, 1, 1, true); GameTooltip:Show() end)
    b:SetScript("OnLeave", function(s) if s.SetBackdropBorderColor then s:SetBackdropBorderColor(0.40, 0.33, 0.18, 1) end GameTooltip:Hide() end)
    WM.fillButton = b
  end
  if not b then return end
  if show and anchor then
    b:ClearAllPoints(); b:SetPoint("BOTTOMRIGHT", anchor, "BOTTOMRIGHT", WM.FooterSlot and WM.FooterSlot(0) or -12, 12)
    local s1, s2 = anchor:GetEffectiveScale(), UIParent:GetEffectiveScale()
    if s1 and s2 and s2 > 0 then b:SetScale(s1 / s2) end
    b:Show()
  else
    b:Hide()
  end
end
local fev = CreateFrame("Frame")
fev:RegisterEvent("PLAYER_REGEN_ENABLED")
fev:SetScript("OnEvent", function()
  local p = WM.fillPending
  if p then WM.fillPending = nil; WM.UpdateFillButton(p[1], p[2]) end
end)
