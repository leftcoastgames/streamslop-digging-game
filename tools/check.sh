#!/bin/sh
# The gate — the comment law, the attribution law, the wardrobe law.
# Identical to the ci.yml check job (which adds the headless import).
set -eu
cd "$(dirname "$0")/.."
python3 tools/build_project_map.py --skip EXPERIMENT
python3 tools/asset_attribution_check.py --catalog godot/assets/catalog.json --assets godot/assets
files="$(git ls-files 'godot/assets/characters/wardrobe/*.glb')"
if [ -n "$files" ]; then
	python3 tools/wardrobe_check.py $files
else
	echo "no wardrobe bodies tracked — wardrobe law vacuously satisfied"
fi
godot --headless --path godot -s res://smoke.gd
python3 tools/godot_a11y_audit.py --project-dir godot
echo "a11y: the godot audit over every interactive node"