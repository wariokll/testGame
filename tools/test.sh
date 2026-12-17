#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
run_root="$(mktemp -d "${TMPDIR:-/tmp}/testgame-ci.XXXXXXXX")"
trap 'rm -rf -- "$run_root"' EXIT
export XDG_CACHE_HOME="$run_root/cache" XDG_DATA_HOME="$run_root/data" XDG_CONFIG_HOME="$run_root/config"
mkdir -p "$XDG_CACHE_HOME/fontconfig" "$XDG_DATA_HOME" "$XDG_CONFIG_HOME"
export FC_CACHEDIR="$XDG_CACHE_HOME/fontconfig"
godot="${GODOT_BIN:-godot}"
"$godot" --headless --path "$root/game" --editor --import --quit
"$godot" --headless --path "$root/game" --script "$root/tests/smoke.gd"
"$godot" --headless --path "$root/game" --script "$root/tests/grid_sim.gd"
"$godot" --headless --path "$root/game" --script "$root/tests/mission_eval.gd"
"$godot" --headless --path "$root/game" --script "$root/tests/scenario_replays.gd"
"$godot" --headless --path "$root/game" --script res://ui/dispatch_smoke.gd
"$godot" --headless --path "$root/game" --script res://ui/dispatch_contract_smoke.gd
"$godot" --headless --path "$root/game" --script res://ui/slice_launcher_smoke.gd
"$godot" --headless --path "$root/game" --script "$root/tests/menu_focus.gd"
"$godot" --headless --path "$root/game" --script res://ui/dispatch_layout_smoke.gd
"$godot" --headless --path "$root/game" --script "$root/tests/depot_campaign_replays.gd"
"$godot" --headless --path "$root/game" --script "$root/tests/campaign_save.gd"
"$godot" --headless --path "$root/game" --script "$root/tests/campaign_save.gd" -- restart-prepare
"$godot" --headless --path "$root/game" --script "$root/tests/campaign_save.gd" -- restart-resume
"$godot" --headless --path "$root/game" --script res://ui/depot_campaign_ui_smoke.gd
"$godot" --headless --path "$root/game" --script "$root/tests/depot_relief.gd"
"$godot" --headless --path "$root/game" --script "$root/tests/relief_flow.gd"
"$godot" --headless --path "$root/game" --script "$root/tests/relief_flow.gd" -- restart-prepare
"$godot" --headless --path "$root/game" --script "$root/tests/relief_flow.gd" -- restart-resume
"$godot" --headless --path "$root/game" --script "$root/tests/canals_crossing.gd"
"$godot" --headless --path "$root/game" --script "$root/tests/relief_flow.gd" -- canals-prepare
"$godot" --headless --path "$root/game" --script "$root/tests/relief_flow.gd" -- canals-resume
python3 "$root/tests/campaign_concurrency.py" "$godot"
"$godot" --headless --path "$root/game" --script "$root/tests/diagram_art.gd"
"$godot" --headless --path "$root/game" --script "$root/tests/dispatch_evidence.gd"
"$godot" --headless --path "$root/game" --script "$root/tests/night_shift.gd"
GODOT_BIN="$godot" python3 "$root/tools/canals_generator.py" verify
"$godot" --headless --path "$root/game" --script "$root/tests/forecast_guide.gd"
"$godot" --headless --path "$root/game" --script "$root/tests/canals_relay_candidate.gd" -- --isolated-slot
"$godot" --headless --path "$root/game" --script "$root/tests/relief_flow.gd" -- relay-prepare
"$godot" --headless --path "$root/game" --script "$root/tests/relief_flow.gd" -- relay-resume
"$godot" --headless --path "$root/game" --script "$root/tests/catalog_signs.gd"
"$godot" --headless --path "$root/game" --script "$root/tests/canals_outage_episode.gd"
"$godot" --headless --path "$root/game" --script "$root/tests/relief_flow.gd" -- outage-prefix
"$godot" --headless --path "$root/game" --script "$root/tests/outage_flow.gd" -- outage-prepare
"$godot" --headless --path "$root/game" --script "$root/tests/outage_flow.gd" -- outage-resume
