"""Two-engine contention and crash probes against isolated Godot profiles."""
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time

root = Path(__file__).resolve().parents[1]
godot = sys.argv[1]
command = [godot, "--headless", "--path", str(root / "game"),
           "--script", str(Path(__file__).with_suffix(".gd")), "--"]


def profile(directory):
    env = os.environ.copy()
    for name in ("DATA", "CACHE", "CONFIG"):
        key = f"XDG_{name}_HOME"
        env[key] = str(Path(directory) / name)
        Path(env[key]).mkdir()
    return env


def run(env, *args):
    subprocess.run(command + list(args), env=env, timeout=16, check=True)


def marker(env, filename, process):
    for _ in range(300):
        if next(Path(env["XDG_DATA_HOME"]).rglob(filename), None):
            return
        if process.poll() is not None:
            raise RuntimeError(f"Child quit before creating {filename}: {process.returncode}")
        time.sleep(0.035)
    raise RuntimeError(f"Child did not create {filename}")


for target_turn in ("1", "2"):
    with tempfile.TemporaryDirectory(prefix="contour-stale-") as directory:
        env = profile(directory)
        run(env, "initialize")
        a = subprocess.Popen(command + ["wait-a", target_turn], env=env)
        try:
            marker(env, "stale_reader_ready", a)
            run(env, "write-b", target_turn)
            if a.wait(timeout=15):
                raise RuntimeError("The stale writer did not detect the saved competing branch")
        finally:
            if a.poll() is None:
                a.kill()
                a.wait(timeout=10)

for suffix, busy in (("first", "primary"), ("backup", "backup")):
    with tempfile.TemporaryDirectory(prefix="contour-holder-") as directory:
        env = profile(directory)
        run(env, "initialize")
        holder = subprocess.Popen(command + [f"hold-{suffix}"], env=env)
        try:
            marker(env, "holder_ready", holder)
            run(env, f"busy-{busy}")
        finally:
            if holder.poll() is None:
                holder.kill()
                holder.wait(timeout=10)
        run(env, f"busy-{busy}")  # killed process never silently unlocks
        if suffix == "backup":
            run(env, "explicit-recovery")

with tempfile.TemporaryDirectory(prefix="contour-concurrency-ui-") as directory:
    run(profile(directory), "ui-stale")
print("campaign concurrency: two engines, equal/older turns, writer death, recovery and UI: PASS", flush=True)
