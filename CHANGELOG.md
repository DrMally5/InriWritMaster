# Inri's WritMaster

## v1.0.25 (2026-12-17)

- **Price age fixed.** "Prices 2d old" could show right after a scan, because the age only looked at the three sealed writs, which are rarely listed. It now uses the typical age of all the writ and item prices in use, so a fresh scan reads as fresh and the price columns stop fading.
- **Prefer TSM works the way it says.** With it on, TSM prices are used first and are no longer judged by Auctionator's scan age. Writ tooltips now say where each price came from (Auctionator, TSM or WritMaster's own scan) and how old it is.
- **Scan all without Auctionator.** If Auctionator isn't loaded, Scan all now searches the Auction House itself, one item at a time (press it again to stop), and keeps the lowest prices for your realm and faction. With Auctionator installed, Scan all works as before.
- **Why two characters show different prices:** the Info tab now says which price sources you're using and which auction house: Alliance and Horde have separate auction houses in Forever, and crafting costs use the recipes each character knows.
- **"You have" in writ tooltips.** Hovering a writ now says whether you have its item: a green "You have: Item xN", a green "In the mail" when you bought it and haven't picked it up yet, or a red "Need: Item xN" with what it costs on the AH.
- **Tracks what's in your mailbox.** Everything you buy on the AH is remembered as "in the mail" until you take it out of the mailbox, whether you bought it with Buy next, Auctionator, another addon or the AH window itself. Those items count as yours: Buy next and the shopping list don't buy them again, and the Writs tab shows a mailbox icon on writs whose writ or item is waiting in the mail. This now also survives the daily reset (AH mail is kept for 30 days).
- **No more buying the whole stack by accident.** Scan all now searches Auctionator with the amount of each item you still need, instead of no amount. And if any addon starts a purchase of more of a writ item, crate or crate material than your list needs, WritMaster warns you on screen before you confirm.
- Goal planner: when the best-value writs pay more gold than they cost, it now says "which pay you about +Xg" instead of "for about 0c".

## v1.0.23 (2026-12-09)

- Fixed: after you filled or handed in planned crates, Buy next and the shopping list wanted to buy those crates and their fill again. A planned crate that leaves your bags now comes off today's list (20x Expert Parts becomes 19x after you fill one).
- The goal planner shows a green + amount when the writs it picks pay more gold than they cost, instead of 0c.
- "Profitable now" and `/writ profit` only count writs you can really get at that price: the named writ on the AH, or one in your bags. Writs priced from a sealed writ (a random order) are left out, and their tooltip says the profit is only an estimate.
- A writ with a missing price (writ or item) no longer shows as "profit": it shows its partial cost with a * as before.

## v1.0.22 (2026-12-09)

- Completed writs no longer show a cost or "profit" on the Writs tab: their Net cost shows a dash and Rep/gold says "done", since you can't turn them in again.

## v1.0.21 (2026-12-09)

Updated for the 2026-12-08 hotfix that made Craftsman's Writs one-time quests.

- **New rep values:** Journeyman 175, Expert 225, Artisan 300 (were 75 / 125 / 200).
- **Gold reward counted in.** Each writ pays up to 1g / 2g 50s / 6g. The Writs tab's cost column is now **Net cost** (writ + item minus that gold), and rep per gold uses it. When the gold back is more than the writ and item cost, the writ shows as a green **+profit** instead. Blizzard says "up to", so this is the best case.
- **Which writs make money?** The Writs tab footer shows how many writs you have left are profitable at current prices and how much they make together, and `/writ profit` lists them in chat, most profitable first.
- **Completed writs are done for good.** They can't be turned in again, so they're left out of the shopping list, Buy next, the route and the goal planner, can't be added to today's list, and their tooltips say "Already completed, can't turn in again" in red, including the Buy this writ? verdict at the AH.
- **Progress:** the Writs tab footer shows "Completed: X / 150 writs" and how much rep is still left to earn; the Info tab splits it per tier.
- **Goal planner** now works from the writs you still have left: how many of the best-value ones you need for your next standing and Exalted, and what they cost, or how far short all the remaining writs leave you.
- The Info tab lists the new one-time quests: You're Hired! (3 crates: 3,000 rep, 25 Favor, a Sealed Journeyman's Writ) and Special Deliveries (3 writs: 4,000 rep, 30 Favor, a sealed writ of your choice).
- Writ tooltips warn when your character is below the new level requirement (Expert 20, Artisan 35).
- Wording no longer talks about writs resetting daily. The Writs/day setting is gone.

## v1.0.20 (2026-12-09)

- **Buy next shows what it skipped.** When an item costs more than your limit (planned price +25%), or has no known price, the line beside Buy next now says so, for example "Skipped: 5 x Earthly Expert Herbs, now 9s each (limit 7s 36c)", instead of only a chat message.
- **Buy anyway:** Shift-click Buy next to buy the skipped item at today's price. As always, Confirm shows the total before anything is bought.
- The footer at the bottom of the window is taller, so its two text lines have room for two lines each and no longer overlap, whatever the text length.

## v1.0.19 (2026-12-09)

- Fixed overlapping text at the bottom of the window (for example the Crates tab's "Today" line running into the hint below it). The two footer lines now stack top to bottom and each wraps to at most two lines, and the footer buttons are a little narrower to give the text more room.

## v1.0.18 (2026-12-09)

- **Buy next at the Auction House.** A new button in the WritMaster window (shown while the AH is open) buys today's shopping list one item at a time. Press it to find the next item, then press Confirm. Ore, leather and other stackables are bought in one go; writs and crates one copy per Confirm. It never pays more than the price WritMaster planned with +25% and skips the item if the price went up, skips items with no known price, and right-click skips an item. Bought items come off the list straight away, even while they're still in your mailbox; Auctionator's WritMaster list is updated when you leave the AH. Bind a key in Key Bindings > AddOns.
- **Plan several of the same crate.** Shift-click a crate again to plan more of it (shown as 20x Expert Parts), Shift-right-click to take one off. The Today line, Shop list and Buy next count every crate and its fill, minus crates and materials you already have.
- **Fill crate.** A new button on the Crates tab: each press fills the next crate in your bags that you have the materials for, so you can keep pressing until they're all done. A crate takes its fill from one stack, so split stacks (4 + 4 for an 8x fill) are merged first and the next press fills. Not in combat. Bind a key in Key Bindings > AddOns.
- **Route arrow.** While a delivery route is running, a small arrow points at the next stop and shows the distance. It follows the route and hides when you're done. Drag it to move it; right-click it, `/writ arrow` or the Info tab turns it off. TomTom users get TomTom's arrow instead.
- Cleaner footer: the buttons are all the same size and evenly spaced, without gaps where a button is hidden. The Shop list button counts planned rows, so a big crate plan no longer spills out of it.

## v1.0.17 (2026-12-09)

- Drag stops in the route to do them in your own order, for example two Swamp of Sorrows customers before Blasted Lands. Your order is kept until the daily reset, the next-stop waypoint and the automatic next stop after each turn-in follow it, and the boat or zeppelin rows move with it. New stops are added after yours. Press **Auto order** (or type `/writ route auto`) to go back to the shortest route.
- The footer's "Today" line now counts only the writs still left. When everything on today's list is turned in, it says so with the rep you earned, instead of "0 rep for about 0c".

## v1.0.16 (2026-12-06)

- 6 more Artisan writ customers built in, from Questie's latest Forever database (12.18.0): Flask of Chromatic Resistance, Radiant Circlet, Imperial Plate Chest, Huge Thorium Battleaxe, Goblin Jumper Cables XL and Gordok Ogre Suit. 38 of 45 Artisan customers are now known; the other 7 are still learned when you turn them in.
- Today at a glance: with writs on today's list, the header shows how many are left, their rep, what they still cost, and how many are ready to deliver, need their item or are still to buy.
- Old prices are easy to spot: when prices are a day or more old, the price columns on the Writs and Crates tabs fade out until you scan again.
- Each character remembers its own tab, filters and sort order, so an alt with other professions no longer changes your main's view. Your current settings are copied to each character the first time it logs in.

## v1.0.15 (2026-12-03)

- Item tooltips from older tooltip hooks also skip values the game hides from addons (same fix as v1.0.14, for the one path it missed).
- Safer game-data scans: if reading the quest log, a recipe list, a vendor's prices or a quest customer ever fails, WritMaster prints one short note and carries on instead of showing a Lua error.

## v1.0.14 (2026-12-03)

- Fixed a Lua error when talking to an NPC where the game hides the NPC's name from addons ("attempt to compare local 'name' (a secret string value...)"). WritMaster now treats a hidden name as unknown, so auto-open at camp vendors, customer learning and item tooltips simply skip it. Thanks to Refaim for the report.
- Info tab: explains the Route button, automatic next stops and Alt-click skipping.

## v1.0.13 (2026-12-01)

- The **Route** button now shows the route inside the window: stops in order with the next one highlighted, boat and zeppelin legs as their own rows, stops you've delivered ticked off at the top, and writs that are skipped or missing their item at the bottom. Click a stop for a waypoint; press Writs to go back. `/writ route` still prints it in chat.
- Status icons on the Writs tab: a green tick when the writ and its item are in your bags, a yellow question mark when the item is still missing, a red cross when the writ is skipped in the route, and a coin for writs on today's list you still need to buy. The legend is in the footer.
- Fixed customer locations that could switch to "Eastern Kingdoms" or a neighbouring zone with the wrong coordinates after you picked up a writ. The quest-log scan read the continent maps too; it now only reads zone maps, never overrides a built-in customer, and keeps the zone the quest marker is really in. Wrong locations saved by earlier versions are removed automatically.
- The footer legend fits on one line again.
- The delivery route now keeps going on its own: after you turn in a writ, it sets a waypoint to the next stop and prints one line with how many stops are left.
- Writs whose requested item isn't in your bags are left out of the route and listed at the bottom, so a writ you couldn't buy for no longer blocks it.
- Alt-click a writ in the list to skip it in the route until the daily reset. Skipped writs get a red cross in the list; Alt-click again to bring one back.
- Smarter route order: after picking the nearest stop each time, it untangles the route by reversing any stretch that makes the whole trip shorter, so you no longer fly back for one stranded stop.
- The route knows the boat and zeppelin between continents: it finishes the continent you're on, sends you to the dock that makes the whole trip shortest, then starts on the other side with the nearest stop. When you arrive, the next stop is set automatically. It knows every Forever route between the continents: the Ratchet and Booty Bay boat and the new Steamwheedle Port to Powderfuse Port ferry for everyone; for the Alliance, the new Stormwind Harbor to Auberdine ship, Menethil to Theramore, and the one-way Menethil, Southshore, Auberdine loop; for the Horde, the Orgrimmar zeppelins to Undercity and Grom'gol.

## v1.0.12 (2026-11-28)

- Russian clients: the dot separator in tooltips and labels no longer shows as a square. The default Cyrillic font doesn't have it, so ruRU now uses a dot the font supports. Thanks to refaim for the report.

## v1.0.11 (2026-11-25)

- 47 more writ customers built in, from Questie's latest database: every Expert writ now has its customer, and 32 of 45 Artisan writs do (up from none). New zones include Azshara, Blasted Lands, Burning Steppes, Deadwind Pass, the Plaguelands, Winterspring and Mount Hyjal.
- Fixed the location of the Free Action Potion customer (Webbed Mudsnout Gnoll, Hillsbrad Foothills).
- The search-everything button is now called **Scan all**.

## v1.0.10 (2026-11-21)

- New **Search all** button: with nothing selected, it searches the Auction House (through Auctionator) for every writ in the list, covering the named writ, the requested item and the sealed writ. It follows your filters, so "Mine" or one profession keeps it short. Select one or Ctrl-select several rows to search just those.
- The search button now also appears on the Crates tab, where it searches the crates and their fill materials.
- When prices are a day or more old, the Writs tab tells you how to refresh them: press Search all, or use Auctionator's Full Scan.

## v1.0.9 (2026-11-18)

- Now also available on Wago Addons. No gameplay changes.

## v1.0.8 (2026-11-18)

- Goal planner on the Info tab: how many days and how much gold to your next standing and to Exalted, if you do the 5, 10 or 20 best-value writs each day at current prices.
- TradeSkillMaster support: TSM prices fill in wherever Auctionator has none, or turn on "Prefer TSM" on the Info tab to use TSM first. Shopping lists still use Auctionator.
- New `/writ prices` command shows whether Auctionator and TSM are loaded and what each one prices the sealed writs at.
- Window size setting: 90%, 100%, 110% or 125% on the Info tab, or any size from 80 to 150 with `/writ scale`.
- Less chat spam: opening a profession window no longer prints "Priced N writ recipes" every time, the "loaded" message only shows the first time, and the automatic shopping list refresh at the Auction House is silent. The login summary can be turned off on the Info tab.
- Writ customers in Riverglades can now be learned from quest map markers too.
- Delivery route no longer tells you to follow a quest marker for unknown customers (the game doesn't show one).
- Cleaned up leftover settings from older versions.

## v1.0.7 (2026-11-17)

- Profession filter on the Writs tab: All, Mine, Alch, Smith, Eng, LW, Tail. "Mine" is the default and shows only writs for the crafting professions your character knows (or all writs if you have none of the five).
- Search box on the Writs, Crates and Vendors tabs. On Writs it matches item, customer, zone and profession. Esc clears it.
- The Rep/gold column is coloured from red (worst value) to green (best value), compared against every writ you can do.
- The price age warning no longer says "1d old" right after midnight for a scan you did late the evening before. Auctionator only records the day an item was seen, so it now says "prices from yesterday" and only turns orange at 2 days or more.
- The sorted column is highlighted with an arrow showing the direction. A newly clicked column starts in its natural order: best rep per gold first, otherwise A-Z or cheapest first.
- Cleaner look: clearer alternating rows, a tinted header row, framed title bar and footer. The Writ and Item price columns are slightly faded so Total and Rep/gold stand out, and Qty is blank unless it is more than 1.
- Footer buttons are grouped (Drop all, Do today, Shop list | Waypoint, Search AH, Route), and Shop list is highlighted as the main action.
- The Rep/gold numbers no longer touch the zone names, and the footer text is shorter so it no longer wraps.

## v1.0.6 (2026-11-17)

- 38 more Expert writ customers with name, zone and coordinates, so 45 of the 60 Expert writs now show where to deliver. Includes the new Riverglades zone. This matters because the game doesn't show writ customers on the map.
- Four Expert customers that were marked "unconfirmed" or "see quest marker" are now confirmed.
- New zones in the delivery route: Swamp of Sorrows, The Hinterlands, Searing Gorge, Desolace, Tanaris, Un'Goro Crater and Riverglades.

## v1.0.5 (2026-11-14)

- "Drop all" button at the bottom of the Writs and Crates tabs clears today's list in one click.
- Costs of 1g or more now show the silver too (1g 04s instead of 1g).
- Writs and crates are now always priced at full AH value, even if the writ, item or crate is already in your bags. The "Free writs" filter is gone.
- Vendors tab: items you can afford but don't have the reputation for yet now say "needs Honored" (or Revered/Exalted) instead of "affordable".
- `/writ clear` now updates the open window on the Crates tab too.
- `/writ vendor` is listed in `/writ help` and on the Info tab.

## v1.0.4 (2026-11-13)

- All 259 Merchant's Favor prices checked against the live camp vendors: every listed price is correct. Gnomish Army Knife, Loot-A-Rang and Disorienting Smog Potion are in the game files but not sold by the camp vendors yet, and are marked that way.
- Vendor Favor prices are read again a moment after opening the vendor, in case item data loads late. New `/writ vendor` command shows what the vendor scan sees.
- Crates tab: filling options are always priced at full AH value, even if you already have the materials, so the truly cheapest material wins.
- Crates tab: the cheapest fill shows how many of the items you already have.

## v1.0.3 (2026-11-12)

- Prices refresh the moment Auctionator records new data, instead of when the window is reopened.
- The title bar warns when your AH prices are a day or more old.
- Formula: Enchant Boots - Speed now shows its Honored requirement.
- Gnomish Army Knife and Loot-A-Rang schematics (Honored) and Disorienting Smog Potion (Friendly) are now listed with their skill and reputation requirements. Their Favor cost is confirmed automatically the first time you open the vendor.

## v1.0.2 (2026-11-12)

- Crates tab can plan your day too: Shift-click or Ctrl-click crates and press Do today. Planned crates (and the cheapest way to fill them) go into the WritMaster shopping list with your writs.
- About section on the Info tab with version and credits. Development is done by a hardworking AI (& 1 lazy human).

## v1.0.1 (2026-11-12)

- New "AH auto: on/off" button in the title bar to choose whether WritMaster opens by itself at the Auction House.

## v1.0.0 (2026-11-12)

First public release for WoW: Forever 1.60.1.

- Writs tab: all 150 Craftsman's Writs sorted by rep per gold, priced with Auctionator (named writ or sealed writ, plus item or crafting materials).
- Customer locations for every known Journeyman writ, waypoints (TomTom or the built-in map pin) and a delivery route for the writs in your bags. Customers for Expert and Artisan writs are learned automatically from quest markers and turn-ins.
- Plan your day: Shift-click or Ctrl-click writs and press "Do today". Planned writs are tinted gold and the plan clears at daily reset.
- Auctionator shopping list "WritMaster" for today's writs, refreshed whenever you open the Auction House.
- Item tooltips in bags and on the AH with rep, cost and a BUY / SKIP verdict for writs.
- Crates tab: Waylaid Supplies crates and the Merchant's Favor they pay.
- Vendors tab: 326 Merchant's Favor items with cost, rep requirement and how much Favor you still need.
- Minimap button, addon compartment entry, auto-open at the Auction House and camp NPCs, daily reset timer.
