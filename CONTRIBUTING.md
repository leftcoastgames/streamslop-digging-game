# Contributing to streamslop-digging-game

The fleet contributor guide lives in the standards repo and applies here
unchanged:
[standards/templates/CONTRIBUTING.md](https://github.com/leftcoastgames/standards/blob/main/templates/CONTRIBUTING.md).

Short version: read `docs/instructions.md` first (mode: build —
human-directed, AI-implemented), ride a feature branch, keep
`./tools/check.sh` green, use conventional commits, no secrets.

Repo specifics:

- **Stack**: Godot 4.8 (Godots-managed binary), GDScript under the
  `##` docstring law; voxel terrain via the addon in `godot/addons/`.
- **The gate**: `./tools/check.sh` — the comment law
  (`tools/build_project_map.py`), the attribution law
  (`tools/attr_lint.py`), and the wardrobe law (`tools/wardrobe_check.py`).
  CI adds the headless import. There are no tests, by law — the feel
  checklist (`docs/ROADMAP.md` §4) is the regression suite, run by hand
  at milestone gates.
- **Engine note**: new or moved global classes need a Godot rescan
  before headless runs (`docs/instructions.md` §7).