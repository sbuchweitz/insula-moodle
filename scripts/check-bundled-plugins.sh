#!/usr/bin/env bash
# check-bundled-plugins.sh IMAGE — the image bundles every plugin under plugins/
# at the version this checkout has.
#
# Run for a NEW point release only: a new release ships the plugins as they are
# now (the BigBlueButton recordings fix, for one), never an older commit's.
# Rebuilds of an existing release bundle the plugins_ref releases.json pins for
# it, so that a tag's code never changes; they are not checked here.
#
# Usage: scripts/check-bundled-plugins.sh ghcr.io/sbuchweitz/insula-moodle:5.3.2
set -euo pipefail

image="${1:?usage: $0 IMAGE}"
repo="$(cd "$(dirname "$0")/.." && pwd)"

plugin_version() { sed -n 's/^[[:space:]]*\$plugin->version[[:space:]]*=[[:space:]]*\([0-9][0-9]*\).*/\1/p' | head -n 1; }

failed=0
checked=0
# plugins/<type dir>/<name>/version.php, the layout the Dockerfile copies into
# the image's public/.
while IFS= read -r rel; do
  dir="${rel%/version.php}"
  want="$(plugin_version < "$repo/plugins/$rel")"
  have="$(docker run --rm --entrypoint sh "$image" -c "cat '/usr/src/moodle/public/$rel' 2>/dev/null" | plugin_version || true)"
  checked=$((checked + 1))
  if [ -n "$want" ] && [ "$have" = "$want" ]; then
    printf 'ok   %s %s\n' "$dir" "$have"
  else
    printf 'FAIL %s: the image bundles %s, plugins/ has %s\n' "$dir" "${have:-nothing}" "${want:-no version}"
    failed=1
  fi
done < <(cd "$repo/plugins" && find . -mindepth 3 -maxdepth 3 -name version.php | sed 's|^\./||' | LC_ALL=C sort)

if [ "$checked" -eq 0 ]; then
  echo "FAIL no plugin found under plugins/" >&2
  exit 1
fi
exit "$failed"
