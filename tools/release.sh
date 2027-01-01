#!/usr/bin/env bash
# One-shot release for the Hermes mobile app.
#
#   tools/release.sh X.Y.Z+NN ["release notes"] [--dry-run]
#
# Steps: bump version -> analyze -> test -> signed ARM64 build -> verify
# signer/version -> copy APK to outbox + SHA256SUMS.txt -> commit & push main
# -> push tag vX.Y.Z+NN -> create GitHub release + upload assets -> verify
# /releases/latest. Secrets are read from disk and never printed.
set -euo pipefail

new="${1:-}"
notes="${2:-}"
dry="${3:-}"
if [[ ! "$new" =~ ^[0-9]+\.[0-9]+\.[0-9]+\+[0-9]+$ ]]; then
  echo "usage: tools/release.sh X.Y.Z+NN [\"notes\"] [--dry-run]" >&2
  exit 1
fi
ver="${new%%+*}"
build="${new##*+}"
repo="JimWang-sg/hermes_android"
outbox="/home/ubuntu/hermes-shim/outbox"
apk_asset="hermes_mobile_drawer_sessions_v${ver}.apk"
tag="v${new}"

cd "$(dirname "$0")/.."
root=$(pwd)
export PUB_HOSTED_URL="${PUB_HOSTED_URL:-https://pub.flutter-io.cn}"
export FLUTTER_STORAGE_BASE_URL="${FLUTTER_STORAGE_BASE_URL:-https://storage.flutter-io.cn}"
flutter_bin="${FLUTTER_BIN:-/home/ubuntu/flutter/bin/flutter}"
[ -x "$flutter_bin" ] || flutter_bin=$(command -v flutter)
android_sdk="${ANDROID_HOME:-/home/ubuntu/android-sdk}"
build_tools=$(ls -d "$android_sdk"/build-tools/* 2>/dev/null | sort -V | tail -1)

echo "==> 1/7 bump version to $new"
tools/bump_version.sh "$new" >/dev/null

echo "==> 2/7 analyze + test"
"$flutter_bin" pub get >/dev/null
# flutter analyze exits non-zero whenever it reports anything (even info), so
# judge the report itself instead of the exit code.
"$flutter_bin" analyze --no-pub > /tmp/release-analyze.log 2>&1 || true
tail -1 /tmp/release-analyze.log
if grep -qE "(^| )(error|warning) •" /tmp/release-analyze.log; then
  echo "analyze reported errors/warnings — aborting" >&2
  exit 1
fi
"$flutter_bin" test 2>&1 | tail -1

echo "==> 3/7 build signed ARM64 APK"
keys="/home/ubuntu/.hermes/keys"
signinfo="$keys/hermes_signing_info.txt"
storepass=$(grep -E '^storepass=' "$signinfo" | head -1 | cut -d= -f2-)
export HERMES_ANDROID_KEYSTORE="${HERMES_ANDROID_KEYSTORE:-$keys/hermes_release.keystore}"
export HERMES_ANDROID_STORE_PASSWORD="$storepass"
export HERMES_ANDROID_KEY_PASSWORD="$storepass"
export HERMES_ANDROID_KEY_ALIAS="${HERMES_ANDROID_KEY_ALIAS:-hermes}"
"$flutter_bin" build apk --release --target-platform android-arm64 2>&1 | tail -2
apk="$root/build/app/outputs/flutter-apk/app-release.apk"

echo "==> 4/7 verify signer + version"
# No `| grep`/`| head` here: under pipefail an early-closing reader makes the
# writer die with SIGPIPE (141) and aborts the script.
certs=$("$build_tools/apksigner" verify --print-certs "$apk" 2>&1 || true)
printf '%s\n' "$certs" | sed -n '/SHA-256/p'
case "$certs" in
  *817fc5f9*) ;;
  *) echo "APK is not signed with the distribution key — aborting" >&2; exit 1 ;;
esac
badging=$("$build_tools/aapt" dump badging "$apk" 2>/dev/null | sed -n '1p')
if ! echo "$badging" | grep -q "versionCode='$build'" || ! echo "$badging" | grep -q "versionName='$ver'"; then
  echo "APK metadata mismatch: $badging" >&2
  exit 1
fi

echo "==> 5/7 stage outbox copy + checksums"
cp "$apk" "$outbox/hermes_mobile_v${ver}.apk"
sha=$(sha256sum "$apk" | cut -d' ' -f1)
sums="$root/build/SHA256SUMS.txt"
echo "$sha  $apk_asset" > "$sums"
echo "sha256 $sha"

if [ "$dry" = "--dry-run" ]; then
  echo "dry run: skipping commit, push and GitHub release"
  exit 0
fi

echo "==> 6/7 commit, push main, tag $tag"
git add -A
if ! git diff --cached --quiet; then
  git commit -q -m "chore: release v$new"
fi
git push origin HEAD:main
git tag -f "$tag" >/dev/null
git push -f origin "refs/tags/$tag"

echo "==> 7/7 GitHub release + assets"
token=$(printf 'protocol=https\nhost=github.com\n\n' | git credential fill | sed -n 's/^password=//p')
[ -n "$token" ] || { echo "no github token in git credential store" >&2; exit 1; }
api="https://api.github.com/repos/$repo"
enc_tag="v${ver}%2B${build}"
auth=(-H "Authorization: Bearer $token" -H "Accept: application/vnd.github+json")
body=$(python3 - "$notes" "$ver" "$build" <<'PY'
import json, sys
notes, ver, build = sys.argv[1:4]
print(json.dumps({
    "tag_name": f"v{ver}+{build}",
    "name": f"v{ver} (build {build})",
    "body": notes or f"v{ver} (build {build})",
}))
PY
)
code=$(curl -sS -o /tmp/release.json -w '%{http_code}' -X POST "$api/releases" "${auth[@]}" -d "$body")
if [ "$code" = "201" ]; then
  echo "created release"
elif [ "$code" = "422" ]; then
  curl -sS -o /tmp/release.json "$api/releases/tags/$enc_tag" "${auth[@]}"
  echo "release already exists — reusing it"
else
  echo "release create failed ($code):" >&2; cat /tmp/release.json >&2; exit 1
fi
rel_id=$(python3 -c 'import json;print(json.load(open("/tmp/release.json"))["id"])')
upload=$(python3 -c 'import json;print(json.load(open("/tmp/release.json"))["upload_url"].split("{")[0])')
for f in "$apk_asset:$apk" "SHA256SUMS.txt:$sums"; do
  name="${f%%:*}"; file="${f#*:}"
  old=$(curl -sS "$api/releases/$rel_id/assets" "${auth[@]}" | python3 -c "
import json,sys
for a in json.load(sys.stdin):
    if a['name']=='$name': print(a['id']); break
")
  if [ -n "$old" ]; then
    curl -sS -o /dev/null -X DELETE "$api/releases/assets/$old" "${auth[@]}"
  fi
  ctype="application/octet-stream"; [ "$name" = "SHA256SUMS.txt" ] && ctype="text/plain"
  code=$(curl -sS -o /tmp/asset.json -w '%{http_code}' -X POST "$upload?name=$name" \
    -H "Authorization: Bearer $token" -H "Content-Type: $ctype" --data-binary @"$file")
  [ "$code" = "201" ] || { echo "upload $name failed ($code):" >&2; cat /tmp/asset.json >&2; exit 1; }
  echo "uploaded $name"
done

# verify what is actually published
curl -sS -o /tmp/latest.json "$api/releases/latest" "${auth[@]}"
python3 - "$new" <<'PY'
import json, sys
new = sys.argv[1]
r = json.load(open("/tmp/latest.json"))
assert r["tag_name"] == "v" + new, f"latest tag is {r['tag_name']}, expected v{new}"
sizes = {a["name"]: a["size"] for a in r["assets"]}
assert sizes and all(v > 0 for v in sizes.values()), f"empty asset: {sizes}"
print("latest:", r["tag_name"], sizes)
PY
dl="https://github.com/$repo/releases/latest/download/$apk_asset"
code=$(curl -sSL -o /dev/null -w '%{http_code}' -r 0-0 "$dl")
[ "$code" = "206" ] || [ "$code" = "200" ] || { echo "download link check failed ($code)" >&2; exit 1; }
echo "release: https://github.com/$repo/releases/tag/v${ver}%2B${build}"
echo "outbox:  http://192.168.0.181:8765/hermes_mobile_v${ver}.apk"
