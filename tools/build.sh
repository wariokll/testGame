#!/usr/bin/env bash
# Portable release archives; no global editor settings or template installation.
set -euo pipefail
export LC_ALL=C TZ=UTC
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
out=${OUT_DIR:-"$root/build"}
mkdir -p "$out"; out=$(cd "$out" && pwd)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/contour-build.XXXXXXXX")
trap 'rm -rf -- "$tmp"' EXIT
export XDG_DATA_HOME="$tmp/data" XDG_CONFIG_HOME="$tmp/config" XDG_CACHE_HOME="$tmp/cache"
mkdir -p "$XDG_CACHE_HOME/fontconfig" "$XDG_CONFIG_HOME" "$XDG_DATA_HOME"
godot=$(command -v "${GODOT_BIN:-godot}")
# SHA-256 of the extracted executable inside the verified official Linux editor ZIP.
editor_digest=282e94c68452b889e85f8ce42bc08ddc3bab8fce0633c567ddd4856c02e1942a
printf '%s  %s\n' "$editor_digest" "$godot" | sha256sum --check --status || { echo 'Bad Godot Linux editor SHA-256' >&2; exit 1; }
version=$("$godot" --version)
[[ "$version" = "4.8.stable.official.6b1d9928d" ]] || { echo "Unsupported Godot: $version" >&2; exit 1; }
digest=b8469c093e25fab3b78c8e3e12474cd962550116ba363eac7bb83adc9c730c78
tpz=${GODOT_TPZ:-}
if [[ -z "$tpz" && ${1:-} == --download-templates ]]; then
    tpz="$tmp/templates.tpz"
    curl -fL --retry 2 --proto '=https' --proto-redir '=https' 'https://github.com/godotengine/godot-builds/releases/download/4.8-stable/Godot_v4.8-stable_export_templates.tpz' -o "$tpz"
fi
[[ -f "$tpz" ]] || { echo 'Set GODOT_TPZ to the official 4.8-stable TPZ or pass --download-templates.' >&2; exit 2; }
printf '%s  %s\n' "$digest" "$tpz" | sha256sum --check --status || { echo 'Bad Godot template SHA-256' >&2; exit 1; }
templates="$XDG_DATA_HOME/godot/export_templates/4.8.stable"
mkdir -p "$templates"
unzip -jq "$tpz" 'templates/linux_*x86_64' 'templates/windows_*x86_64.exe' 'templates/windows_*x86_64_console.exe' templates/version.txt -d "$templates"
mkdir -p "$tmp/src"
# A fresh import of versioned project files; no editor caches, credentials or local assets.
(cd "$root"; git ls-files -z -- game | tar --null -T - -cf -) | tar -xf - -C "$tmp/src"
game="$tmp/src/game"
grep -Eq '^run/main_scene=".+"' "$game/project.godot" || { echo 'No default game scene' >&2; exit 1; }
run_logged() {
    local logfile=$1; shift
    "$@" 2>&1 | tee "$logfile"
    if grep -Eq 'SCRIPT ERROR:|(^|[[:space:]])ERROR:' "$logfile"; then
        echo "Game/import/export reported an error, see output above." >&2; exit 1
    fi
}
run_logged "$tmp/import.log" "$godot" --headless --path "$game" --import
# The full campaign smoke uses loose replay answers; this external probe needs none.
# Each invocation has isolated XDG directories and a non-player slot.
cat > "$tmp/depot_pack_probe.gd" <<'GDSCRIPT'
extends SceneTree

var slot := "user://depot_pack_probe_%d.json" % OS.get_process_id()

func _initialize() -> void:
	call_deferred("_exercise")

func _require(condition: bool, label: String) -> bool:
	if not condition:
		push_error("depot_pack_probe: " + label)
		quit(1)
	return condition

func _exercise() -> void:
	var scene := load(ProjectSettings.get_setting("application/run/main_scene")) as PackedScene
	if not _require(scene != null, "packed default scene"):
		return
	var menu = scene.instantiate()
	menu.campaign_save_path = slot
	var relief_slot := slot.replace(".json", "_relief.json")
	menu.relief_save_path = relief_slot
	var canals_slot := slot.replace(".json", "_canals.json")
	menu.canals_save_path = canals_slot
	var relay_slot := slot.replace(".json", "_relay.json")
	menu.chapter_slot_overrides[menu.RELAY] = relay_slot
	var outage_slot := slot.replace(".json", "_outage.json")
	menu.chapter_slot_overrides[menu.OUTAGE] = outage_slot
	root.add_child(menu)
	await process_frame
	var outage: Dictionary = menu._prepare_chapter(menu.OUTAGE)
	var outage_maps: Dictionary = outage.get("content", {}).get("specs", {})
	if not _require(outage.get("ok", false) and outage_maps.size() == 2 and
			outage_maps.has("canals_outage_reserve") and outage_maps.has("canals_outage_orders") and
			menu.chapter_entries[menu.OUTAGE].button.disabled and not FileAccess.file_exists(outage_slot),
			"packed Outage maps and locked untouched slot"):
		return
	var relay: Dictionary = menu._prepare_chapter(menu.RELAY)
	if not _require(relay.get("ok", false) and relay.get("content", {}).get("specs", {}).has("canals_relay_signal") and
			menu.chapter_entries[menu.RELAY].button.disabled and not FileAccess.file_exists(relay_slot),
			"packed Three Gates map and locked untouched slot"):
		return
	var canals: Dictionary = menu._prepare_chapter(menu.CANALS)
	if not _require(canals.get("ok", false) and canals.get("content", {}).get("specs", {}).has("canals_crossing") and
			menu.canals_entry.disabled and not FileAccess.file_exists(canals_slot),
			"packed Canals map and locked untouched slot"):
		return
	var relief: Dictionary = menu._prepare_chapter(menu.RELIEF)
	if not _require(relief.get("ok", false) and relief.get("content", {}).get("specs", {}).size() == 3 and
			menu.relief_entry.disabled and not FileAccess.file_exists(relief_slot),
			"packed three Relief maps and locked untouched slot"):
		return
	if not _require(menu.menu.visible and menu.contract_buttons.size() == 6 and
			menu.campaign_content.get("specs", {}).size() == 4 and
			menu.campaign_entry.text == "Начать «Депо»" and not FileAccess.file_exists(slot),
			"packed menu prepared all four contracts without a save"):
		return
	menu.campaign_entry.pressed.emit()
	if not _require(menu.campaign_mode and menu.dispatch != null and
			menu.active_contract_id == "depot_reserve" and menu.dispatch.state.turn == 0 and
			FileAccess.file_exists(slot), "first campaign contract and fresh checkpoint"):
		return
	menu.back_button.pressed.emit()
	if not _require(menu.menu.visible and not menu.campaign_mode and
			menu.campaign_entry.text == "Продолжить «Депо»", "resume offered from catalog"):
		return
	menu.campaign_entry.pressed.emit()
	if not _require(menu.campaign_mode and menu.active_contract_id == "depot_reserve" and
			menu.dispatch != null and menu.dispatch.state.turn == 0, "resume from isolated slot"):
		return
	if not _require(DirAccess.remove_absolute(ProjectSettings.globalize_path(slot)) == OK, "clear isolated slot"):
		return
	print("depot_pack_probe: 4 Depot, 3 Relief, 1 Canals, 1 Three Gates, 2 Outage contracts, entry/return/resume: PASS")
	menu.queue_free()
	await process_frame
	quit(0)
GDSCRIPT
for target in linux windows; do
    stage="$tmp/$target"
    mkdir -p "$stage/licenses"
    if [[ $target == linux ]]; then preset='Linux x64'; exe=Contour.x86_64; else preset='Windows x64'; exe=Contour.exe; fi
    run_logged "$tmp/$target.log" "$godot" --headless --path "$game" --export-release "$preset" "$stage/$exe"
    test -s "$stage/$exe"
    if [[ $target == linux ]]; then template=linux_release.x86_64; else template=windows_release_x86_64.exe; fi
    cmp -s "$templates/$template" "$stage/$exe" || { echo 'Export unexpectedly altered the official binary' >&2; exit 1; }
    python3 "$root/tools/verify_pack.py" "$stage/Contour.pck" "$game/data"
    # Exercise only mounted PCK resources with an external harness, not loose game files.
    (cd "$stage"; run_logged "$tmp/pack-$target.log" timeout 30s "$godot" --headless --main-pack "$stage/Contour.pck" --script "$root/game/ui/slice_launcher_smoke.gd")
    grep -Fq '6 contracts, repeat/back and validation: PASS' "$tmp/pack-$target.log" || { echo 'Missing pack smoke success marker' >&2; exit 1; }
    (cd "$stage"; run_logged "$tmp/depot-$target.log" timeout 30s "$godot" --headless --main-pack "$stage/Contour.pck" --script "$tmp/depot_pack_probe.gd")
    grep -Fq '4 Depot, 3 Relief, 1 Canals, 1 Three Gates, 2 Outage contracts, entry/return/resume: PASS' "$tmp/depot-$target.log" || { echo 'Missing Depot pack probe success marker' >&2; exit 1; }
    if [[ $target == linux ]]; then
        # The actual unmodified release binary finds its adjacent PCK, no editor or source tree.
        (cd "$stage"; run_logged "$tmp/launch.log" timeout 30s "./$exe" --headless --quit-after 12)
    fi
    cp "$root"/docs/licenses/Godot-{COPYRIGHT,LICENSE}.txt "$stage/licenses/"
    cp "$root/docs/LICENSES.md" "$stage/LICENSES.md"
    cp "$root/docs/CAMPAIGN_SAVE.md" "$stage/CAMPAIGN_SAVE.md"
    printf 'Контур · Депо, Дежурная бригада, Каналы, Три створки, Ремонтный рейс и диагностика\n\nРаспакуйте архив целиком. Запуск: %s\nContour.pck должен находиться рядом. Установщик не нужен.\n' "$exe" > "$stage/START.txt"
    if [[ $target == linux ]]; then printf 'Если распаковщик сбросил права: chmod +x Contour.x86_64 && ./Contour.x86_64\n' >> "$stage/START.txt"; fi
    # Stable archive ordering, modes and timestamps (no paths or metadata from host FS).
    python3 - "$stage" "$tmp/Contour-$target-x64.zip" <<'PY'
from pathlib import Path
import sys, zipfile
base = Path(sys.argv[1])
with zipfile.ZipFile(sys.argv[2], "w") as archive:
    for path in sorted(p for p in base.rglob("*") if p.is_file()):
        info = zipfile.ZipInfo(path.relative_to(base).as_posix(), (2000,1,1,0,0,0))
        info.create_system = 3
        info.external_attr = (0o100755 if path.name == "Contour.x86_64" else 0o100644) << 16
        archive.writestr(info, path.read_bytes(), compress_type=zipfile.ZIP_DEFLATED, compresslevel=6)
PY
done
(cd "$tmp"; sha256sum Contour-{linux,windows}-x64.zip > SHA256SUMS)
for artifact in Contour-linux-x64.zip Contour-windows-x64.zip SHA256SUMS; do
    cp "$tmp/$artifact" "$out/$artifact"
done
cat "$out/SHA256SUMS"
