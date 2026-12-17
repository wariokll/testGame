"""Audit the unencrypted standalone PCKs emitted by pinned Godot 4.8."""
import pathlib
import struct
import sys

def verify(pck, scenarios):
    data = pck.read_bytes()
    magic, version, major, minor, _, flags, base, i = struct.unpack_from("<4s5I2Q", data)
    if magic != b"GDPC" or version not in (3, 4) or (major, minor) != (4, 8) or flags & 1:
        raise ValueError(f"{pck}: unsupported pack header")
    (count,) = struct.unpack_from("<I", data, i)
    i += 4
    expected = {p.name: p.read_bytes() for p in scenarios.glob("*.json")}
    if not expected:
        raise ValueError("No source scenarios")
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
        if name.startswith("data/scenarios/") and name.endswith(".json"):
            key = name.removeprefix("data/scenarios/")
            if key in found or key not in expected or entry_flags or data[base+off:base+off+size] != expected[key]:
                raise ValueError(f"Unexpected, duplicate or changed scenario in {pck}: {key}")
            found.add(key)
    if set(expected) != found:
        raise ValueError(f"Scenarios missing from {pck}: {sorted(set(expected)-found)}")
    print(f"{pck.name}: {count} entries; {len(found)} byte-identical scenario JSONs; no smoke/replay files")

if __name__ == "__main__":
    verify(pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2]))
