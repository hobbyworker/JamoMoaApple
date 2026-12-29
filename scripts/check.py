#!/usr/bin/env python3
"""What the compiler can't hold — run before every commit (`make check`, after `make build`).

1. The layers, by scripts/check_layers.py: what each layer may import and may not call
   (architecture-rules.json), where this app's layers are (architecture.json), and where a rule doesn't hold
   here and why (architecture-exceptions.json). It builds nothing and runs on its own too — the commit hook
   runs it.
2. No DEVELOPMENT_TEAM in project.pbxproj. Xcode writes it there when the signing UI is touched; the
   value belongs in Signing.xcconfig, and the copy in the project would quietly win over it.
3. Every app target is sandboxed, in Debug and in Release.
4. The string catalogs are what Xcode's own sync would leave them as. Xcode marks stale every key the
   target being built doesn't compile, so this replays every target's .stringsdata together on copies
   and fails on any change.
5. Every string in those catalogs is translated into every language the project lists (knownRegions),
   but for the ones named in UNTRANSLATED. A missing one isn't an error anywhere else — that language
   just shows English there, quietly.

A project that builds these sources under other names (its own targets and more sources) runs the layer,
project-file and sandbox checks with --project, --derived-data, --target, --sources, --overlay and
--skip-catalogs. --target is a target's name, or NAME=PATH for one built in a DerivedData of its own (two
targets that make an app of the same name can't share a Products folder); --sources are checked as
screens, and --overlay is the folder of that project's own architecture.json (its screens, the features
it keeps whole, the imports its screens add) and architecture-exceptions.json.

Exit status 1 when anything is wrong.
"""
import argparse
import glob
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
APP = ROOT / "JamoMoa"
# The Makefile's DerivedData — apart from Xcode's, so the two never write one build database at once.
DERIVED = ROOT / "build/DerivedData"
PROJECT = ROOT / "JamoMoa.xcodeproj"
TARGETS = ("JamoMoa",)
# A target built in a DerivedData of its own (--target NAME=PATH), by name.
TARGET_DERIVED = {}
EXTRA_SOURCES = []
OVERLAY = None
# Strings with nothing to translate — the empty key comes from an empty label. A string that can't be translated yet
# goes here too, until it is.
UNTRANSLATED = {""}


def shown(path):
    try:
        return str(path.relative_to(ROOT))
    except ValueError:
        return str(path)


def check_layers():
    """The layer checker's problems, one per line."""
    command = [sys.executable, str(ROOT / "scripts/check_layers.py")]
    for folder in EXTRA_SOURCES:
        command += ["--sources", str(folder)]
    if OVERLAY:
        command += ["--overlay", str(OVERLAY)]
    result = subprocess.run(command, capture_output=True, text=True)
    if result.returncode == 0:
        return []
    lines = [line for line in result.stdout.splitlines() if line.strip()]
    problems = lines[:-1] if len(lines) > 1 else lines
    if result.stderr.strip():
        problems.append(f"check_layers.py didn't run: {result.stderr.strip().splitlines()[-1]}")
    return problems


def check_project():
    pbxproj = PROJECT / "project.pbxproj"
    lines = [f"{shown(pbxproj)}:{n}: {line.strip()}"
             for n, line in enumerate(pbxproj.read_text().splitlines(), 1) if "DEVELOPMENT_TEAM" in line]
    return [f"DEVELOPMENT_TEAM in the project file — delete it, Signing.xcconfig has it: {line}" for line in lines]


_settings = {}


def build_settings(target, configuration="Debug"):
    """The target's resolved build settings — asked of xcodebuild, never found in DerivedData by hand."""
    derived = TARGET_DERIVED.get(target, DERIVED)
    if (target, configuration) not in _settings:
        out = subprocess.run(
            ["xcodebuild", "-project", str(PROJECT), "-derivedDataPath", str(derived),
             "-scheme", target, "-configuration", configuration, "-showBuildSettings", "-json"],
            capture_output=True, text=True, check=True).stdout
        found = [e["buildSettings"] for e in json.loads(out) if e.get("target") == target]
        _settings[(target, configuration)] = found[0] if found else {}
    return _settings[(target, configuration)]


def check_sandbox():
    problems = []
    for configuration in ("Debug", "Release"):
        for target in TARGETS:
            if build_settings(target, configuration).get("ENABLE_APP_SANDBOX") != "YES":
                problems.append(f"{target} [{configuration}] is not sandboxed — every build is, always")
    return problems


def stringsdata(target):
    temp = build_settings(target).get("TARGET_TEMP_DIR")
    return sorted(glob.glob(os.path.join(temp, "Objects-normal", "*", "*.stringsdata"))) if temp else []


def catalogs():
    return sorted(APP.rglob("*.xcstrings"))


def check_catalogs():
    files = []
    for target in TARGETS:
        found = stringsdata(target)
        if not found:
            return [f"no .stringsdata for {target!r} — build it first (make build)"]
        files += found
    problems = []
    with tempfile.TemporaryDirectory() as tmp:
        # The file name is the table name: each copy must keep it.
        copies = []
        for catalog in catalogs():
            copy = Path(tmp) / catalog.name
            shutil.copy(catalog, copy)
            copies.append((catalog, copy))
        result = subprocess.run(["xcrun", "xcstringstool", "sync", *[str(c) for _, c in copies], "--stringsdata", *files],
                                capture_output=True, text=True)
        if result.returncode != 0 or result.stderr.strip() or result.stdout.strip():
            return [f"xcstringstool sync didn't read its inputs cleanly: {(result.stderr or result.stdout).strip()[:300]}"]
        for catalog, copy in copies:
            before = json.loads(catalog.read_text(encoding="utf-8"))["strings"]
            after = json.loads(copy.read_text(encoding="utf-8"))["strings"]
            for key in sorted(set(before) | set(after)):
                if before.get(key) != after.get(key):
                    what = "added" if key not in before else "removed" if key not in after else \
                        after[key].get("extractionState", "changed")
                    problems.append(f"{shown(catalog)} {key!r}: {what}")
    return problems


def project_languages():
    """The project's languages (knownRegions) but the development language and Base."""
    text = (PROJECT / "project.pbxproj").read_text()
    block = re.search(r"knownRegions = \((.*?)\);", text, re.S)
    names = [name.strip().strip('"') for name in block.group(1).split(",")] if block else []
    return [name for name in names if name and name not in ("en", "Base")]


def translated(localization):
    """A string unit marked translated, or plural variations whose every form is."""
    if not localization:
        return False
    if "stringUnit" in localization:
        return localization["stringUnit"].get("state") == "translated"
    forms = [form for kind in localization.get("variations", {}).values() for form in kind.values()]
    return bool(forms) and all(translated(form) for form in forms)


def check_translations():
    problems = []
    languages = project_languages()
    for catalog in catalogs():
        strings = json.loads(catalog.read_text(encoding="utf-8"))["strings"]
        for language in languages:
            missing = [key for key, entry in strings.items() if entry.get("shouldTranslate", True)
                       and key not in UNTRANSLATED and not translated(entry.get("localizations", {}).get(language))]
            if missing:
                problems.append(f"{shown(catalog)} [{language}]: {len(missing)} untranslated — {missing[0]!r}"
                                + (" …" if len(missing) > 1 else ""))
    return problems


def main():
    global PROJECT, DERIVED, TARGETS, EXTRA_SOURCES, OVERLAY
    parser = argparse.ArgumentParser(description="What the compiler can't hold.")
    parser.add_argument("--project", type=Path, help="the Xcode project that builds these sources")
    parser.add_argument("--derived-data", type=Path, help="its command-line DerivedData")
    parser.add_argument("--target", action="append",
                        help="an app target: NAME, or NAME=PATH when it builds in a DerivedData of its own")
    parser.add_argument("--sources", action="append", type=Path, default=[], help="more Swift sources of the app")
    parser.add_argument("--overlay", type=Path,
                        help="the folder of that project's own architecture.json and architecture-exceptions.json")
    parser.add_argument("--skip-catalogs", action="store_true", help="leave the catalogs to the project that owns them")
    options = parser.parse_args()
    PROJECT = (options.project or PROJECT).resolve()
    DERIVED = (options.derived_data or DERIVED).resolve()
    targets = []
    for given in options.target or TARGETS:
        name, _, derived = given.partition("=")
        targets.append(name)
        if derived:
            TARGET_DERIVED[name] = Path(derived).resolve()
    TARGETS = tuple(targets)
    EXTRA_SOURCES = [p.resolve() for p in options.sources]
    OVERLAY = options.overlay.resolve() if options.overlay else None
    problems = check_layers() + check_project() + check_sandbox()
    checked = "layers · project file · sandbox"
    if not options.skip_catalogs:
        problems += check_catalogs() + check_translations()
        checked += " · catalogs · translations"
    for problem in problems:
        print("  ✗ " + problem)
    print(f"{'✗' if problems else '✓'} {checked} — {len(problems)} problems")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
