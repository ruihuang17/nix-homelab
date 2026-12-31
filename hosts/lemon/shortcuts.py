"""Update only lemon's Eden entries, before Steam reads its binary KeyValues."""
from pathlib import Path
import os
import tempfile

import vdf


# Stable IDs retain Steam Input layouts, play history and custom artwork.
GAMES = {
    2380859695: ("Eden", None),
    0x9A9860DB: ("Mario Kart 8 Deluxe", "Mario Kart 8 Deluxe/Mario Kart 8 Deluxe [0100152000022000][v0][Base]_merged.nsp"),
    0x9A9860DC: ("Mario Party Superstars", "Mario Party Superstars/Mario Party Superstars [01006FE013472000][US][v0][Base].nsp"),
    0x9A9860DD: ("Snipperclips Plus", "Snipperclips Plus/Snipperclips Plus [01008E20047DC000][JP][v0][Base].nsp"),
    0x9A9860DE: ("Super Mario Party Jamboree", "Super Mario Party Jamboree/Super Mario Party Jamboree [0100965017338000][US][v0][Base].nsp"),
    0x9A9860DF: ("Super Smash Bros. Ultimate", "Super Smash Bros. Ultimate/Super Smash Bros. Ultimate [B+U1769472].nsp"),
    0x9A9860E0: ("Taiko no Tatsujin Drum ‘n’ Fun!", "Taiko no Tatsujin Drum ‘n’ Fun/Taiko no Tatsujin_ Drum ‘n’ Fun! [01002C000B552000][v0][BASE].nsp"),
}


def merge(raw, games):
    data = vdf.binary_loads(raw) if raw else {"shortcuts": {}}
    if raw and vdf.binary_dumps(data) != raw:
        raise ValueError("Cannot round-trip existing Steam data; leaving it untouched")
    entries = data["shortcuts"]
    for uid, (name, rel) in GAMES.items():
        path = games / rel if rel else None
        if path and not path.is_file():
            continue
        appid = uid - 2**32  # python-vdf uses signed int32
        entry = next((e for e in entries.values() if e.get("appid") == appid), None)
        if entry is None:
            entry = dict(
                appid=appid, AppName=name, Exe="", StartDir="",
                icon="dev.eden_emu.eden", ShortcutPath="", LaunchOptions="",
                IsHidden=0, AllowDesktopConfig=1, AllowOverlay=1, OpenVR=0,
                Devkit=0, DevkitGameID="", DevkitOverrideAppID=0, LastPlayTime=0,
                FlatpakAppID="", sortas="", tags={},
            )
            entries[str(max(map(int, entries), default=-1) + 1)] = entry
        elif entry.get("AppName") != name:
            raise ValueError(f"Conflicting Steam shortcut ID for {name}")
        entry.update(
            Exe='"/run/current-system/sw/bin/eden"',
            StartDir="/run/current-system/sw/bin/",
            ShortcutPath="",
            LaunchOptions=f'-g "{path}"' if path else "",
        )
    result = vdf.binary_dumps(data)
    if vdf.binary_loads(result) != data:
        raise ValueError("Invalid Steam shortcut data")
    return result


def steam_running():
    for comm in Path("/proc").glob("[0-9]*/comm"):
        try:
            if comm.stat().st_uid == os.getuid() and comm.read_text().strip() == "steam":
                return True
        except OSError:
            continue
    return False


def main():
    home = Path.home()
    target = home / ".local/share/Steam/userdata/320854638/config/shortcuts.vdf"
    if not target.parent.is_dir() or steam_running():
        return
    raw = target.read_bytes() if target.exists() else b""
    result = merge(raw, home / "games")
    if result == raw:
        return
    with tempfile.TemporaryDirectory(dir=target.parent) as tmp:
        candidate = Path(tmp) / "shortcuts.vdf"
        candidate.write_bytes(result)
        if steam_running() or (target.read_bytes() if target.exists() else b"") != raw:
            return
        if raw:
            backup = Path(tmp) / "backup"
            backup.write_bytes(raw)
            backup.replace(target.with_suffix(".vdf.before-eden"))
        candidate.replace(target)


if __name__ == "__main__":
    main()
