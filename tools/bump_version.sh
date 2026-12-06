#!/usr/bin/env bash
# Single-entry version bump: keeps pubspec.yaml and lib/version.dart in lockstep.
set -euo pipefail
new="${1:-}"
if [[ ! "$new" =~ ^([0-9]+\.[0-9]+\.[0-9]+)\+([0-9]+)$ ]]; then
  echo "usage: tools/bump_version.sh X.Y.Z+build" >&2
  exit 1
fi
v="${BASH_REMATCH[1]}"
b="${BASH_REMATCH[2]}"
cd "$(dirname "$0")/.."
sed -i "s/^version: .*/version: ${new}/" pubspec.yaml
python3 - "$v" "$b" <<'PY'
import pathlib, re, sys
v, b = sys.argv[1:]
p = pathlib.Path('lib/version.dart')
s = p.read_text()
s = re.sub(r"const String kAppVersion = '[^']+';", f"const String kAppVersion = '{v}';", s)
s = re.sub(r'const int kAppBuild = \d+;', f'const int kAppBuild = {b};', s)
p.write_text(s)
PY
grep '^version:' pubspec.yaml
grep -E 'kAppVersion|kAppBuild' lib/version.dart | tail -2
