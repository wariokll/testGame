"""Audit two independently produced reports (including actual campaign reachability)."""
from collections import Counter
import hashlib
import json
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[1]
DATA = ROOT / "game/data/campaign"


def need(ok, what):
    if not ok:
        raise ValueError(what)


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def validate(first, second):
    # Only performance is nondeterministic; retain seeds/outcomes, command-by-
    # command ledger, versions and hashes in the reproducibility comparison.
    timing = {"process_cpu_seconds", "process_wall_seconds"}
    need({k:v for k,v in first.items() if k not in timing} ==
         {k:v for k,v in second.items() if k not in timing}, "seed replay mismatch")
    manifest = json.loads((DATA / "depot.json").read_text())
    ids = manifest["scenarios"]
    hashes = {i:digest(DATA / f"{i}.json") for i in ids}
    need(first["human_active_seconds"] is None and first["human_time_calibration"] == "not_measured", "false human time")
    need(first["policy_sha256"] == digest(ROOT/"tests/depot_bots.gd"), "policy fingerprint mismatch")
    need(first["engine_scripts_sha256"] == {f:digest(ROOT/f) for f in
        ("game/core/grid_sim.gd","game/core/mission_eval.gd","game/ui/dispatch.gd")}, "engine fingerprint")
    seeds = [trial["seed"] for trial in first["trials"]]
    need(bool(seeds) and len(seeds) == len(set(seeds)), "empty/duplicate seeds")
    for run in (first,second):
        need(len(run["process_wall_seconds"]) == len(run["process_cpu_seconds"]) == len(seeds), "timings misaligned")
    for trial in first["trials"]:
        need(trial["human_active_seconds"] is None and trial["missions"] == hashes and
             trial["manifest_sha256"] == digest(DATA/"depot.json"), "content fingerprint/time mismatch")
        need(set(trial["profiles"]) == {"novice","intermediate","expert"}, "missing profile")
        for profile,result in trial["profiles"].items():
            reach = True
            cleared = 0
            need([m["mission"] for m in result["missions"]] == ids, "manifest order")
            for idx, mission in enumerate(result["missions"]):
                spec = json.loads((DATA/(mission["mission"]+".json")).read_text())
                attempts = mission["attempts"]
                need(mission["reachable_on_route"] == reach, "blocked contract counted")
                need(1 <= len(attempts) <= 2, "retry cap")
                for k, attempt in enumerate(attempts):
                    need(attempt["seed"] == trial["seed"]+1009*idx+65537*k, "attempt seed")
                    trace = attempt["trace"]
                    need(attempt["turns"] == len(trace) == spec["horizon"], "turn horizon")
                    cost = Counter()
                    demand = served = 0
                    goals_ok = True
                    totals = Counter()
                    node_ids = {n["id"] for n in spec["nodes"]}
                    for turn, row in enumerate(trace,1):
                        need(turn == row["turn"] and set(row["supply"]) == node_ids, "missing turn or node")
                        need(len(row["commands"]) <= (1 if profile == "novice" else 2), "action budget")
                        need(len(row["state_digest"]) == 64, "missing state digest")
                        cost.update(cmd["kind"] for cmd in row["commands"])
                        d = sum(n["demand"] for n in row["supply"].values())
                        s = sum(n["served"] for n in row["supply"].values())
                        need(0 <= s <= d and d-s == row["unserved"], "energy ledger")
                        demand += d
                        served += s
                        totals.update({node:data["served"] for node,data in row["supply"].items()})
                    # Score the exported observations independently of the bot's evaluator.
                    for goal in spec["objectives"]:
                        if goal["kind"] == "served_at":
                            goals_ok &= trace[goal["turn"]-1]["supply"][goal["node"]]["served"] >= goal["min"]
                        elif goal["kind"] == "served_total":
                            goals_ok &= totals[goal["node"]] >= goal["min"]
                        elif goal["kind"] == "unserved_total":
                            goals_ok &= demand-served <= goal["max"]
                        else:
                            raise ValueError("unscored objective")
                    need(attempt["outcome"]["status"] == ("won" if goals_ok else "lost"), "wrong scored result")
                    need(attempt["actions"] == sum(cost.values()) and dict(cost) == attempt["mechanics"], "action ledger")
                    need((demand,served) == (attempt["demand"],attempt["served"]), "supply totals")
                    need(attempt["previews"] > 0 and not(goals_ok and k != len(attempts)-1), "retry after win")
                won = attempts[-1]["outcome"]["status"] == "won"
                need(won or len(attempts) == 2, "omitted failed retry")
                cleared += int(won and reach)
                reach = reach and won
            need((cleared,reach) == (result["cleared_prefix"],result["campaign_won"]), "campaign milestone")
            if profile == "expert":
                need(reach, "expert did not solve this Depot seed; inspect fixture/policy before rebasing")
    print(f"PASS: {len(seeds)} seeds, three policies; deterministic traces, outcome ledger, retry and route checks")


if __name__ == "__main__":
    if len(sys.argv) != 3:
        raise SystemExit("usage: depot_bots_check.py first.json second.json")
    validate(*(json.loads(Path(p).read_text(encoding="utf-8")) for p in sys.argv[1:]))
