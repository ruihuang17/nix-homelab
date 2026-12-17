#!/usr/bin/env python3
"""Japan trip cash-fare watch (Google Flights via SerpApi).

Usage: fare-watch.py economy|business

Round trips YYZ -> HND/NRT, out May 11-14, back May 24 (Paige is on AC2 that
day). Round trips price far below two one-ways on Air Canada (C$1,928 vs
C$972 + C$1,525 on 2026-12-16), so only round trips are tracked. Up to one
stop, any airline. Business results can be mixed cabin (e.g. a short
connection in economy); those are flagged. Itineraries connecting in the US
are excluded. 4 searches per run.

Prints one JSON object and, when a tracked price moves by DROP_ABS or
DROP_PCT, posts to the homelab-alerts Matrix room and to a Discord DM from
the Hermes bot. History is kept in STATE.
"""
import json
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

KEY_FILE = "/run/agenix/serpapi-key"
STATE = "/var/lib/opencode/fare-watch/state.json"
DROP_ABS = 75
DROP_PCT = 0.05

OUT_DATES = ["2027-05-11", "2027-05-12", "2027-05-13", "2027-05-14"]
# No connections through the US. SerpApi doesn't report a layover's country,
# so US layovers are dropped after the search using the IATA codes of US
# (and US-territory) airports with scheduled service, from OurAirports.
US_AIRPORTS = set(
    open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "fare-watch-us-airports.txt")).read().split()
)
RETURN_DATE = "2027-05-24"
CABINS = {"economy": "1", "business": "3"}

# homelab-alerts room; the alertbot user is already a member.
MATRIX_ROOM = "!k9Y9GnXSOfor4J0h6PqDJWBfSyCw889EYbcbbXyUAVs"
MATRIX_TOKEN_FILE = "/run/agenix/matrix_alertbot_token"
# Hermes ("Hermit") bot DM with takekoi.
DISCORD_TOKEN_FILE = "/run/agenix/hermes-discord"
DISCORD_DM_CHANNEL = "1566488785955594340"


def search(key, cabin, out_date):
    q = {
        "engine": "google_flights",
        "departure_id": "YYZ",
        "arrival_id": "HND,NRT",
        "outbound_date": out_date,
        "return_date": RETURN_DATE,
        "type": "1",  # round trip
        "travel_class": CABINS[cabin],
        "stops": "2",  # 1 stop or fewer
        "currency": "CAD",
        "hl": "en",
        "gl": "ca",
        "api_key": key,
    }
    url = "https://serpapi.com/search?" + urllib.parse.urlencode(q)
    with urllib.request.urlopen(url, timeout=120) as r:
        return json.load(r)


def options(d):
    """Outbound options; each price is the round-trip total."""
    out = []
    for grp in ("best_flights", "other_flights"):
        for it in d.get(grp, []):
            p, fl = it.get("price"), it.get("flights", [])
            if p is None or not fl:
                continue
            stops = {l.get("id") for l in it.get("layovers", [])}
            if stops & US_AIRPORTS:
                continue
            classes = {f.get("travel_class", "") for f in fl}
            out.append({
                "price": p,
                "flight": " / ".join(f.get("flight_number", "?") for f in fl),
                "via": ",".join(l.get("id", "?") for l in it.get("layovers", [])) or "nonstop",
                "to": fl[-1]["arrival_airport"].get("id"),
                "mixed": len(classes) > 1,
            })
    return sorted(out, key=lambda o: o["price"])


def read_env(path, name):
    try:
        for line in open(path):
            if line.startswith(name + "="):
                return line.split("=", 1)[1].strip()
    except OSError:
        pass
    return None


def post(url, auth, payload, method="POST"):
    req = urllib.request.Request(
        url,
        data=json.dumps(payload).encode(),
        method=method,
        headers={
            "Authorization": auth,
            "Content-Type": "application/json",
            "User-Agent": "DiscordBot (https://estrogenuinely.ca, 1.0)",
        },
    )
    urllib.request.urlopen(req, timeout=15).read()


def notify(report):
    lines = [f"✈️ Japan trip fare watch: {report['cabin']} round trip, back May 24, up to 1 stop"]
    for c in report["changes"]:
        arrow = "⬇️" if c["delta"] < 0 else "⬆️"
        mixed = " (mixed cabin)" if c.get("mixed") else ""
        lines.append(f"{arrow} Out {c['date']} [{c['kind']}] {c['flight']} via {c['via']}→{c['to']}{mixed}: "
                     f"${c['prev']} → ${c['price']} CAD ({c['delta']:+})")
    for e in report["errors"]:
        lines.append(f"⚠️ {e}")
    text = "\n".join(lines)

    mtok = read_env(MATRIX_TOKEN_FILE, "MATRIX_ACCESS_TOKEN")
    if mtok:
        txn = f"farewatch-{int(time.time() * 1000)}"
        url = f"http://127.0.0.1:8008/_matrix/client/v3/rooms/{urllib.parse.quote(MATRIX_ROOM)}/send/m.room.message/{txn}"
        try:
            post(url, f"Bearer {mtok}", {"msgtype": "m.text", "body": text}, method="PUT")
        except urllib.error.URLError as e:
            print(f"matrix notify failed: {e}", file=sys.stderr)

    dtok = read_env(DISCORD_TOKEN_FILE, "DISCORD_BOT_TOKEN")
    if dtok:
        url = f"https://discord.com/api/v10/channels/{DISCORD_DM_CHANNEL}/messages"
        try:
            post(url, f"Bot {dtok}", {"content": text[:1900]})
        except urllib.error.URLError as e:
            print(f"discord notify failed: {e}", file=sys.stderr)


# Booked 2026-12-16, ref CESQJS: Comfort, AC109+AC23 YYZ-YVR-KIX May 14,
# AC2 HND-YYZ May 24, C$2,398.62 total. Google Flights shows the cheapest
# fare (Standard/Basic) for the same flights, C$1,998 at booking time. A drop
# below that baseline means Comfort has likely dropped too: rebook check.
BOOKED_BASELINE = 1998
BOOKED_FLIGHT = "AC 109 / AC 23"


def search_booked(key):
    mc = json.dumps([
        {"departure_id": "YYZ", "arrival_id": "KIX", "date": "2027-05-14"},
        {"departure_id": "HND", "arrival_id": "YYZ", "date": RETURN_DATE},
    ])
    q = {
        "engine": "google_flights", "type": "3", "multi_city_json": mc,
        "travel_class": "1", "stops": "2", "include_airlines": "AC",
        "currency": "CAD", "hl": "en", "gl": "ca", "api_key": key,
    }
    with urllib.request.urlopen("https://serpapi.com/search?" + urllib.parse.urlencode(q), timeout=120) as r:
        return json.load(r)


def booked():
    """Track the booked itinerary only (1 search). Alerts on any drop vs the
    booking-time baseline, then on further moves vs the last seen price."""
    key = open(KEY_FILE).read().strip()
    os.makedirs(os.path.dirname(STATE), exist_ok=True)
    try:
        state = json.load(open(STATE))
    except (FileNotFoundError, json.JSONDecodeError):
        state = {}
    sid = "booked:CESQJS"
    errors, changes = [], []
    try:
        opts = options(search_booked(key))
        best = next((o for o in opts if o["flight"] == BOOKED_FLIGHT), None)
    except (urllib.error.URLError, TimeoutError, KeyError, ValueError) as e:
        best, errors = None, [f"booked: {e}"]
    prev = state.get(sid, {}).get("price", BOOKED_BASELINE)
    row = {"date": "2027-05-14", "kind": "booked CESQJS", "prev": prev, **(best or {"price": None})}
    if best:
        p = best["price"]
        if abs(p - prev) >= DROP_ABS or abs(p - prev) >= prev * DROP_PCT:
            changes.append({**row, "delta": p - prev})
        state[sid] = {"price": p, "low": min(p, state.get(sid, {}).get("low", p)), "seen": int(time.time())}
        tmp = STATE + ".tmp"
        with open(tmp, "w") as f:
            json.dump(state, f, indent=1)
        os.replace(tmp, STATE)
    elif not errors:
        errors.append("booked itinerary AC109/AC23 + AC2 not found in results")
    report = {"cabin": "booked trip (economy)", "results": [row], "changes": changes, "errors": errors}
    print(json.dumps(report))
    if changes or errors:
        notify(report)


def main():
    cabin = sys.argv[1] if len(sys.argv) > 1 else "economy"
    if cabin == "booked":
        return booked()
    if cabin not in CABINS:
        sys.exit(f"unknown cabin {cabin!r}; use economy or business")
    key = open(KEY_FILE).read().strip()
    os.makedirs(os.path.dirname(STATE), exist_ok=True)
    try:
        state = json.load(open(STATE))
    except (FileNotFoundError, json.JSONDecodeError):
        state = {}

    results, changes, errors = [], [], []
    for date in OUT_DATES:
        try:
            opts = options(search(key, cabin, date))
        except (urllib.error.URLError, TimeoutError, KeyError, ValueError) as e:
            errors.append(f"{cabin} {date}: {e}")
            continue
        # Track the cheapest overall and the cheapest Air Canada itinerary,
        # since only an AC round trip can return on AC2 with Paige.
        picks = {"cheapest": opts[0] if opts else None,
                 "AC": next((o for o in opts if o["flight"].startswith("AC")), None)}
        for kind, best in picks.items():
            sid = f"{cabin}:{kind}:{date}:{RETURN_DATE}"
            prev = state.get(sid, {}).get("price")
            row = {"date": date, "kind": kind, "prev": prev, **(best or {"price": None})}
            results.append(row)
            if not best:
                continue
            p = best["price"]
            if prev is not None and (abs(p - prev) >= DROP_ABS or abs(p - prev) >= prev * DROP_PCT):
                changes.append({**row, "delta": p - prev})
            low = min(p, state.get(sid, {}).get("low", p))
            state[sid] = {"price": p, "low": low, "seen": int(time.time()), "flight": best["flight"]}

    tmp = STATE + ".tmp"
    with open(tmp, "w") as f:
        json.dump(state, f, indent=1)
    os.replace(tmp, STATE)
    report = {"cabin": cabin, "results": results, "changes": changes, "errors": errors}
    print(json.dumps(report))
    if changes or errors:
        notify(report)


if __name__ == "__main__":
    main()
