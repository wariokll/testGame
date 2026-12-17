#!/usr/bin/env python3
"""Deterministic, source-only candidate generator for two Canals families."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
FAMILIES = ("two_islands", "relay_triangle")
REFERENCE_SEEDS = (0, 7, 11)
SEED_LIMIT = 24


class CandidateRejected(ValueError):
    """The input or an essential planning bound makes the seed unusable."""


def q(kind, id_, value):
    return {"kind": kind, "id": id_, "value": value}


def edge(id_, label, a, b, capacity):
    return dict(id=id_, label=label, a=a, b=b, capacity=capacity, open=True)


def node(id_, label, supply=0, demand=0, priority=0, reserve=0):
    return dict(id=id_, label=label, supply=supply, demand=demand,
                priority=priority, buffer_capacity=reserve)


def timeline(turn, kind, id_, value):
    return dict(turn=turn, **q(kind, id_, value))


def win_at(node_, turn, required):
    return dict(kind="served_at", node=node_, turn=turn, min=required)


def reserve(id_):
    return q("buffer", id_, "charge")


def release(id_):
    return q("buffer", id_, "discharge")


def shift_priority(id_, value):
    return q("priority", id_, value)


def _two_islands(u, peak, alternate, c):
    first, last = ("cold", "radio") if alternate else ("radio", "cold")
    service = {"cold": "Холодильник", "radio": "Связь"}
    spec = {
        "title": "Каналы · Два берега",
        "briefing": (
            f"Перемычка на {c} ед. отключится в сменах 2 и 4. "
            f"На Севере и Юге есть накопители на {u} ед. "
            f"Окна: насос — {peak} в смену 1; {service[first]} — {u} в смену 2; "
            f"в смену 3 обе южные службы — по {u}; "
            f"в смену 4 {service[last]} и затвор — по {u}. Лимит потерь: {3*u}."
        ),
        "positions": dict(north=[.27,.50], pump=[.02,.91], gate=[.02,.10],
                          south=[.73,.50], radio=[.98,.10], cold=[.98,.91]),
        "nodes": [node("north","Север",supply=peak+u,reserve=u),
                  node("south","Юг",reserve=u), node("pump","Насос",demand=peak,priority=2),
                  node("gate","Затвор",priority=1), node("radio","Связь",priority=1),
                  node("cold","Холодильник",priority=2)],
        "links": [edge("tie","Перемычка","north","south",c),
                  edge("pump_feed","Линия насоса","north","pump",peak),
                  edge("gate_feed","Линия затвора","north","gate",u),
                  edge("radio_feed","Линия связи","south","radio",u),
                  edge("cold_feed","Линия холодильника","south","cold",u)],
        "timeline": [timeline(2,"capacity","tie",0), timeline(2,"supply","north",0),
                     timeline(2,"demand","pump",0), timeline(2,"demand","radio",u),
                     timeline(2,"demand","cold",u), timeline(3,"capacity","tie",c),
                     timeline(3,"supply","south",3*u), timeline(4,"capacity","tie",0),
                     timeline(4,"supply","south",u), timeline(4,"demand","pump",u),
                     timeline(4,"demand","gate",u)],
        "objectives": [win_at("pump",1,peak), win_at(first,2,u),
                       win_at("cold",3,u), win_at("radio",3,u),
                       win_at(last,4,u), win_at("gate",4,u),
                       {"kind":"unserved_total","max":3*u}],
    }
    second = [release("south")] + ([] if alternate else [shift_priority("radio",3)])
    retune = shift_priority("radio",3 if alternate else 1)
    final = [release("north"),shift_priority("gate",3)]
    good = [[reserve("south")],second,[reserve("north"),retune],final]
    hold = [[reserve("south")],second,[reserve("north")],final]
    nearest = [[reserve("north")],second,[reserve("north"),retune],final]
    return spec, [
        ("window_aware",good,None,{"tie":[u,0,-u,0]},3*u),
        ("keep_first_priority",hold,(last,4),{"tie":[u,0,-u,0]},3*u),
        ("store_nearest",nearest,(first,2),None,None),
    ]


def _relay_triangle(u, peak, alternate, c):
    first, last = ("pump", "radio") if alternate else ("radio", "pump")
    service = {"pump": "Насос", "radio": "Связь"}
    spec = {
        "title": "Каналы · Три створки",
        "briefing": (
            f"Три станции с запасом на {u} ед. В смену 1 Верхняя связана с Западом "
            "только через Восток; в смену 2 Запад изолирован, в смену 3 — Восток. "
            "В финале все три работают раздельно. "
            f"Окна: маяк — {peak} в смену 1; затвор и насос — по {u} в смену 2; "
            f"затвор и {service[first].lower()} — по {u} в смену 3; "
            f"маяк и {service[last].lower()} — по {u} в смену 4. Лимит потерь: {2*u}."
        ),
        "positions": dict(head=[.48,.31], beacon=[.48,.02], east=[.78,.61], west=[.16,.61],
                          gate=[.02,.90], pump=[.76,.94], radio=[.98,.33]),
        "nodes": [node("head","Верхняя",supply=peak+u,reserve=u),
                  node("beacon","Маяк",demand=peak), node("east","Восток",reserve=u),
                  node("west","Запад",reserve=u), node("gate","Затвор",priority=1),
                  node("pump","Насос",priority=2), node("radio","Связь",priority=1)],
        "links": [edge("head_east","Верхняя — Восток","head","east",c),
                  edge("east_west","Восток — Запад","east","west",c),
                  edge("west_head","Запад — Верхняя","west","head",0),
                  edge("beacon_feed","Линия маяка","head","beacon",max(peak,u)),
                  edge("gate_feed","Линия затвора","west","gate",u),
                  edge("pump_feed","Линия насоса","east","pump",u),
                  edge("radio_feed","Линия связи","east","radio",u)],
        "timeline": [timeline(2,"capacity","east_west",0), timeline(2,"supply","head",0),
                     timeline(2,"supply","east",2*u), timeline(2,"demand","beacon",0),
                     timeline(2,"demand","gate",u), timeline(2,"demand","pump",u),
                     timeline(3,"capacity","head_east",0), timeline(3,"capacity","west_head",c),
                     timeline(3,"supply","west",2*u), timeline(3,"supply","east",0),
                     timeline(3,"demand","radio",u), timeline(4,"capacity","west_head",0),
                     timeline(4,"supply","west",0), timeline(4,"supply","east",u),
                     timeline(4,"demand","gate",0), timeline(4,"demand","beacon",u)],
        "objectives": [win_at("beacon",1,peak), win_at("gate",2,u), win_at("pump",2,u),
                       win_at("gate",3,u), win_at(first,3,u), win_at("beacon",4,u),
                       win_at(last,4,u),{"kind":"unserved_total","max":2*u}],
    }
    preempt = [] if alternate else [shift_priority("radio",3)]
    third = [release("east"),reserve("head")]
    second = [release("west"),reserve("east")]
    retune = shift_priority("radio",3 if alternate else 1)
    good = [[reserve("west"),*preempt],second,third,[release("head"),retune]]
    hold = [[reserve("west"),*preempt],second,third,[release("head")]]
    nearest = [[reserve("east"),*preempt],second,third,[release("head"),retune]]
    flows = {"head_east":[u,0,0,0],"east_west":[u,0,0,0],"west_head":[0,0,u,0]}
    return spec, [
        ("window_aware",good,None,flows,2*u),
        ("keep_first_priority",hold,(last,4),flows,2*u),
        ("store_nearest",nearest,("gate",2),None,None),
    ]


def generate(family, seed):
    if family not in FAMILIES:
        raise CandidateRejected("unknown family")
    if type(seed) is not int or not 0 <= seed < SEED_LIMIT:
        raise CandidateRejected(f"seed must be an integer in [0,{SEED_LIMIT-1}]")
    u = 1 + seed % 3
    peak = 2 + (seed // 3) % 2
    alternate = bool((seed // 6) % 2)
    c = u - seed // 12
    if c < u:
        # Every route carrying the first reserve crosses a cut of this
        # capacity; the receiving island has no initial reserve or supply.
        # Its deadline arrives before any other delivery is physically possible.
        raise CandidateRejected(f"first reserve needs {u} across a cut of {c}")
    builder = _two_islands if family == "two_islands" else _relay_triangle
    spec, evidence = builder(u,peak,alternate,c)
    spec.update(schema_version=1,id=f"canals_{family}_{seed:02}",seed=seed,horizon=4)
    if any(len(step) > 2 for _, plan, _, _, _ in evidence for step in plan):
        raise CandidateRejected("witness uses more than two commands in a shift")
    if any(not steps for steps in evidence[0][1]):
        raise CandidateRejected("witness has a dead shift")
    return spec,evidence


def canonical(obj):
    return (json.dumps(obj,ensure_ascii=False,allow_nan=False,sort_keys=True,separators=(",",":"))+"\n").encode()


def verify(godot):
    matrix = []
    rejected = 0
    for family in FAMILIES:
        choices = set()
        for seed in range(SEED_LIMIT):
            try:
                spec, evidence = generate(family,seed)
            except CandidateRejected:
                if seed < 12:
                    raise
                rejected += 1
                continue
            if seed >= 12 or canonical(spec) != canonical(generate(family,seed)[0]):
                raise RuntimeError(f"invalid or nondeterministic seed: {family}/{seed}")
            if seed in REFERENCE_SEEDS:
                choices.add((tuple((o.get("turn"),o.get("node"),o.get("min")) for o in spec["objectives"]),
                             tuple((l["capacity"],l["a"],l["b"]) for l in spec["links"])))
            matrix.append({"spec":spec,"plans":evidence,"family":family,
                           "reference":seed in REFERENCE_SEEDS})
        if len(choices) != len(REFERENCE_SEEDS):
            raise RuntimeError(f"reference seeds do not vary orders and capacity in {family}")
    with tempfile.TemporaryDirectory(prefix="contour-canals-generator-") as tmp:
        tmp = Path(tmp)
        f = tmp / "evidence.json"
        f.write_bytes(canonical(matrix))
        env = os.environ.copy()
        for folder in ("DATA","CONFIG","CACHE"):
            p = tmp / folder.lower()
            p.mkdir()
            env[f"XDG_{folder}_HOME"] = str(p)
        (tmp/"cache"/"fontconfig").mkdir()
        done = subprocess.run([godot,"--headless","--path",str(ROOT/"game"),
                               "--script",str(ROOT/"tests"/"canals_generated.gd"),"--",str(f)],
                              env=env,timeout=90,check=False)
        if done.returncode:
            return done.returncode
    print(f"Generated Canals: {len(matrix)} accepted and {rejected} capacity-impossible seeds; {len(FAMILIES)*len(REFERENCE_SEEDS)} fixed references")
    return 0


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_subparsers(dest="mode",required=True)
    export = mode.add_parser("map",help="emit one Grid v1 candidate; no solutions")
    export.add_argument("--family",choices=FAMILIES,required=True)
    export.add_argument("--seed",type=int,required=True)
    checked = mode.add_parser("verify",help="run the full finite domain and replay on Godot")
    checked.add_argument("--godot",default=os.getenv("GODOT_BIN","godot"))
    args = parser.parse_args()
    if args.mode == "verify":
        return verify(args.godot)
    try:
        spec,_ = generate(args.family,args.seed)
    except CandidateRejected as exc:
        parser.error(str(exc))
    import sys
    sys.stdout.buffer.write(canonical(spec))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
