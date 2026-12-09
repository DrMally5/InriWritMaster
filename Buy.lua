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
-- Bought today: AH purchases go to the mailbox, so bag counts don't show them yet.
-- [itemID] = { n = bought, base = bag count when the first one was bought }; cleared at daily reset.
---------------------------------------------------------------------------
local function Bought()
  local c = WM.cdb
  if not c then return {} end
  local k = WM.PlanKey and WM.PlanKey() or 0
  -- v2: the first version counted crates you had already handed in as still in the mail
  if type(c.bought) ~= "table" or c.bought.key ~= k or c.bought.v ~= 2 then c.bought = { key = k, q = {}, v = 2 } end
  return c.bought.q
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
  if p then p.n = p.n + n else q[id] = { n = n, base = WM.owned[id] or 0 } end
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
  B.state, B.item, B.auction, B.total, B.tok = "idle", nil, nil, nil, nil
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

local function Skip(e, why)
  B.skip = B.skip or {}
  B.skip[e.id] = true
  if not why then Done(fmt("%s skipped until you reopen the AH.", col("white", e.name))) return end
  Done(fmt("%s %s %s", col("white", e.name), why, col("grey", "Skipped until you reopen the AH; buy it by hand if you still want it.")))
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
  local e = NextItem()
  while e do
    local cap = Cap(e.id)
    if cap then break end
    B.skip = B.skip or {}
    B.skip[e.id] = true
    H.Print(fmt("%s has no known AH price, so it isn't bought automatically. %s", col("white", e.name), col("grey", "Search it in Auctionator.")))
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
  if B.state == "confirm" and e then
    local n = B.com and B.qty or 1
    return "Confirm", fmt("Buy %s %s for %s %s?", col("white", n .. " x"), col("white", e.name), Money(B.total),
      col("grey", fmt("(%s each)", Money(floor(B.total / max(1, n)))))), true
  elseif B.state == "buying" and e then
    return "Buying...", "Buying " .. e.name .. "..."
  elseif (B.state == "searching" or B.state == "quoting") and e then
    return "Checking...", "Checking the price of " .. e.name .. "..."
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
  AddBought(e.id, n)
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
    B.ahOpen, B.skip = true, {}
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
        Money(floor(total / max(1, B.qty))), Money(B.cap)))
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
      Skip(e, cheapest and fmt("is %s now, more than your limit of %s.", Money(cheapest), Money(B.cap)) or "isn't on the AH right now.")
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
