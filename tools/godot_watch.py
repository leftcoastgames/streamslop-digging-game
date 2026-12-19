#!/usr/bin/env python3
"""godot_watch.py — the godot-version watcher (standards issue #6).

Dependabot has no godot ecosystem, so this watches for us: compare the
repo's pinned engine version (godot/project.godot config/features)
against the latest X.Y[.Z]-stable release on godotengine/godot, and
open (or deduplicate) a godot-bump issue when a newer stable exists.
The bump itself then rides the normal dev flow: issue -> pr.sh start
<N> -> feature branch -> PR -> the full gates -> merge.

Runs as the scheduled job in each godot repo's ci.yml (and on
workflow_dispatch for manual checks). Needs only GITHUB_TOKEN +
issues:write — it opens issues, never PRs, so the recursion rule and
the cross-repo token wall never apply.

Usage: godot_watch.py [--dry-run] [--target X.Y[.Z]]
    --dry-run   print the verdict; never talk to the tracker
    --target    pretend this version is the latest stable (testing)
"""
import json
import re
import subprocess
import sys
from pathlib import Path

PROJECT_GODOT = Path("godot") / "project.godot"
FEATURES = re.compile(r'config/features=PackedStringArray\("(\d+\.\d+(?:\.\d+)?)"')
STABLE_TAG = re.compile(r"^(\d+\.\d+(?:\.\d+)?)-stable$")
ISSUE_TITLE = "godot {version}-stable is available — the bump issue"
ISSUE_LABEL = "godot-bump"


def pinned_version():
    text = PROJECT_GODOT.read_text(encoding="utf-8", errors="replace")
    match = FEATURES.search(text)
    if not match:
        sys.exit(f"godot_watch: cannot read the pinned version from {PROJECT_GODOT}")
    return match.group(1)


def latest_stable():
    out = subprocess.run(
        ["gh", "api", "repos/godotengine/godot/releases?per_page=30"],
        capture_output=True, text=True, check=True)
    for release in json.loads(out.stdout):
        match = STABLE_TAG.match(release["tag_name"])
        if match:
            return match.group(1), release["html_url"]
    sys.exit("godot_watch: no stable release found on godotengine/godot")


def version_key(version):
    return tuple(int(part) for part in version.split("."))


def open_bump_issues():
    out = subprocess.run(
        ["gh", "issue", "list", "--label", ISSUE_LABEL, "--state", "open",
         "--json", "number,title"], capture_output=True, text=True)
    return json.loads(out.stdout) if out.returncode == 0 else []


def ensure_label(dry_run):
    if dry_run:
        return
    subprocess.run(
        ["gh", "label", "create", ISSUE_LABEL, "--color", "D4C5F9",
         "--description", "a newer godot stable exists — the engine bump"],
        capture_output=True, text=True)  # exists already -> ignore


def file_issue(version, release_url, dry_run):
    title = ISSUE_TITLE.format(version=version)
    body = (
        f"A newer godot stable shipped: [{version}-stable]({release_url}).\n\n"
        "The repo pins the engine in four places — bump all of them:\n\n"
        "1. `.github/workflows/ci.yml` — the `GODOT_VERSION` env\n"
        "2. `.github/workflows/ci.yml` — the install step's name and the\n"
        "   `releases/download/{version}-stable/...` URL + asset\n"
        "3. `godot/project.godot` — `config/features`\n"
        "4. the docs that name the engine (CONTRIBUTING / instructions)\n\n"
        "Then ride the flow:\n\n"
        "    standards/tools/pr.sh start <this issue's number>\n\n"
        "The bump PR runs the full gates on the homelab runners — the\n"
        "headless import is the verdict for an engine bump.\n\n"
        "Provenance: opened by `standards/tools/godot_watch.py`.")
    if dry_run:
        print(f"godot_watch: would file — [{title}] ({ISSUE_LABEL}):\n{body}")
        return
    ensure_label(dry_run)
    subprocess.run(
        ["gh", "issue", "create", "--label", ISSUE_LABEL,
         "--title", title, "--body", body],
        capture_output=True, text=True, check=True)
    print(f"godot_watch: filed — {title}")


def main():
    argv = sys.argv[1:]
    dry_run = "--dry-run" in argv
    target = None
    if "--target" in argv:
        target = argv[argv.index("--target") + 1]

    pinned = pinned_version()
    latest, release_url = (target, "https://github.com/godotengine/godot/releases") if target \
        else latest_stable()

    if version_key(latest) <= version_key(pinned):
        print(f"godot_watch: current — pinned {pinned}, latest stable {latest}")
        return 0

    for issue in open_bump_issues():
        if latest in issue["title"]:
            print(f"godot_watch: deduped — #{issue['number']} already tracks "
                  f"{latest} ({issue['title']})")
            return 0

    file_issue(latest, release_url, dry_run)
    return 0


if __name__ == "__main__":
    sys.exit(main())
