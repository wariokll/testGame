"""Audit the unencrypted standalone PCKs emitted by pinned Godot 4.8."""
import pathlib
import struct
import sys

DATA_COUNTS = {"scenarios": 6, "campaign": 5, "depot_relief": 4, "canals_trial": 2, "canals_relay_trial": 2, "canals_outage_trial": 3}

def verify(pck, data_root):
    data = pck.read_bytes()
    magic, version, major, minor, _, flags, base, i = struct.unpack_from("<4s5I2Q", data)
    if magic != b"GDPC" or version not in (3, 4) or (major, minor) != (4, 8) or flags & 1:
        raise ValueError(f"{pck}: unsupported pack header")
    (count,) = struct.unpack_from("<I", data, i)
    i += 4
    expected = {}
    prefixes = tuple(f"data/{group}/" for group in DATA_COUNTS)
    for group, total in DATA_COUNTS.items():
        paths = sorted((data_root / group).glob("*.json"))
        if len(paths) != total:
            raise ValueError(f"Expected {total} source JSON files in {group}, got {len(paths)}")
        expected.update({f"data/{group}/{p.name}": p.read_bytes() for p in paths})
    manifests = {
        "data/campaign/depot.json", "data/depot_relief/manifest.json",
        "data/canals_trial/manifest.json", "data/canals_relay_trial/manifest.json",
        "data/canals_outage_trial/manifest.json",
    }
    if not manifests <= set(expected):
        raise ValueError(f"Missing source campaign manifests: {sorted(manifests - set(expected))}")
    found = set()
    for _ in range(count):
        (n,) = struct.unpack_from("<I", data, i)
        i += 4
        name = data[i:i+n].rstrip(b"\0").decode("utf8").removeprefix("res://")
        i += n
        off, size, _, entry_flags = struct.unpack_from("<2Q16sI", data, i)
        i += 36
        if any(s in name.casefold() for s in ("smoke", "replay")) or name.startswith("tests/"):
            raise ValueError(f"Unexpected test resource: {name}")
        if name.startswith(prefixes) and name.endswith(".json"):
            start = base + off
            if (name in found or name not in expected or entry_flags
                    or start + size > len(data) or data[start:start+size] != expected[name]):
                raise ValueError(f"Unexpected, duplicate or changed content in {pck}: {name}")
            found.add(name)
    if set(expected) != found:
        raise ValueError(f"Data missing from {pck}: {sorted(set(expected)-found)}")
    print(f"{pck.name}: {count} entries; 6 byte-identical diagnostic, 5 Depot, 4 Relief, 2 Canals, 2 Three Gates and 3 Outage JSONs; no smoke/replay files")

if __name__ == "__main__":
    verify(pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2]))
