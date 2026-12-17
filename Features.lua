-- Inri's WritMaster: tooltips, shopping list, minimap button, auto-open, daily reset, buy-or-skip
local ADDON, WM = ...
local H = WM.H
local fmt, floor, huge, max = string.format, math.floor, math.huge, math.max
local SEP = WM.SEP or "-"
local GOLD = 10000
local col, Money, ItemName = H.col, H.Money, H.ItemName

---------------------------------------------------------------------------
-- Daily reset
---------------------------------------------------------------------------
local function SecondsToReset()
  if C_DateAndTime and C_DateAndTime.GetSecondsUntilDailyReset then
    local ok, s = pcall(C_DateAndTime.GetSecondsUntilDailyReset)
    if ok and s then return s end
  end
  if GetQuestResetTime then return GetQuestResetTime() end
end

function WM.ResetText()
  local s = SecondsToReset()
  if not s or s <= 0 then return "" end
  local h, m = floor(s / 3600), floor((s % 3600) / 60)
  return col("grey", "reset ") .. col("white", h > 0 and fmt("%dh %02dm", h, m) or fmt("%dm", m)) .. "   "
end

---------------------------------------------------------------------------
-- Benchmarks for buy-or-skip: rep/gold of every fully priced writ
---------------------------------------------------------------------------
local bench = { t = -1 }
local function Benchmarks()
  local now = GetTime()
  if now - bench.t < 20 then return bench end
  local faction = H.PlayerFaction()
  local effs, itemSum, itemN = {}, { J = 0, E = 0, A = 0 }, { J = 0, E = 0, A = 0 }
  for _, w in ipairs(WM.WRITS) do
    if not (w.ao and faction == "Horde") then
      local e = H.EvalWrit(w)
      if e.complete and e.eff and e.eff < huge and not e.done then effs[#effs + 1] = e.eff end
      if e.itemCost and not e.done then itemSum[w.t] = itemSum[w.t] + e.itemCost; itemN[w.t] = itemN[w.t] + 1 end
    end
  end
  table.sort(effs)
  bench.effs = effs
  bench.median = #effs > 0 and effs[floor((#effs + 1) / 2)] or nil
  bench.avgItem = {}
  for t in pairs(itemSum) do bench.avgItem[t] = itemN[t] > 0 and itemSum[t] / itemN[t] or nil end
  bench.t = now
  return bench
end

-- share of priced writs that this rep/gold beats (0..1)
local function Percentile(eff)
  local b = Benchmarks()
  if not b.effs or #b.effs == 0 then return nil end
  local n = 0
  for _, v in ipairs(b.effs) do if eff >= v then n = n + 1 end end
  return n / #b.effs
end

local function Verdict(eff)
  if not eff then return nil end
  if eff == huge then return col("green", "BUY") .. col("grey", " (profit: gold reward beats the cost)") end
  local p = Percentile(eff)
  if not p then return nil end
  local pct = floor(p * 100 + 0.5)
  if p >= 0.5 then
    return col("green", "BUY") .. col("grey", fmt(" — cheaper rep than %d%% of writs", pct))
  end
  return col("red", "SKIP") .. col("grey", fmt(" — only beats %d%% of writs", pct))
end
WM.Verdict = Verdict

---------------------------------------------------------------------------
-- Item tooltips
---------------------------------------------------------------------------
local SEALED_TIER = {}
for t, id in pairs(WM.SEALED) do SEALED_TIER[id] = t end

local function AddWritLines(tt, id)
  if not (WM.db and WM.db.settings.tooltips) then return end
  local w = WM.byWrit[id]
  local sealedTier = SEALED_TIER[id]
  local asItem = WM.byItem[id]
  if not (w or sealedTier or asItem) then return end
  tt:AddLine(" ")
  if w then
    local e = H.EvalWrit(w)
    tt:AddDoubleLine(col("gold", "WritMaster"), fmt("%s " .. SEP .. " %d rep", WM.TIER_NAME[w.t], w.r))
    tt:AddDoubleLine("Requested item", fmt("%s x%d", ItemName(w.i) or w.i, w.n or 1), 1, 1, 1, 1, 1, 1)
    if not e.done then WM.HaveLines(tt, w) end
    tt:AddDoubleLine("Total cost", Money(e.total) .. (e.complete and "" or col("grey", " (partial)")))
    if e.net and e.complete and not e.done then
      tt:AddDoubleLine(e.net <= 0 and "Profit (full reward)" or "Net cost (after reward)", WM.NetMoney(e.net))
    end
    if e.eff and not e.done and e.eff < huge then tt:AddDoubleLine("Rep per gold", col("white", fmt("%.1f", e.eff))) end
    local name, map, x, y = H.Customer(w)
    if map then tt:AddDoubleLine("Customer", fmt("%s, %s (%.1f, %.1f)", name, H.ZoneName(map), x, y), 1, 1, 1, 1, 1, 1)
    else tt:AddDoubleLine("Customer", col("orange", "unknown: start the quest to map it")) end
    if e.done then
      -- one-time quests: a completed writ is worth nothing to this character
      tt:AddLine(col("red", "Already completed, can't turn in again."))
      tt:AddDoubleLine("Buy this writ?", col("red", "SKIP") .. col("grey", " (already completed)"))
    else
      -- buying this writ off the AH: price it as named-writ cost + item cost, minus the gold reward
      local named = WM.AHPrice(w.w)
      if named and e.itemCost then
        local net = named + e.itemCost - (e.reward or 0)
        local eff = net > 0 and w.r / (net / GOLD) or huge
        tt:AddDoubleLine("Buy this writ?", Verdict(eff) or col("grey", "not enough price data"))
      end
    end
  elseif sealedTier then
    local b = Benchmarks()
    local sealed = WM.AHPrice(id)
    local avgItem = b.avgItem[sealedTier]
    local rep = WM.TIER_REP[sealedTier]
    tt:AddDoubleLine(col("gold", "WritMaster"), fmt("random %s order " .. SEP .. " %d rep", WM.TIER_NAME[sealedTier], rep))
    tt:AddDoubleLine("Avg item cost for this tier", Money(avgItem))
    local cdone, _, _, per = WM.CompletedCount()
    local pt = per[sealedTier]
    if pt then tt:AddDoubleLine(WM.TIER_NAME[sealedTier] .. " writs completed", fmt("%d / %d", pt.done, pt.total), 1, 1, 1, 1, 1, 1) end
    if sealed and avgItem then
      local net = sealed + avgItem - (WM.WRIT_GOLD[sealedTier] or 0)
      local eff = net > 0 and rep / (net / GOLD) or huge
      tt:AddDoubleLine("Expected rep per gold", col("white", fmt("%.1f", eff)))
      tt:AddDoubleLine("Buy this writ?", Verdict(eff) or col("grey", "not enough price data"))
    else
      tt:AddLine(col("grey", "Press Scan all at the AH (or use Auctionator or TSM) to get a buy-or-skip verdict."))
    end
  elseif asItem then
    tt:AddDoubleLine(col("gold", "WritMaster"), fmt("needed for a %s writ (%d rep)", WM.TIER_NAME[asItem.t], asItem.r))
    if (WM.owned[asItem.w] or 0) > 0 then tt:AddLine(col("green", "You have the matching writ in your bags.")) end
  end
  tt:Show()
end

-- do you have the requested item (bags, or bought and waiting in the mail)? and the writ itself?
function WM.HaveLines(tt, w)
  local need = w.n or 1
  local have = WM.owned[w.i] or 0
  local mail = WM.InMail and WM.InMail(w.i) or 0
  local name = ItemName(w.i) or ("item " .. w.i)
  if have >= need then
    tt:AddLine(col("green", fmt("You have: %s x%d", name, have)))
  elseif have + mail >= need then
    tt:AddLine(col("green", fmt("In the mail: %s x%d", name, mail)) .. (have > 0 and col("grey", fmt(" (+%d in bags)", have)) or ""))
  else
    local p = WM.AHPrice(w.i)
    tt:AddLine(col("red", fmt("Need: %s x%d", name, need - have - mail)) .. col("grey", p and (" (" .. H.Money(p * (need - have - mail)) .. " on the AH)") or " (no AH price yet)")
      .. (mail > 0 and col("grey", fmt(", %d in the mail", mail)) or ""))
  end
  if (WM.owned[w.w] or 0) == 0 and WM.InMail and WM.InMail(w.w) > 0 then
    tt:AddLine(col("green", "This writ is in your mailbox (bought on the AH)."))
  end
end

local hooked = false
local function HookTooltips()
  if hooked then return end
  hooked = true
  if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tt, data)
      if tt ~= GameTooltip and tt ~= ItemRefTooltip then return end
      local id = data and data.id
      if id ~= nil and WM.Secret and WM.Secret(id) then return end
      if not id and tt.GetItem then local _, link = tt:GetItem(); if link and WM.Secret and WM.Secret(link) then return end; id = link and tonumber(link:match("item:(%d+)")) end
      if id then pcall(AddWritLines, tt, id) end
    end)
  else
    for _, tt in ipairs({ GameTooltip, ItemRefTooltip }) do
      if tt and tt.HookScript then
        pcall(tt.HookScript, tt, "OnTooltipSetItem", function(self)
          local _, link = self:GetItem()
          if link and WM.Secret and WM.Secret(link) then return end
          local id = link and tonumber(link:match("item:(%d+)"))
          if id then pcall(AddWritLines, self, id) end
        end)
      end
    end
  end
end

---------------------------------------------------------------------------
-- Auctionator shopping list
---------------------------------------------------------------------------
-- Everything still to buy for today's planned writs and crates (or the writs in your bags when nothing
-- is planned), minus what is already in your bags or bought today and waiting in the mailbox.
-- Returns a list of { id, qty, name } sorted by name, plus the number of writs and crates covered.
function WM:ShopNeeds()
  H.ScanBags()
  local need = {}          -- itemID -> quantity
  local names = {}         -- itemID -> fallback search name
  local function want(id, q) need[id] = (need[id] or 0) + q end
  local plan, cplan = WM.Plan(), WM.CratePlan()
  local usePlan = next(plan) ~= nil or next(cplan) ~= nil
  local count = 0
  for _, w in ipairs(WM.WRITS) do
    local ownWrit = (WM.owned[w.w] or 0) > 0
    if not H.IsCompleted(w.q) and ((usePlan and plan[w.q]) or (not usePlan and ownWrit)) then
      count = count + 1
      if not ownWrit then
        want(w.w, 1)
        names[w.w] = "Craftsman's Writ: " .. (ItemName(w.i) or "")
      end
      local missing = (w.n or 1) - (WM.owned[w.i] or 0)
      if missing > 0 then
        local e = H.EvalWrit(w)
        local r = WM.db.recipes[w.i]
        if e.itemSrc == "craft" and r and r[2] then
          local crafts = math.ceil(missing / max(1, r[1] or 1))
          for _, rg in ipairs(r[2]) do
            if not WM.VENDOR_REAGENTS[rg[1]] then want(rg[1], rg[2] * crafts) end
          end
        else
          want(w.i, w.n or 1)   -- bag count is subtracted below
        end
      end
    end
  end
  -- planned crates (xN): the crates not yet in bags, plus N times their cheapest fill option
  local crates = 0
  for _, c in ipairs(WM.CRATES) do
    local n = WM.CrateCount(c.id)
    if n > 0 then
      crates = crates + n
      local e = H.EvalCrate(c)
      want(c.id, n)                  -- crates already in bags are subtracted below
      local o = e.opt or c.opts[1]
      if o then want(o[1], o[2] * n) end
    end
  end
  -- subtract what is in bags or already bought (in the mailbox)
  local list = {}
  for id, q in pairs(need) do
    local have = WM.HaveIncludingBought and WM.HaveIncludingBought(id) or (WM.owned[id] or 0)
    local left = q - have
    local name = ItemName(id) or names[id]
    if left > 0 and name and name ~= "Craftsman's Writ: " then list[#list + 1] = { id = id, qty = left, name = name } end
  end
  table.sort(list, function(a, b) return a.name < b.name end)
  return list, count, crates, usePlan
end

function WM:ShoppingList(auto)
  local api = Auctionator and Auctionator.API and Auctionator.API.v1
  if not (api and api.CreateShoppingList and api.ConvertToSearchString) then
    if not auto then H.Print("Auctionator is needed for shopping lists.") end
    return
  end
  local list, count, crates, usePlan = self:ShopNeeds()
  local terms = {}
  for _, e in ipairs(list) do
    local ok, str = pcall(api.ConvertToSearchString, "InriWritMaster", { searchString = e.name, isExact = true, quantity = e.qty })
    if ok and str then terms[#terms + 1] = str end
  end
  if #terms == 0 then
    if auto then return end
    H.Print(count == 0 and "Nothing to buy: no undelivered writs are missing items." or "Everything needed is already in your bags or bought.")
    return
  end
  local ok, err = pcall(api.CreateShoppingList, "InriWritMaster", "WritMaster", terms)
  if ok then
    local parts = {}
    if count > 0 then parts[#parts + 1] = fmt("%d %swrit%s", count, usePlan and "planned " or "", count == 1 and "" or "s") end
    if crates > 0 then parts[#parts + 1] = fmt("%d crate%s", crates, crates == 1 and "" or "s") end
    local what = table.concat(parts, " and ") .. (usePlan and "" or " in your bags")
    -- the automatic refresh at the Auction House stays quiet
    if not auto then
      H.Print(fmt("Shopping list %s created with %d items for %s. Open it in Auctionator's Shopping tab.", col("white", "'WritMaster'"), #terms, what))
    end
  else
    H.Print("Could not create the shopping list: " .. tostring(err))
  end
end

---------------------------------------------------------------------------
-- Minimap button
---------------------------------------------------------------------------
local mm
local function PlaceMinimap()
  if not mm then return end
  local a = math.rad(WM.db.settings.minimapAngle or 200)
  local r = (Minimap:GetWidth() / 2) + 6
  mm:ClearAllPoints()
  mm:SetPoint("CENTER", Minimap, "CENTER", math.cos(a) * r, math.sin(a) * r)
end

function WM.UpdateMinimap()
  if not Minimap then return end
  if not mm then
    mm = CreateFrame("Button", "InriWritMasterMinimapButton", Minimap)
    mm:SetSize(31, 31)
    mm:SetFrameStrata("MEDIUM")
    mm:SetFrameLevel(8)
    mm:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    mm:RegisterForDrag("LeftButton")
    mm:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
    local bg = mm:CreateTexture(nil, "BACKGROUND")
    bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background"); bg:SetSize(20, 20); bg:SetPoint("CENTER")
    local icon = mm:CreateTexture(nil, "ARTWORK")
    icon:SetTexture("Interface\\Icons\\INV_Scroll_08"); icon:SetSize(18, 18); icon:SetPoint("CENTER")
    icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    local border = mm:CreateTexture(nil, "OVERLAY")
    border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder"); border:SetSize(53, 53); border:SetPoint("TOPLEFT")
    mm:SetScript("OnClick", function(_, btn) if btn == "RightButton" then WM:Route() else WM:Toggle() end end)
    mm:SetScript("OnDragStart", function(self)
      self:SetScript("OnUpdate", function()
        local mx, my = Minimap:GetCenter()
        local cx, cy = GetCursorPosition()
        local s = Minimap:GetEffectiveScale()
        WM.db.settings.minimapAngle = math.deg(math.atan2(cy / s - my, cx / s - mx))
        PlaceMinimap()
      end)
    end)
    mm:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
    mm:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_LEFT")
      GameTooltip:SetText(col("gold", "Inri's") .. " WritMaster")
      GameTooltip:AddLine("Left-click: open / close", 1, 1, 1)
      GameTooltip:AddLine("Right-click: delivery route", 1, 1, 1)
      GameTooltip:AddLine("Drag: move", 0.6, 0.6, 0.6)
      local r = WM.ResetText()
      if r ~= "" then GameTooltip:AddLine(r) end
      GameTooltip:Show()
    end)
    mm:SetScript("OnLeave", function() GameTooltip:Hide() end)
  end
  PlaceMinimap()
  mm:SetShown(WM.db.settings.minimap)
end

---------------------------------------------------------------------------
-- Auto-open at the AH and at camp NPCs
---------------------------------------------------------------------------
local autoOpened = false
local function IsOpen() return H.UI.frame and H.UI.frame:IsShown() end

local function CampNPC(name)
  if not name or (WM.Secret and WM.Secret(name)) then return nil end
  for i, v in ipairs(WM.VENDORS) do
    if v.ally[1] == name or v.horde[1] == name then return "vendor", i end
  end
  for _, c in pairs(WM.CAMP) do if c.intake == name then return "intake" end end
  return nil
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:SetScript("OnEvent", function(_, event)
  local st = WM.db and WM.db.settings
  if not st then return end
  if event == "PLAYER_LOGIN" then
    HookTooltips()
    WM.UpdateMinimap()
    for _, e in ipairs({ "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "MERCHANT_SHOW", "MERCHANT_CLOSED",
                         "GOSSIP_SHOW", "GOSSIP_CLOSED", "QUEST_GREETING", "QUEST_FINISHED" }) do
      pcall(ev.RegisterEvent, ev, e)
    end
    -- login summary
    C_Timer.After(4, function()
      H.ScanBags()
      local ready, cd = 0, 0   -- cd = writs in bags you already completed (one-time quests)
      for _, w in ipairs(WM.WRITS) do
        if (WM.owned[w.w] or 0) > 0 then if H.IsCompleted(w.q) then cd = cd + 1 else ready = ready + 1 end end
      end
      if ready + cd > 0 and WM.db.settings.loginSummary ~= false then
        H.Print(fmt("%d writ(s) ready to deliver%s", ready, cd > 0 and fmt(", %d already completed (can't be turned in again)", cd) or ""))
      end
    end)
  elseif event == "AUCTION_HOUSE_SHOW" then
    if next(WM.Plan()) or next(WM.CratePlan()) then C_Timer.After(0.5, function() pcall(WM.ShoppingList, WM, true) end) end
    if st.autoAH and not IsOpen() then WM:Open(1); autoOpened = true end
  elseif event == "MERCHANT_SHOW" or event == "GOSSIP_SHOW" or event == "QUEST_GREETING" then
    if st.autoCamp and not IsOpen() then
      local kind, idx = CampNPC(WM.SafeUnitName and WM.SafeUnitName("npc") or nil)
      if kind == "vendor" then st.vendorProf = idx; WM:Open(3); autoOpened = true
      elseif kind == "intake" then WM:Open(2); autoOpened = true end
    end
  elseif event == "AUCTION_HOUSE_CLOSED" or event == "MERCHANT_CLOSED" or event == "GOSSIP_CLOSED" or event == "QUEST_FINISHED" then
    if autoOpened and IsOpen() then H.UI.frame:Hide() end
    autoOpened = false
  end
end)
