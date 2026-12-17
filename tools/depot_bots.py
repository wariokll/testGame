#!/usr/bin/env python3
"""Run the real Godot reducer in a fresh headless process once per seed."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile
import time

try:
    import resource  # POSIX only, no false zero on Windows.
except ImportError:
    resource = None


def child_cpu():
    if resource is None:
        return None
    usage = resource.getrusage(resource.RUSAGE_CHILDREN)
    return usage.ru_utime + usage.ru_stime


ROOT = Path(__file__).resolve().parents[1]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--seeds", nargs="+", type=int, default=[17, 83, 211])
    parser.add_argument("--suite", choices=["depot", "depot-relief", "depot-relief-canals"], default="depot")
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    if len(set(args.seeds)) != len(args.seeds) or not all(0 <= seed < 2**31 for seed in args.seeds):
        parser.error("seeds must be unique nonnegative 31-bit integers")
    engine = os.environ.get("GODOT_BIN", "godot")
    policy = ROOT / "tests" / "depot_bots.gd"
    revision = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip()
    fingerprint = hashlib.sha256(policy.read_bytes()).hexdigest()
    engine_files = ("game/core/grid_sim.gd", "game/core/mission_eval.gd", "game/ui/dispatch.gd")
    engine_fingerprints = {f: hashlib.sha256((ROOT / f).read_bytes()).hexdigest() for f in engine_files}
    results, elapsed, cpu_seconds = [], [], []
    with tempfile.TemporaryDirectory(prefix="depot-bots-") as tmp:
        env = dict(os.environ, XDG_DATA_HOME=tmp, XDG_CONFIG_HOME=tmp, XDG_CACHE_HOME=tmp)
        version = subprocess.check_output([engine, "--version"], env=env, text=True).strip()
        for seed in args.seeds:
            start = time.monotonic()
            initial_cpu = child_cpu()
            child = subprocess.run([engine, "--headless", "--path", str(ROOT/"game"),
                                    "--script", str(policy), "--", str(seed), args.suite],
                                   env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
                                   timeout=240, check=False)
            lines = [line.removeprefix("DEPOT_BOTS ") for line in child.stdout.splitlines()
                     if line.startswith("DEPOT_BOTS ")]
            if child.returncode or len(lines) != 1 or "SCRIPT ERROR:" in child.stdout:
                raise RuntimeError(f"Godot failed for seed {seed}: {child.stdout[-4000:]}")
            results.append(json.loads(lines[0]))
            elapsed.append(round(time.monotonic() - start, 3))
            cpu_seconds.append(None if initial_cpu is None else round(child_cpu() - initial_cpu, 3))
    payload = {"schema":2, "suite":args.suite, "source_commit":revision, "policy_sha256":fingerprint,
               "godot":version, "engine_scripts_sha256":engine_fingerprints, "trials":results, "process_wall_seconds":elapsed,
               "process_cpu_seconds":cpu_seconds, "human_active_seconds":None, "human_time_calibration":"not_measured"}
    args.output.write_text(json.dumps(payload, indent=2, ensure_ascii=False)+"\n", encoding="utf-8")
    print("depot_bots:",args.suite,"seeds",args.seeds,"process wall s",elapsed,"human duration: not measured")


if __name__ == "__main__":
    main()
