"""Inri's AH Tracker for WoW Forever.

Reads Blizzard's official auction house snapshots (Battle.net Game Data API),
works out what actually sells from listings that vanish between snapshots,
and ranks flips by realistic profit. Read-only: it never touches the game.

  python tracker.py          pull the latest snapshot (if new) and rank flips
  python tracker.py loop     keep running, check every 10 minutes
  python tracker.py houses   list the auction houses Blizzard returns
  python tracker.py report   rank flips again from saved data (no download)
"""
import base64
import configparser
import datetime as dt
import email.utils
import gzip
import json
import re
import os
import sqlite3
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
DB_PATH = os.path.join(HERE, "ahdata.sqlite")
CONFIG_PATH = os.path.join(HERE, "config.ini")

# Shortest time a listing with this time_left can still have on it.
# A listing that vanishes before that time is up was bought or cancelled, not expired.
VERSION = "4.4"
WATCH = []  # items worth checking live in game: they sell often at a known price
NEAR = []  # best "almost flips" from the last ranking, shown so you can judge the filters
TL_MIN = {"SHORT": 0, "MEDIUM": 30 * 60, "LONG": 2 * 3600, "VERY_LONG": 8 * 3600}  # Forever: 2h/8h/24h posts
MAX_GAP = 2 * 3600 + 15 * 60    # only learn sales from snapshots at most ~2h apart
KEEP_DAYS = 14
AH_CUT = 0.05

# ---------------------------------------------------------------- config

DEFAULTS = {
    "region": "eu",
    "ruleset_id": "1",
    "house_id": "",
    "faction": "Alliance",
    "client_id": "",
    "client_secret": "",
    "locale": "en_GB",
    "min_profit_gold": "1",
    "min_margin_pct": "10",
    "min_sold_per_day": "1",
    "hold_days": "2",
    "min_sale_events": "3",
    "max_buy_gold": "500",
    "top_n": "40",
    "watch_n": "400",                # live watchlist size (Phase 2: was 150)
    "watch_min_profit_gold": "0.15", # smallest profit a watch item must be able to make (micro bankroll)
    "addon_data_path": r"..\Interface\AddOns\InriAHData\Data.lua",
    "out_dir": "",
}


def load_config():
    cp = configparser.ConfigParser()
    cp.read(CONFIG_PATH, encoding="utf-8")
    cfg = dict(DEFAULTS)
    if cp.has_section("tracker"):
        for k, v in cp.items("tracker"):
            cfg[k] = v.strip()
    return cfg


def gold(copper):
    copper = int(round(copper))
    sign = "-" if copper < 0 else ""
    copper = abs(copper)
    g, rest = divmod(copper, 10000)
    s, c = divmod(rest, 100)
    if g:
        return f"{sign}{g}g{s:02d}s"
    if s:
        return f"{sign}{s}s{c:02d}c"
    return f"{sign}{c}c"


# ---------------------------------------------------------------- Blizzard API

class Api:
    def __init__(self, cfg):
        self.cfg = cfg
        self.region = cfg["region"].lower()
        self.token = None
        self.token_until = 0

    def _token(self):
        if self.token and time.time() < self.token_until - 60:
            return self.token
        cid, sec = self.cfg["client_id"], self.cfg["client_secret"]
        if not cid or not sec:
            sys.exit("Put your client_id and client_secret in config.ini first.")
        req = urllib.request.Request(
            "https://oauth.battle.net/token",
            data=b"grant_type=client_credentials",
            headers={
                "Authorization": "Basic " + base64.b64encode(f"{cid}:{sec}".encode()).decode(),
                "Content-Type": "application/x-www-form-urlencoded",
            },
        )
        try:
            with urllib.request.urlopen(req, timeout=30) as r:
                data = json.loads(r.read())
        except urllib.error.HTTPError as e:
            sys.exit(f"Battle.net login failed (HTTP {e.code}). Check client_id/client_secret in config.ini.")
        self.token = data["access_token"]
        self.token_until = time.time() + int(data.get("expires_in", 3600))
        return self.token

    def get(self, path, namespace, since=None, retries=3):
        """Returns (json or None if not modified, last_modified_epoch or None)."""
        q = urllib.parse.urlencode({"namespace": f"{namespace}-{self.region}", "locale": self.cfg["locale"]})
        url = f"https://{self.region}.api.blizzard.com{path}?{q}"
        headers = {"Authorization": "Bearer " + self._token(), "Accept-Encoding": "gzip"}
        if since:
            headers["If-Modified-Since"] = email.utils.formatdate(since, usegmt=True)
        for attempt in range(retries):
            try:
                with urllib.request.urlopen(urllib.request.Request(url, headers=headers), timeout=120) as r:
                    raw = r.read()
                    if r.headers.get("Content-Encoding") == "gzip":
                        raw = gzip.decompress(raw)
                    lm = r.headers.get("Last-Modified")
                    lm = email.utils.parsedate_to_datetime(lm).timestamp() if lm else None
                    return json.loads(raw), lm
            except urllib.error.HTTPError as e:
                if e.code == 304:
                    return None, since
                if e.code == 404:
                    raise
                if attempt == retries - 1:
                    raise
            except (urllib.error.URLError, TimeoutError, ConnectionError):
                if attempt == retries - 1:
                    raise
            time.sleep(5 * (attempt + 1))
        return None, None


def houses(api, cfg):
    data, _ = api.get(f"/data/wow/ruleset/{cfg['ruleset_id']}/auctions/", "dynamic-forever")
    out = []
    for h in data.get("auctions", []):
        name = h.get("name")
        if isinstance(name, dict):
            name = name.get("en_GB") or name.get("en_US") or next(iter(name.values()), "")
        out.append((h.get("id"), name or ""))
    return out, data


def pick_house(api, cfg):
    if cfg["house_id"]:
        return int(cfg["house_id"])
    hs, _ = houses(api, cfg)
    fac = cfg["faction"].lower()
    matches = [h for h in hs if fac in h[1].lower()]
    if len(matches) == 1:
        return int(matches[0][0])
    print("Could not pick your auction house automatically. Houses Blizzard returned:")
    for hid, name in hs:
        print(f"  {hid}: {name}")
    sys.exit("Set house_id in config.ini to your house and run again.")


# ---------------------------------------------------------------- storage

SCHEMA = """
CREATE TABLE IF NOT EXISTS meta(k TEXT PRIMARY KEY, v TEXT);
CREATE TABLE IF NOT EXISTS snaps(ts INTEGER PRIMARY KEY, gap INTEGER, listings INTEGER, learned INTEGER);
CREATE TABLE IF NOT EXISTS prev(aid INTEGER PRIMARY KEY, key TEXT, unit INTEGER, qty INTEGER, tl TEXT, com INTEGER);
CREATE TABLE IF NOT EXISTS sales(ts INTEGER, key TEXT, unit INTEGER, qty INTEGER);
CREATE INDEX IF NOT EXISTS sales_key ON sales(key, ts);
CREATE TABLE IF NOT EXISTS names(id INTEGER PRIMARY KEY, name TEXT, checked INTEGER);
"""


def db_open(path=DB_PATH):
    con = sqlite3.connect(path)
    con.executescript(SCHEMA)
    return con


def meta_get(con, k, default=None):
    row = con.execute("SELECT v FROM meta WHERE k=?", (k,)).fetchone()
    return row[0] if row else default


def meta_set(con, k, v):
    con.execute("INSERT OR REPLACE INTO meta VALUES(?,?)", (k, str(v)))


# ---------------------------------------------------------------- snapshot -> listings

def item_key(item):
    """Item id, plus bonus lists / suffix so 'of the Bear' and 'of the Monkey' stay apart."""
    key = str(item["id"])
    bl = item.get("bonus_lists")
    if bl:
        key += "b" + ".".join(str(b) for b in sorted(bl))
    for m in item.get("modifiers") or []:
        # random suffix / enchant style modifiers change the item; level/context ones do not
        if m.get("type") in (9, 28):
            continue
        key += f"m{m.get('type')}={m.get('value')}"
    if item.get("rand"):
        key += f"r{item['rand']}"
    if item.get("pet_species_id"):
        key += f"p{item['pet_species_id']}"
    return key


def parse_listings(auctions_json, commodities_json):
    """-> {auction_id: (key, unit_price, qty, time_left, is_commodity)}. Bid-only listings are skipped."""
    out = {}
    for com, src in ((0, auctions_json), (1, commodities_json)):
        if not src:
            continue
        for a in src.get("auctions") or []:
            qty = int(a.get("quantity") or 1)
            if "unit_price" in a:
                unit = int(a["unit_price"])
            elif a.get("buyout"):
                unit = int(a["buyout"]) // max(qty, 1)
            else:
                continue
            if unit <= 0:
                continue
            out[int(a["id"])] = (item_key(a["item"]), unit, qty, a.get("time_left", "SHORT"), com)
    return out


def ingest(con, ts, listings):
    """Diff against the previous snapshot, learn sales, store prices. Returns sales learned."""
    last = con.execute("SELECT max(ts) FROM snaps").fetchone()[0]
    if last is not None and ts <= last:
        return None  # already have it
    gap = (ts - last) if last is not None else None

    learned = 0
    if gap is not None and gap <= MAX_GAP:
        prev = {r[0]: r[1:] for r in con.execute("SELECT aid,key,unit,qty,tl,com FROM prev")}
        prev_min = {}
        for key, unit, qty, _, _ in prev.values():
            if key not in prev_min or unit < prev_min[key]:
                prev_min[key] = unit
        # New listings per item. Sellers often cancel and repost cheaper (undercutting);
        # without seller names that looks like a sale, so each new listing at or below a
        # vanished one's price cancels out one "sale".
        fresh = {}
        for aid, (key, unit, qty, tl, _) in listings.items():
            if aid not in prev and tl in ("VERY_LONG", "LONG"):
                fresh.setdefault(key, []).append(unit)
        # Commodities are always bought cheapest first. If a cheaper listing is still there
        # untouched, a more expensive one that vanished was cancelled, not bought.
        untouched_min = {}
        for aid, (key, unit, qty, tl, com) in prev.items():
            now = listings.get(aid)
            if com and now is not None and now[2] == qty:
                if key not in untouched_min or unit < untouched_min[key]:
                    untouched_min[key] = unit
        cand = []
        for aid, (key, unit, qty, tl, com) in prev.items():
            now = listings.get(aid)
            if now is None:
                if TL_MIN.get(tl, 0) < gap:
                    continue  # could simply have expired
                # buyers take the cheap end; an overpriced listing vanishing is almost always a cancel
                if unit > prev_min[key] * 1.15:
                    continue
                if com and key in untouched_min and unit > untouched_min[key]:
                    continue
                cand.append((key, unit, qty, True))
            elif now[2] < qty:
                cand.append((key, unit, qty - now[2], False))  # part of a stack bought: a sure sale
        cand.sort(key=lambda c: c[1])
        agg = {}
        for key, unit, qty, vanished in cand:
            reposts = fresh.get(key)
            if vanished and reposts:
                below = [u for u in reposts if 0.5 * unit <= u <= unit]
                if below:
                    reposts.remove(max(below))
                    continue
            agg[(key, unit)] = agg.get((key, unit), 0) + qty
            learned += qty
        con.executemany("INSERT INTO sales VALUES(?,?,?,?)", [(ts, k, u, q) for (k, u), q in agg.items()])
    con.execute("INSERT INTO snaps VALUES(?,?,?,?)", (ts, gap, len(listings), learned))
    con.execute("DELETE FROM prev")
    con.executemany("INSERT INTO prev VALUES(?,?,?,?,?,?)", [(aid,) + v for aid, v in listings.items()])
    cutoff = ts - KEEP_DAYS * 86400
    for t in ("sales", "snaps"):
        con.execute(f"DELETE FROM {t} WHERE ts < ?", (cutoff,))
    con.commit()
    return learned


# ---------------------------------------------------------------- analysis

def weighted_quantile(pairs, frac):
    pairs = sorted(pairs)
    total = sum(q for _, q in pairs)
    acc = 0
    for p, q in pairs:
        acc += q
        if acc >= total * frac:
            return p
    return pairs[-1][0] if pairs else None


def weighted_median(pairs):
    pairs = sorted(pairs)
    total = sum(q for _, q in pairs)
    acc = 0
    for p, q in pairs:
        acc += q
        if acc * 2 >= total:
            return p
    return None


def covered_seconds(con, since):
    row = con.execute("SELECT coalesce(sum(gap),0) FROM snaps WHERE ts>=? AND gap IS NOT NULL AND gap<=?",
                      (since, MAX_GAP)).fetchone()
    return row[0]


def rank_flips(con, cfg, listings, now_ts):
    min_profit = float(cfg["min_profit_gold"]) * 10000
    min_margin = float(cfg["min_margin_pct"]) / 100
    min_per_day = float(cfg["min_sold_per_day"])
    hold_days = float(cfg["hold_days"])
    min_events = int(cfg["min_sale_events"])
    max_buy = float(cfg["max_buy_gold"]) * 10000
    watch_min_profit = float(cfg["watch_min_profit_gold"]) * 10000

    since7 = now_ts - 7 * 86400
    since3 = now_ts - 3 * 86400
    cover = covered_seconds(con, since7)
    if cover <= 0:
        return [], 0
    days = cover / 86400
    rate_days = max(days, 1.0)  # with under a day of data, don't extrapolate a few sales into a big rate

    sales = {}
    for ts, key, unit, qty in con.execute("SELECT ts,key,unit,qty FROM sales WHERE ts>=?", (since7,)):
        sales.setdefault(key, []).append((ts, unit, qty))
    n_intervals = con.execute("SELECT count(*) FROM snaps WHERE ts>=? AND gap IS NOT NULL AND gap<=?",
                              (since7, MAX_GAP)).fetchone()[0]
    # One-off sweeps (someone buying out a whole price ladder to reset the market) are real
    # purchases but not normal demand. Cap each snapshot's count at twice the item's
    # average of the other snapshots, so one sweep can't make an item look like a best seller.
    if n_intervals >= 3:
        for key, ev in sales.items():
            per_ts = {}
            for ts, u, q in ev:
                per_ts[ts] = per_ts.get(ts, 0) + q
            if len(per_ts) < 1:
                continue
            vals = sorted(per_ts.values())
            rest = sum(vals[:-1]) / max(1, n_intervals - 1)
            limit = max(1.0, 2 * rest)
            scale = {ts: min(1.0, limit / v) for ts, v in per_ts.items()}
            sales[key] = [(ts, u, q * scale[ts]) for ts, u, q in ev]

    by_key = {}
    for key, unit, qty, _, com in listings.values():
        by_key.setdefault(key, []).append((unit, qty, com))

    flips = []
    NEAR.clear()
    WATCH.clear()
    for key, ev in sales.items():
        need = min_events if key.isdigit() else max(min_events, 5)  # suffix gear: rarer, noisier
        if len(ev) < need:
            continue
        recent = [(u, q) for ts, u, q in ev if ts >= since3]
        use = recent if len(recent) >= min_events else [(u, q) for _, u, q in ev]
        # a price it reliably sells at: the lower part of recent sales, not the average
        sale_price = weighted_quantile(use, 0.35)
        sold = sum(q for _, _, q in ev)
        per_day = sold / rate_days
        if per_day < min_per_day:
            continue
        cap = max(1, int(per_day * min(hold_days, 1.0)))  # never more than about a day of sales
        ceiling = sale_price * (1 - AH_CUT) * (1 - min_margin)
        # live watchlist: plain items only (gear with suffixes can't be searched by item ID alone)
        # (Phase 2: cheap liquid items stay in: the addon decides with your bankroll profile)
        if key.isdigit() and ceiling <= max_buy and cap * sale_price * (1 - AH_CUT) * min_margin >= watch_min_profit:
            WATCH.append(dict(item_id=int(key), sell=int(sale_price), per_day=per_day, cap=cap,
                              turnover=min(per_day, cap) * sale_price))
        if key not in by_key:
            continue
        offers = sorted(by_key[key])

        # Buy the cheapest listings one by one. After buying the first k, you have to sell
        # just under the next listing left (or at the normal sale price, whichever is lower).
        best = None
        near = None
        bought_q = cost = 0
        for i, (unit, qty, com) in enumerate(offers):
            if unit > ceiling:
                break  # nothing from here up can be a good buy
            room = cap - bought_q
            if room <= 0:
                break
            take = min(qty, room) if com else qty
            if not com and qty > room and bought_q + qty > cap * 1.5:
                break  # whole stack only, and it is far more than sells
            bought_q += take
            cost += unit * take
            partial = take < qty
            nxt = unit if partial else (offers[i + 1][0] if i + 1 < len(offers) else None)
            sell = sale_price if nxt is None else min(sale_price, nxt - 1)
            profit = sell * (1 - AH_CUT) * bought_q - cost
            if profit > 0 and (near is None or profit > near["profit"]):
                near = dict(qty=bought_q, cost=cost, max_unit=unit, sell=int(sell), profit=profit)
            if profit >= cost * min_margin and (best is None or profit > best["profit"]):
                best = dict(qty=bought_q, cost=cost, max_unit=unit, sell=int(sell), profit=profit)
            if partial:
                break
        if not best or best["profit"] < min_profit or best["max_unit"] > max_buy:
            if near and near["max_unit"] <= max_buy:
                near.update(key=key, item_id=int(re.match(r"\d+", key).group()), per_day=per_day,
                            margin=near["profit"] / near["cost"], variant=not key.isdigit())
                NEAR.append(near)
            continue
        best.update(cheapest=offers[0][0], key=key, item_id=int(key.split("b")[0].split("m")[0].split("r")[0].split("p")[0]),
                    sale_price=int(sale_price), per_day=per_day, events=len(ev),
                    margin=best["profit"] / best["cost"] if best["cost"] else 0,
                    variant=not key.isdigit())
        flips.append(best)
    flips.sort(key=lambda f: f["profit"], reverse=True)
    NEAR.sort(key=lambda f: f["profit"], reverse=True)
    del NEAR[10:]
    WATCH.sort(key=lambda w: w["turnover"], reverse=True)
    del WATCH[int(cfg["watch_n"]):]
    return flips[: int(cfg["top_n"])], days


# ---------------------------------------------------------------- item names

def fill_names(con, api, ids):
    """Names from Blizzard's Forever item data. Many are missing there; the in-game helper shows real names."""
    now = int(time.time())
    for iid in ids:
        row = con.execute("SELECT name, checked FROM names WHERE id=?", (iid,)).fetchone()
        if row and (row[0] or now - row[1] < 7 * 86400):
            continue
        name = None
        try:
            data, _ = api.get(f"/data/wow/item/{iid}", "static-forever")
            n = data.get("name") if data else None
            name = n if isinstance(n, str) else (n or {}).get("en_GB")
        except Exception:
            pass
        con.execute("INSERT OR REPLACE INTO names VALUES(?,?,?)", (iid, name, now))
    con.commit()


def name_of(con, iid):
    row = con.execute("SELECT name FROM names WHERE id=?", (iid,)).fetchone()
    return row[0] if row and row[0] else f"item {iid}"


# ---------------------------------------------------------------- output

def lua_str(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"').replace("\n", " ") + '"'


def write_outputs(con, cfg, flips, days, snap_ts):
    out_dir = cfg.get("out_dir") or HERE
    stamp = dt.datetime.fromtimestamp(snap_ts).strftime("%Y-%m-%d %H:%M")
    hours = days * 24
    lines = [f"AH flips v{VERSION}  |  snapshot {stamp}  |  based on {hours:.0f}h of tracked sales  |  after 5% AH cut",
             ""]
    if hours < 24:
        lines.append("Note: less than a day of data so far. Sales/day figures get reliable after ~24h of running.")
        lines.append("")
    hdr = f"{'#':>2}  {'Item':<34} {'Buy':>5} {'up to':>10} {'sell at':>10} {'profit':>10} {'sold/day':>8}"
    lines += [hdr, "-" * len(hdr)]
    for i, f in enumerate(flips, 1):
        nm = name_of(con, f["item_id"]) + (" *" if f["variant"] else "")
        lines.append(f"{i:>2}  {nm[:34]:<34} {f['qty']:>5} {gold(f['max_unit']):>10} {gold(f['sell']):>10} "
                     f"{gold(f['profit']):>10} {f['per_day']:>8.1f}")
    if not flips:
        lines.append("No flips that pass your filters right now.")
    lines += ["", "Buy = how many to buy. 'up to' = most to pay per item. '*' = specific variant (suffix/bonus):",
              "check the exact item before buying. In game: /ahflips makes the Auctionator shopping list.",
              "", "Close calls (profitable but under your min profit / margin):"]
    for f in NEAR:
        nm = name_of(con, f["item_id"]) + (" *" if f["variant"] else "")
        lines.append(f"    {nm[:34]:<34} {f['qty']:>5} {gold(f['max_unit']):>10} {gold(f['sell']):>10} "
                     f"{gold(f['profit']):>10} {f['margin'] * 100:>5.1f}%")
    if not NEAR:
        lines.append("    none")
    lines += ["", "Recent snapshots (time, listings, sold items learned):"]
    for ts, gap, n, learned in con.execute("SELECT ts,gap,listings,learned FROM snaps ORDER BY ts DESC LIMIT 6"):
        note = "first" if gap is None else ("gap too long, not used" if gap > MAX_GAP else f"{learned}")
        lines.append(f"  {dt.datetime.fromtimestamp(ts):%m-%d %H:%M}  {n:>7}  {note}")
    with open(os.path.join(out_dir, "flips.txt"), "w", encoding="utf-8") as fh:
        fh.write("\n".join(lines) + "\n")

    with open(os.path.join(out_dir, "flips.csv"), "w", encoding="utf-8") as fh:
        fh.write("item_id,name,variant_key,buy_qty,max_unit_copper,sell_copper,profit_copper,sold_per_day,sale_events,sale_price_copper,cheapest_now_copper\n")
        for f in flips:
            fh.write(f"{f['item_id']},\"{name_of(con, f['item_id'])}\",{f['key']},{f['qty']},{f['max_unit']},"
                     f"{f['sell']},{int(f['profit'])},{f['per_day']:.2f},{f['events']},{f['sale_price']},{f.get('cheapest', 0)}\n")

    best = flips[0] if flips else None
    status = {"updated": int(snap_ts), "flips": len(flips), "hours": round(hours, 1),
              "best_name": name_of(con, best["item_id"]) if best else "",
              "best_profit": int(best["profit"]) if best else 0,
              "total_profit": int(sum(f["profit"] for f in flips))}
    tmp = os.path.join(out_dir, "status.json.tmp")
    with open(tmp, "w", encoding="utf-8") as fh:
        json.dump(status, fh)
    os.replace(tmp, os.path.join(out_dir, "status.json"))

    path = cfg["addon_data_path"]
    if not os.path.isabs(path):
        path = os.path.normpath(os.path.join(HERE, path.replace("\\", os.sep)))
    if os.path.isdir(os.path.dirname(path)):
        rows = []
        for f in flips:
            rows.append("  {id=%d, qty=%d, maxUnit=%d, sell=%d, profit=%d, perDay=%.1f, variant=%s}"
                        % (f["item_id"], f["qty"], f["max_unit"], f["sell"], int(f["profit"]), f["per_day"],
                           "true" if f["variant"] else "false"))
        watch = ["  {id=%d, sell=%d, perDay=%.1f, cap=%d}" % (w["item_id"], w["sell"], w["per_day"], w["cap"])
                 for w in WATCH]
        body = ("-- Written by InriAHTracker. Do not edit; it is replaced every hour.\n"
                f"InriAHData = {{\n updated = {int(snap_ts)},\n hours = {hours:.1f},\n flips = {{\n"
                + ",\n".join(rows) + "\n },\n watch = {\n" + ",\n".join(watch) + "\n }\n}\n")
        tmp = path + ".tmp"
        with open(tmp, "w", encoding="utf-8") as fh:
            fh.write(body)
        os.replace(tmp, path)
    return "\n".join(lines)


# ---------------------------------------------------------------- main flow

def pull(cfg, con, api, verbose=True):
    house = pick_house(api, cfg)
    rs = cfg["ruleset_id"]
    last_lm = meta_get(con, "last_modified")
    last_lm = float(last_lm) if last_lm else None
    auctions, lm = api.get(f"/data/wow/ruleset/{rs}/auctions/{house}", "dynamic-forever", since=last_lm)
    if auctions is None:
        if verbose:
            print("No new snapshot yet.")
        return False
    listings = parse_listings(auctions, None)
    del auctions  # the raw data is big; free it before the next download (1 GB VM)
    try:
        comms, _ = api.get(f"/data/wow/ruleset/{rs}/auctions/{house}/commodities", "dynamic-forever")
        listings.update(parse_listings(None, comms))
        del comms
    except urllib.error.HTTPError:
        pass
    ts = int(lm or time.time())
    learned = ingest(con, ts, listings)
    meta_set(con, "last_modified", ts)
    meta_set(con, "house", house)
    con.commit()
    if verbose:
        when = dt.datetime.fromtimestamp(ts).strftime("%H:%M")
        if learned is None:
            print(f"Snapshot {when} already stored.")
        else:
            print(f"Snapshot {when}: {len(listings)} listings, learned {learned} sold items.")
    return True


def report(cfg, con, api):
    listings = {r[0]: r[1:] for r in con.execute("SELECT aid,key,unit,qty,tl,com FROM prev")}
    if not listings:
        print("No data yet.")
        return
    snap_ts = con.execute("SELECT max(ts) FROM snaps").fetchone()[0]
    flips, days = rank_flips(con, cfg, listings, snap_ts)
    if api is not None:
        fill_names(con, api, sorted({f["item_id"] for f in flips + NEAR}))
    print(write_outputs(con, cfg, flips, days, snap_ts))


def main():
    cfg = load_config()
    cmd = sys.argv[1] if len(sys.argv) > 1 else "once"
    con = db_open()
    api = Api(cfg)
    if cmd == "houses":
        hs, _ = houses(api, cfg)
        for hid, name in hs:
            print(f"{hid}: {name}")
        return
    if cmd == "sample":
        # debug: save the house list and the shape of the auction data
        hs, idx = houses(api, cfg)
        house = pick_house(api, cfg)
        auc, lm = api.get(f"/data/wow/ruleset/{cfg['ruleset_id']}/auctions/{house}", "dynamic-forever")
        try:
            com, _ = api.get(f"/data/wow/ruleset/{cfg['ruleset_id']}/auctions/{house}/commodities", "dynamic-forever")
        except urllib.error.HTTPError as e:
            com = {"error": e.code}
        def shape(d):
            if not isinstance(d, dict):
                return d
            al = d.get("auctions") or []
            keys, mods, tls = {}, {}, {}
            for x in al:
                for k in x:
                    keys[k] = keys.get(k, 0) + 1
                for k in x.get("item", {}):
                    keys["item." + k] = keys.get("item." + k, 0) + 1
                for m in x.get("item", {}).get("modifiers") or []:
                    mods[m.get("type")] = mods.get(m.get("type"), 0) + 1
                tls[x.get("time_left")] = tls.get(x.get("time_left"), 0) + 1
            return {"top_keys": [k for k in d if k != "auctions"], "count": len(al), "field_counts": keys,
                    "modifier_types": mods, "time_left": tls, "first": al[:15],
                    "with_bonus": [x for x in al if x.get("item", {}).get("bonus_lists")][:10],
                    "with_mods": [x for x in al if x.get("item", {}).get("modifiers")][:10]}
        out = {"houses": hs, "index_raw": idx, "house": house, "last_modified": lm,
               "auctions": shape(auc), "commodities": shape(com)}
        with open(os.path.join(HERE, "sample.json"), "w", encoding="utf-8") as fh:
            json.dump(out, fh, indent=1)
        print("Wrote sample.json")
        return
    if cmd == "report":
        report(cfg, con, api)
        return
    if cmd == "loop":
        print("Tracking (checks every 2 minutes). Leave this window open (minimise it). Ctrl+C to stop.")
        try:
            report(cfg, con, api)  # refresh the list right away with the current rules
        except Exception as e:
            print(f"{dt.datetime.now():%H:%M} error: {e}")
        while True:
            try:
                if pull(cfg, con, api, verbose=True):
                    report(cfg, con, api)
            except Exception as e:  # keep going through network hiccups
                print(f"{dt.datetime.now():%H:%M} error: {e}")
            time.sleep(120)  # check often so a new snapshot is picked up within ~2 minutes
    pull(cfg, con, api)
    report(cfg, con, api)


if __name__ == "__main__":
    main()
