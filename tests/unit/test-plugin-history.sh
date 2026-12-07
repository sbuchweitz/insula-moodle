#!/usr/bin/env bash
# Unit tests for scripts/check-plugin-history.py: no release may bundle an older
# plugin than an earlier release did. Miniature git repositories, no docker.
#
# Run from the repository root: tests/unit/test-plugin-history.sh
set -uo pipefail

repo="$(cd "$(dirname "$0")/../.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

pass=0
fail=0
ok() { pass=$((pass + 1)); printf '  ok   %s\n' "$1"; }
bad() { fail=$((fail + 1)); printf '  FAIL %s\n' "$1"; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

g() { git -C "$r" -c user.name=t -c user.email=t@example.test "$@"; }
# commit_plugin VERSION — plugins/local/fix at VERSION; prints the commit.
commit_plugin() {
  mkdir -p "$r/plugins/local/fix"
  printf '<?php\n$plugin->version = %s;\n' "$1" > "$r/plugins/local/fix/version.php"
  g add -A >/dev/null && g commit -q -m "fix $1" && g rev-parse HEAD
}
# releases V=REF … — write releases.json.
releases() {
  local pairs=() a
  for a in "$@"; do pairs+=("\"${a%%=*}\": {\"sha256\": \"x\", \"plugins_ref\": \"${a#*=}\"}"); done
  local IFS=,
  printf '{"releases": {%s}}\n' "${pairs[*]}" > "$r/releases.json"
}
# shellcheck disable=SC2034 # out and rc are read inside the check strings eval runs
run() { out="$("$repo/scripts/check-plugin-history.py" --root "$r" 2>&1)"; rc=$?; }

new_repo() { r="$work/$1"; mkdir -p "$r"; g init -q; }

echo "plugin history"
new_repo up
c1="$(commit_plugin 2026010100)"; c2="$(commit_plugin 2026020100)"
releases 5.3.0="$c1" 5.3.1="$c1" 5.3.2="$c2"
run
check "same or newer plugin in every later release: passes" '[ $rc -eq 0 ] && grep -q "5.3.2: local/fix 2026020100" <<<"$out"'

releases 5.3.0="$c2" 5.3.1="$c1"
run
check "a later release with an older plugin: fails, names both" '[ $rc -eq 1 ] && grep -q "5.3.1 bundles local/fix 2026010100, older than the 2026020100 that 5.3.0 bundled" <<<"$out"'

releases 5.3.10="$c1" 5.3.9="$c2"
run
check "release order is numeric (5.3.10 after 5.3.9)" '[ $rc -eq 1 ] && grep -q "5.3.10 bundles local/fix 2026010100" <<<"$out"'

new_repo drop
c1="$(commit_plugin 2026010100)"
g rm -q -r plugins && g commit -q -m "drop" && c2="$(g rev-parse HEAD)"
releases 5.3.0="$c1" 5.3.1="$c2"
run
check "a plugin a release bundled is missing from a later one: fails" '[ $rc -eq 1 ] && grep -q "5.3.1 no longer bundles local/fix (5.3.0 bundled 2026010100)" <<<"$out"'

releases 5.3.0="$c1" 5.3.1=0000000000000000000000000000000000000000
run
check "a plugins_ref missing from the clone: fails, says to fetch the history" '[ $rc -eq 1 ] && grep -q "is not in this clone (fetch the full history)" <<<"$out"'

echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
