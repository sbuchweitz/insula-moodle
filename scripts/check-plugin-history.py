#!/usr/bin/env python3
"""Check that no release bundles an older plugin than an earlier release did.

releases.json pins, per Moodle release, the commit whose plugins/ goes into
that release's image (plugins_ref). Read in release order, each bundled
plugin's version may only stay or go up, and a plugin bundled once stays
bundled: a newer release always carries at least the fix an older one had
(the BigBlueButton recordings fix, from 5.3.2 on, for one). That a NEW
release bundles plugins/ as it is now is checked on its image when it is
built (scripts/check-bundled-plugins.sh).

Needs the commits the releases pin (actions/checkout with fetch-depth: 0).

Usage: scripts/check-plugin-history.py [--root DIR]
"""
import json
import pathlib
import re
import subprocess
import sys

VERSION_RE = re.compile(r"^\s*\$plugin->version\s*=\s*(\d+)", re.M)


def vkey(v):
    return tuple(int(x) for x in v.split("."))


def git(root, *args):
    return subprocess.run(["git", "-C", str(root), *args], capture_output=True, text=True, check=True).stdout


def bundled(root, ref):
    """{<type dir>/<name>: $plugin->version} of plugins/ at REF."""
    plugins = {}
    for path in git(root, "ls-tree", "-r", "--name-only", ref, "--", "plugins").splitlines():
        parts = path.split("/")
        if len(parts) != 4 or parts[3] != "version.php":
            continue
        m = VERSION_RE.search(git(root, "show", f"{ref}:{path}"))
        plugins["/".join(parts[1:3])] = int(m.group(1)) if m else None
    return plugins


def main(argv):
    root = pathlib.Path(__file__).resolve().parent.parent
    if "--root" in argv:
        root = pathlib.Path(argv[argv.index("--root") + 1]).resolve()
    releases = json.loads((root / "releases.json").read_text())["releases"]

    errors = []
    best = {}  # plugin -> (version, release that bundled it)
    for version in sorted(releases, key=vkey):
        ref = releases[version]["plugins_ref"]
        try:
            plugins = bundled(root, ref)
        except subprocess.CalledProcessError:
            errors.append(f"{version}: plugins_ref {ref} is not in this clone (fetch the full history)")
            continue
        for name, (v, since) in best.items():
            if name not in plugins:
                errors.append(f"{version} no longer bundles {name} ({since} bundled {v})")
            elif plugins[name] is None or plugins[name] < v:
                errors.append(f"{version} bundles {name} {plugins[name]}, older than the {v} that {since} bundled")
        for name, v in plugins.items():
            if v is None:
                errors.append(f"{version}: {name}/version.php has no $plugin->version")
            elif name not in best or v > best[name][0]:
                best[name] = (v, version)
        print(f"{version}: " + ", ".join(f"{n} {v}" for n, v in sorted(plugins.items())))

    for e in errors:
        print(f"FAIL {e}")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
