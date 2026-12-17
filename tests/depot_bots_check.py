"""Audit two independently produced reports (including actual campaign reachability)."""
import argparse
from collections import Counter
import copy
import hashlib
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DATA = ROOT / "game/data"
SUITES = {"depot": ["campaign/depot.json"],
          "depot-relief": ["campaign/depot.json", "depot_relief/manifest.json"]}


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
    suite = first["suite"]
    need(suite in SUITES and first["schema"] == 2, "wrong reporting suite")
    chapter_rows = []
    location = {}
    manifest_hashes = {}
    for rel in SUITES[suite]:
        path = DATA / rel
        manifest = json.loads(path.read_text(encoding="utf-8"))
        chapter_rows.append((manifest["id"], manifest["scenarios"]))
        manifest_hashes[manifest["id"]] = digest(path)
        location.update({i:path.parent / (i + ".json") for i in manifest["scenarios"]})
    ids = list(location)
    hashes = {i:digest(p) for i,p in location.items()}
    enabled = {"novice","intermediate","expert"} | ({"novice_pair"} if suite == "depot-relief" else set())
    need(first["human_active_seconds"] is None and first["human_time_calibration"] == "not_measured", "false human time")
    need(first["policy_sha256"] == digest(ROOT/"tests/depot_bots.gd"), "policy fingerprint mismatch")
    need(first["engine_scripts_sha256"] == {f:digest(ROOT/f) for f in
        ("game/core/grid_sim.gd","game/core/mission_eval.gd","game/ui/dispatch.gd")}, "engine fingerprint")
    seeds = [trial["seed"] for trial in first["trials"]]
    need(bool(seeds) and len(seeds) == len(set(seeds)), "empty/duplicate seeds")
    for run in (first,second):
        need(len(run["process_wall_seconds"]) == len(run["process_cpu_seconds"]) == len(seeds), "timings misaligned")
    for trial in first["trials"]:
        need(trial["schema"] == 2 and trial["suite"] == suite and trial["human_active_seconds"] is None and
             trial["missions"] == hashes and trial["manifest_sha256"] == manifest_hashes, "content fingerprint/time mismatch")
        need(set(trial["profiles"]) == enabled, "missing or extra profile")
        for profile,result in trial["profiles"].items():
            reach = True
            cleared = 0
            need([m["mission"] for m in result["missions"]] == ids, "manifest order")
            progress = []
            at = 0
            for chapter, sequence in chapter_rows:
                opened = reach
                chapter_cleared = diagnostic_attempts = 0
                for mission in result["missions"][at:at+len(sequence)]:
                    need(mission["chapter"] == chapter, "wrong chapter")
                    spec = json.loads(location[mission["mission"]].read_text(encoding="utf-8"))
                    attempts = mission["attempts"]
                    need(mission["reachable_on_route"] == reach, "blocked contract counted")
                    need(1 <= len(attempts) <= 2, "retry cap")
                    for k, attempt in enumerate(attempts):
                        need(attempt["seed"] == trial["seed"]+1009*at+65537*k, "attempt seed")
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
                            need(("repair_pair" in row) == (profile == "novice_pair"), "pair disclosure")
                            repair = row.get("repair_pair", {})
                            if repair:
                                pair = repair["candidate"]
                                need(repair["cause"] in {"switch","outage","capacity","supply"} and
                                     repair["node"] in node_ids and repair["demand"] > repair["served"] >= 0,
                                     "pair without observed shortage")
                                need(len(pair) == 2 and (pair[0]["kind"],pair[0]["id"]) !=
                                     (pair[1]["kind"],pair[1]["id"]), "unsupported comparison")
                            if profile == "novice_pair" and len(row["commands"]) == 2:
                                need(row["commands"] == repair.get("candidate"), "undisclosed committed pair")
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
                    chapter_cleared += int(won and reach)
                    if not reach:
                        diagnostic_attempts += len(attempts)
                    reach = reach and won
                    at += 1
                cleared += chapter_cleared
                progress.append({"id":chapter,"opened":opened,"completed":reach,
                                 "cleared_prefix":chapter_cleared,"diagnostic_attempts":diagnostic_attempts})
            need(progress == result["chapters"], "chapter milestone/gate")
            need((cleared,reach) == (result["cleared_prefix"],result["campaign_won"]), "campaign milestone")
            if profile == "expert":
                need(reach, "expert did not solve this Depot seed; inspect fixture/policy before rebasing")
    return len(seeds), len(enabled)


def compare_control(new, old):
    """Demand exact policy+ledger compatibility over the shared chapter."""
    need(new["suite"] == "depot-relief" and old["suite"] == "depot", "wrong control suite")
    need(new["engine_scripts_sha256"] == old["engine_scripts_sha256"], "control rule drift")
    need(len(new["trials"]) == len(old["trials"]), "control count differs")
    for extended, control in zip(new["trials"],old["trials"]):
        need(extended["seed"] == control["seed"], "control seed differs")
        for profile in control["profiles"]:
            prior = control["profiles"][profile]
            current = extended["profiles"][profile]
            need(current["missions"][:len(prior["missions"])] == prior["missions"] and
                 current["chapters"][0] == prior["chapters"][0], "legacy chapter behavior differs")


def negative_checks(reference):
    def rejects(needle, mutate, replay=True):
        altered = copy.deepcopy(reference)
        mutate(altered)
        try:
            validate(altered, altered if replay else reference)
        except ValueError as exc:
            need(needle in str(exc), f"expected {needle!r}, got {exc!r}")
            return
        raise ValueError(f"undetected forged report: {needle}")

    rejects("seed replay mismatch",lambda r:r["trials"][0].update(seed=919991), replay=False)
    rejects("false human time",lambda r:r.update(human_active_seconds=3600))
    rejects("content fingerprint/time mismatch",lambda r:r["trials"][0]["missions"].clear())
    rejects("manifest order",lambda r:r["trials"][0]["profiles"]["expert"]["missions"].reverse())
    rejects("wrong scored result",lambda r:r["trials"][0]["profiles"]["expert"]["missions"][0]["attempts"][0]["outcome"].update(status="lost"))
    if reference["suite"] != "depot-relief":
        return 5
    blocked_trial = next((i for i,t in enumerate(reference["trials"])
                          if not t["profiles"]["novice"]["chapters"][1]["opened"]), None)
    need(blocked_trial is not None, "negative fixture needs a blocked novice")
    rejects("chapter milestone/gate",lambda r:r["trials"][blocked_trial]["profiles"]["novice"]["chapters"][1].update(opened=True))
    rejects("blocked contract counted",lambda r:next(m for m in r["trials"][blocked_trial]["profiles"]["novice"]["missions"]
            if m["chapter"]=="depot_relief_v1").update(reachable_on_route=True))
    def first_pair(payload):
        return next(t["repair_pair"] for trial in payload["trials"]
                    for mission in trial["profiles"]["novice_pair"]["missions"]
                    for attempt in mission["attempts"] for t in attempt["trace"] if t["repair_pair"])
    rejects("pair without observed shortage",lambda r:first_pair(r).update(cause="unexplained"))
    rejects("unsupported comparison",lambda r:first_pair(r).update(candidate=[]))
    return 9


def read(path):
    return json.loads(path.read_text(encoding="utf-8"))


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("first",type=Path)
    cli.add_argument("second",type=Path)
    cli.add_argument("--control",type=Path,help="separate four-contract report for cross-suite regression")
    cli.add_argument("--negative",action="store_true",help="also reject forged reports")
    args = cli.parse_args()
    first, second = read(args.first), read(args.second)
    seeds, roles = validate(first, second)
    print(f"PASS {first['suite']}: {seeds} seeds, {roles} policies; deterministic traces, outcome ledger, retry and route checks")
    if args.control:
        control = read(args.control)
        validate(control,control)
        compare_control(first,control)
        print("PASS: original control policies and their first-chapter telemetry match exactly")
    if args.negative:
        print(f"PASS: {negative_checks(first)} negative forgeries rejected for the intended reason")
