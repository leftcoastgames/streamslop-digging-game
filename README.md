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

Per the per-author rule, the 47 catalog assets roll up by author (the full
asset-by-asset list lives in LICENSE.ASSETS and `godot/assets/catalog.json`):

- **Quaternius**, CC0 and QAL 1.0: 15 meshes, characters, and animations.
- **Kenney**, CC0: 8 fonts, sound effects, UI sprites, and voice clips.
- **freesound_community**, Pixabay Content License: 6 ambient beds.
- **alex_jauk**, Pixabay Content License: 3 ambient beds.
- **dragon-studio**, Pixabay Content License: 2 ambient beds.
- **HoliznaCC0**, CC0: 2 music tracks.
- **ambientCG**, CC0: the ground texture.
- **Godot Engine**, MIT: the sky shader.
- **corey**, CC0 (from Quaternius CC0 sources): one character variant.
- Single-asset contributors, Pixabay Content License: AlexGrohl (music),
  Melodigne (music), febrianes86 (a prop mesh), subhamita,
  the-vampires-monster, and zehendrew (ambient beds).
- Single-asset contributors, CC0: omfgdude and Yoiyami (music).

AI tooling: [GLM](https://z.ai) by z-ai: code and tooling assistance throughout.

## Licenses

All code is GPL-3.0-or-later.  All creative work made by LCG is CC-BY-SA-4.0.
