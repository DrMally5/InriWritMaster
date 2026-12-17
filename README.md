<img src="media/logo.png" width="128" align="right" alt="">

# Inri's WritMaster

Get Azeroth Commerce Authority (Alliance) and Durotar Supply and Logistics (Horde) reputation for the least gold in **WoW: Forever**.

WritMaster prices every Craftsman's Writ with Auctionator, sorts them by rep per gold, tells you where each customer stands, and builds your Auction House shopping list.

Type `/writ` to open it, or click the minimap button.

## Features

**Writs**
- All 150 Craftsman's Writs (Journeyman 175 rep, Expert 225, Artisan 300), sorted by rep per gold after the writ's gold reward. Writs where the gold back beats the cost show as a green profit, and `/writ profit` lists them.
- Cost = the writ (named writ, or a sealed writ as an estimate) + the requested item, bought on the AH or crafted from materials, whichever is cheaper. Open your profession window once so it can price crafting.
- Writs are one-time quests since the 2026-12-08 hotfix: completed writs are marked, left out of planning, and the footer shows Completed X / 150 and the rep you still have left to earn.
- Filter by profession ("Mine" shows only your crafting professions) and search by item, customer or zone. Rep per gold is coloured from red (poor) to green (best value).

**Customers and routes**
- Customer name and coordinates for every known writ, with a waypoint on right-click (TomTom if installed, otherwise the built-in map pin).
- The **Route** button shows a delivery route for the writs in your bags right in the window (`/writ route` prints it in chat).
- The route takes the shortest order it can find, including the boat or zeppelin to the other continent, and after each turn-in it sets a waypoint to the next stop by itself. Writs whose item isn't in your bags are left out, and you can Alt-click a writ in the list to skip it until the daily reset. A small arrow points at the next stop while the route runs (TomTom users get TomTom's arrow). Want a different order? Drag the stops in the route; **Auto order** puts it back.
- Customers for all Journeyman and Expert writs and 38 of 45 Artisan writs are built in. The game doesn't mark most writ customers on the map, so WritMaster also remembers each new customer on your account the first time you turn that writ in.

**Plan your day**
- Goal planner on the Info tab: days and gold to your next standing and to Exalted, doing the 5, 10 or 20 best-value writs a day.
- Shift-click a writ, or Ctrl-click several and press **Do today**. Planned writs are tinted gold.
- **Shop list** creates an Auctionator shopping list called "WritMaster" with everything still missing for today's writs. It refreshes automatically when you open the Auction House.
- **Buy next** at the Auction House buys today's list one item at a time: press to find the item, press again to confirm. It never pays more than the planned price +25%, and bought items come off the list. Bind it to a key for one-key shopping.
- **Scan all** at the Auction House searches every writ in the list (or every crate and its materials on the Crates tab) through Auctionator in one click. It follows your filters, and selecting rows searches just those.

**Tooltips**
- Writs in your bags and on the AH show rep, total cost, rep per gold, the customer and a **BUY / SKIP** verdict.
- Writ tooltips say whether you have the requested item ("You have", "In the mail" or "Need" with its AH price).
- **Mail tracking:** whatever you buy on the AH (with Buy next, Auctionator or anything else) counts as yours while it waits in the mailbox, so it's never bought twice. A mailbox icon marks those writs. WritMaster also warns you before a purchase that's bigger than your list needs.
- Hold Shift over a row in the WritMaster window to see its full breakdown.

**Merchant's Favor**
- Crates tab: Waylaid Supplies crates, what they take and the Favor they pay. Shift-click a crate to plan it for today, and again to plan several of the same crate (shown as 20x); Shift-right-click takes one off. Shop list and Buy next buy every crate and its fill.
- **Fill crate:** each press fills the next crate in your bags that you have the materials for, so you can just keep pressing until they're all done. Split stacks (4 + 4 for an 8x fill) are merged into one stack first. Bind it to a key in Key Bindings > AddOns.
- Vendors tab: all Merchant's Favor items with their cost, the reputation they need and how much more Favor you need.

**Quality of life**
- Opens itself at the Auction House and at camp vendors (you can turn this off on the Info tab).
- Minimap button and addon compartment entry.

## Commands

| Command | What it does |
| --- | --- |
| `/writ` | Open or close the window |
| `/writ route` | Delivery route for writs in your bags |
| `/writ route auto` | Back to the automatic route order after dragging stops |
| `/writ arrow` | Turn the route arrow on or off |
| `/writ list` | Build the Auctionator shopping list |
| `/writ clear` | Clear today's plan |
| `/writ mm` | Show or hide the minimap button |
| `/writ scale 80-150` | Window size in percent |

`/writmaster` and `/iwm` work too.

## Requirements

- WoW: Forever (Interface 16001)
- [Auctionator](https://www.curseforge.com/wow/addons/auctionator) for prices and shopping lists (recommended). Without it, Scan all searches the AH itself.
- TradeSkillMaster (optional) as a second price source
- TomTom (optional) for arrow waypoints

## Data and accuracy

Writ quests, items and customer locations come from game data and community sources (Questie's database). The last 7 Artisan customers, Artisan crate payouts and a few vendor prices are not confirmed yet. The addon learns customers as you play, and the static data will be updated as more becomes known. Corrections are welcome in [Issues](../../issues).

## Credits

Development is done by a hardworking AI (& 1 lazy human).

## License

MIT, see [LICENSE](LICENSE).
