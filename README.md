# streamslop-digging-game

First/third-person hole-digging incremental. One verb: **dig**. One place:
the hole. One item: the shovel. Dirt is currency. Depth is score. The game
stays in Early Access for a very long time, during which the digging
mechanic is never expanded; the world around it accretes unrelated systems
forever.

[![Documentation Status](https://readthedocs.org/projects/streamslop-digging-game/badge/?version=latest)](https://streamslop-digging-game.readthedocs.io/en/latest/)

Built with Godot 4.8 (voxel terrain via the zylann.voxel addon).

Status: experimental · pre-release: digging forever, the world accretes

![streamslop: the hole, the shovel, and the HUD](docs/assets/hero.png)

Pre-release; the roadmap lives in `docs/ROADMAP.md` (0.0.1 → 0.1.0 and
beyond). The design law is `docs/GDD.md`: when behavior and design
disagree, the design wins and the code is wrong.

## CI/CD

<!-- Put the exact commands to CI/CD the repo here. -->

    ./tools/check.sh                     # the comment law + the attribution law + the wardrobe law
    python3 tools/build_project_map.py   # the comment law + docs/PROJECT_MAP.md
    python3 tools/asset_attribution_check.py --catalog godot/assets/catalog.json --assets godot/assets
    python3 tools/wardrobe_check.py      # the wardrobe law
    Godot --headless --import --path godot   # the headless import (CI runs it too)

There are no tests and no gameplay linter; the feel checklist
(`docs/ROADMAP.md` §4) is the entire regression suite, run by hand at
milestone gates.

## Usage

- `godot/`: the project (`res://` is this dir's root); `dig.gd` is the heart
- `docs/`: instructions, ROADMAP, GDD, dev_log, generated `PROJECT_MAP.md`
- `tools/`: the gates (project map, attribution lint, wardrobe check)
- `blender/`, `assets_unimplemented/`, `EXPERIMENT/`: local-only staging
  (git-ignored)

## Credits

streamslop digging game is built by Corey Dunaway (corey@dunaway.io).
Asset credits are enforced by the catalog
(`godot/assets/catalog.json`), which itemizes every third-party asset
with its license and source, and documented in
[`LICENSE.ASSETS`](LICENSE.ASSETS). The fleet conventions live in the
[standards repo](https://github.com/leftcoastgames/standards).

## Licenses

All code is GPL-3.0-or-later.  All creative work made by LCG is CC-BY-SA-4.0.
