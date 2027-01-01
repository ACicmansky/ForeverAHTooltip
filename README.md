# Forever AH Tooltip

Shows the current Auction House prices and the best time of day to buy or sell on every item tooltip
in World of Warcraft (Forever): in your bags, bank, chat links and the Auction House itself.

The numbers come from the public Forever AH web app: <https://wow-forever-ah-web.pages.dev>
The addon contains **no personal data** - just item prices - and needs no setup in game.

## Install (3 steps)

1. Copy the `ForeverAHTooltip` folder into `World of Warcraft\_forever_\Interface\AddOns\`
   (so the path reads `...\Interface\AddOns\ForeverAHTooltip\ForeverAHTooltip.toc`).
2. Start the game (or type `/reload`) and make sure **Forever AH Tooltip** is enabled in the
   AddOns list (`Esc > Options > Addons`).
3. Double-click `Update-Prices.cmd` inside the addon folder. It downloads the latest prices into
   `Data.lua`, shows how old that snapshot is and, if automatic updates are not on yet, switches them on
   (see below). Type `/reload` in WoW when it asks you to - it only does when the prices actually
   changed. Hover any item: the prices appear.

Until step 3 is done, item tooltips show a single grey reminder line instead of prices.

## Keeping prices fresh

- **One script does both:** double-click `Update-Prices.cmd`. It downloads the latest prices into
  `Data.lua`, and if automatic updates are not on yet it also switches them on: two Windows tasks
  (`ForeverAHTooltip` and `ForeverAHTooltip Refresh`) refresh the prices silently in the background
  shortly after you sign in and every 30 minutes afterwards. Running it again only pulls the latest
  prices - tasks that already exist are never recreated or changed - and prints how old the downloaded
  snapshot is. It asks for a `/reload` in WoW only when `Data.lua` really changed; when the prices are
  already current it says so instead, so you can simply close the window.
- To turn automatic updates off, e.g. when you stop playing: double-click `Unschedule.cmd`. It
  removes both tasks; from then on run `Update-Prices.cmd` by hand whenever you want fresh prices.
- A failed download (no internet, server down) never damages your current `Data.lua`: the script
  keeps the old file and shows an error instead. Just run it again later.
- **Updates:** double-clicking `Update-Prices.cmd` also checks
  <https://github.com/ACicmansky/ForeverAHTooltip/releases/latest> and asks `[Y/N]` when a newer addon
  version is out - your prices and the scheduled refresh stay intact, and the background runs never touch
  addon code. Manual download: <https://github.com/ACicmansky/ForeverAHTooltip/releases/latest/download/ForeverAHTooltip.zip>.

## What the tooltip shows

```
Forever AH    Now 37s 80c · Cheapest 36s · 7d median 25s (+51%) · 24h 24s [OVERPRICED]
  Best buy: 23:00–02:00  ~23s (-8%)
  Best sell: 01:00–04:00  ~26s (+6%)
  Supply 6,717 · Sells ~21,468/day · Demand HIGH          12m ago
```

Gear that can be disenchanted adds one line, and gear that is not on the Auction House at all shows its
disenchant value on its own:

```
Forever AH    Now 1g 20s · 7d median 1g 12s (+7%) · 24h 1g 15s [FAIR]
  DE ~1g 38s (+15% vs Now)
  Supply 42 · Sells ~3.4/day · Demand MED          12m ago

Forever AH    DE ~42s
```

In plain words:

- **Now** - the realistic price to buy the item right now: the volume-weighted price of the
  cheapest 30% of what is listed, so a single cheap bait listing does not drag it down.
- **Cheapest** - the single lowest listing. It is only shown when that listing sits at least 5%
  under **Now**, i.e. when there is a real bargain at the bottom; a 2-copper difference is noise and
  stays hidden.
- **7d median** - the price the item actually sold at over the last 7 days: the median of the hourly
  snapshots in which units genuinely moved, weighted by how many moved. Because it uses sales rather
  than listings, it shrugs off short price spikes and overpriced walls that never sold. The percentage
  is how far **Now** (or the **Listed** price of an Auction House listing you hover) sits from it.
- **24h** - the same median over the last 24 hours only, shown when the item sold in that window: a quick
  read on where the price sits today against the 7-day norm. Left out when nothing sold in the last 24 hours.
- **Verdict** - `INSTANT BUY` (cheaper than selling it to a vendor), `GREAT BUY`, `GOOD BUY`, `FAIR`,
  `HIGH` or `OVERPRICED`, judged against **7d median**. `No recent sales` means nothing is estimated
  to have sold in 7 days, so there is nothing to compare against.
- **Best buy / Best sell** - the 3-hour window in your own PC's clock when the item historically sold
  cheapest / dearest, with the typical sold price in that window (`~`) and how far it sits from
  **7d median**. Only hours with real sales count; when sales show no hourly pattern the tooltip shows
  **Buy around / Sell around** price targets instead, and hides both lines when there are not enough
  recent sales.
- **DE** - the expected value of disenchanting the item (Uncommon and Rare weapons and armour only), net of
  the Auction House cut: what its shards, essences or dust typically sell for. `~` because the loot is random.
  Whenever a price is available - **Now**, or the **Listed** price of an Auction House listing you hover -
  the bracketed percentage compares them: green and positive, buying and disenchanting pays more than the
  item costs; grey and negative, selling it as it is earns more. Gear not in the hourly snapshot - a
  soulbound dungeon drop, or a newly listed BoE - shows just the single `Forever AH  DE ~<price>` line
  (with `vs Listed` when hovering it on the Auction House).
- **Supply · Sells/day · Demand** - how many are listed, how many sell per day (estimated) and how
  reliable the numbers are. On the right: how old the data is (`stale` once it is over 3 hours old -
  run `Update-Prices.cmd`).

One honest caveat: Blizzard's API provides hourly snapshots of the Auction House, not a tape of
completed trades. An item is counted as sold when a listing with plenty of time left disappears
without being reposted - relists, cancel-and-repost undercuts and expirations are filtered out, and a
partial stack buyout is a guaranteed sale - but a full stack cancelled early cannot be told apart from a
sale with 100% certainty.

## Commands

| Command | What it does |
| --- | --- |
| `/faht` | Status: how many items are loaded, data age, clock mode and whether tooltips are on. |
| `/faht off` / `/faht on` | Hide / show the tooltip lines. |
| `/faht utc` / `/faht local` | Show the Buy/Sell windows in UTC instead of your local time, and back. |

The game must reload (`/reload`) to read a freshly downloaded `Data.lua`.

## For addon developers: the price API

Other addons can read the same prices. Two globals are provided:

- `ForeverAHTooltip_Get(item)` accepts an item ID (`2589`), a numeric string (`"2589"`) or an item link
  (`"|Hitem:2589:...|h[...]|h"`, `"item:2589"`). It returns `nil` when there is no data for the item
  (or `Data.lua` is still the empty stub) and otherwise a fresh plain table - mutate it freely, the
  addon's own data is never touched:

  | Field | Meaning |
  | --- | --- |
  | `itemId` | The resolved item ID. |
  | `low30`, `min`, `median7d` | **Now**, **Cheapest** and **7d median** in copper, as on the tooltip (`0` = none). |
  | `supply`, `soldPerDay` | How many are listed and how many sell per day (estimated). |
  | `demandConf` | `"LOW"`, `"MED"` or `"HIGH"` - the tooltip's **Demand** label. |
  | `generatedAt`, `ageSeconds` | Unix time of the snapshot and its age right now (never negative). |
  | `bestBuyHourUtc`, `bestSellHourUtc` | UTC hour (0-23) the best 3-hour buy / sell window opens, or `-1` when the sales show no hourly pattern - then the two prices below are the p25 / p75 targets shown as **Buy around / Sell around**. |
  | `bestBuyPct`, `bestSellPct`, `bestBuyPrice`, `bestSellPrice` | The windows' typical sold prices in copper and how far they sit from **7d median** (integer percent). |
  | `med24`, `deValue` | **24h** median and **DE** disenchant value in copper, or `nil` when the item has none or `Data.lua` is an older snapshot (before v0.3.0) that carries neither table. |

  The six `best...` fields are `nil` when timing data is absent (6-slot rows), and `bestBuyPrice` /
  `bestSellPrice` are also `nil` on older 10-slot rows. All values are plain numbers or strings.
  Since v0.3.0 an item that is not listed but does have a disenchant value (a soulbound dungeon drop) returns a
  table as well: `low30`, `min` and `median7d` are `0`, `demandConf` is `"LOW"`, the six `best...` fields are
  `nil` and `deValue` is set - so check `low30 > 0` before reading a price, as the example does.
- `GetAuctionBuyout(item)` is the classic cross-addon helper: the going price in copper (`low30`, else
  `min`) or `nil`, same accepted item forms. It is registered only while no other addon defines
  `GetAuctionBuyout` (Auctionator, TSM, Auctioneer ... keep theirs), so check for it before use.

```lua
local p = ForeverAHTooltip_Get(2589)              -- item ID, "2589" or an item link
if p and p.low30 > 0 then
    print("Now " .. p.low30 .. " copper · " .. p.demandConf .. " demand · " .. math.floor(p.ageSeconds / 60) .. " min old")
end
local buyout = GetAuctionBuyout and GetAuctionBuyout(2589)   -- copper or nil (only ours when no other addon defines it)

local d = ForeverAHTooltip_Get(34335)             -- a green item that is not listed: no price, but disenchantable
if d and d.deValue then
    print("Disenchant ~" .. d.deValue .. " copper")
end
```

## Files

| File | Purpose |
| --- | --- |
| `ForeverAHTooltip.toc`, `ForeverAHTooltip.lua` | The addon itself. |
| `Data.lua` | The price data (replaced by the updater). |
| `Update-Prices.cmd` | Downloads the latest prices; when double-clicked, also switches on the automatic refresh tasks if they are not there yet, and offers to install a newer addon version from GitHub Releases. |
| `Unschedule.cmd` | Removes both automatic refresh tasks again - double-click it when you stop playing. |
| `RunHidden.vbs` | Runs the scheduled silent refresh without flashing a console window. |
| `LICENSE` | MIT license. |

Prices update roughly every hour on the server; the addon only reads them.

## License

MIT - see [LICENSE](LICENSE). Free for anyone to use, change and redistribute, also in your own addon.
