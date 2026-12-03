#!/usr/bin/env bash
# Ships a new Android release from this Mac in one command:
#   npm run ship -- 2.5 "ملاحظات التحديث"      (or: bash scripts/ship.sh 2.5 "notes")
# Bumps the version, builds and signs the APK with the local keystore (android-signing/, never uploaded),
# checks the signing certificate, commits and pushes to main, then creates the GitHub release and
# uploads azkar.apk. The GitHub token comes from git's credential helper and is never printed.
set -euo pipefail

VERSION="${1:-}"
NOTES="${2:-}"
EXPECTED_CERT="05e855ae510a39612520783c616a8faca9dc46767343cbec476a503e2923fa8d"
REPO="medohawary/azkar-app"

die() { echo "✗ $*" >&2; exit 1; }
step() { echo; echo "▶ $*"; }

[[ "$VERSION" =~ ^[0-9]+\.[0-9]+$ ]] || die 'usage: npm run ship -- 2.5 "notes"'
cd "$(dirname "$0")/.."

# ---- tools ----
export JAVA_HOME="${JAVA_HOME:-}"
if [[ -z "$JAVA_HOME" || ! -x "$JAVA_HOME/bin/java" ]]; then
  for j in "$HOME/android-build/jdk-21.0.12.1+1/Contents/Home" "$HOME/jdk-17.0.21+9/Contents/Home"; do
    [[ -x "$j/bin/java" ]] && { export JAVA_HOME="$j"; break; }
  done
fi
[[ -x "$JAVA_HOME/bin/java" ]] || die "no JDK found (set JAVA_HOME)"
export PATH="$JAVA_HOME/bin:$PATH"
SDK="$(sed -n 's/^sdk.dir=//p' android/local.properties 2>/dev/null || true)"
[[ -d "$SDK/build-tools" ]] || die "Android SDK not found (android/local.properties sdk.dir)"
BT="$SDK/build-tools/$(ls "$SDK/build-tools" | sort -V | tail -1)"
APKSIGNER="$BT/apksigner"; AAPT2="$BT/aapt2"
[[ -f android-signing/keystore.properties ]] || die "android-signing/keystore.properties missing"

# ---- clean start ----
step "git pull"
[[ "$(git rev-parse --abbrev-ref HEAD)" == "main" ]] || die "not on main"
git diff --quiet && git diff --cached --quiet || die "uncommitted changes — commit or stash them first"
git pull --ff-only
git rev-parse -q --verify "refs/tags/v$VERSION" >/dev/null && die "tag v$VERSION already exists"

# ---- version + build ----
step "version $VERSION"
node scripts/release.js "$VERSION" "$NOTES"
node scripts/build-single.js
step "build (prepare_app + cap sync + gradle assembleRelease)"
npm run -s android:build

APK=android/app/build/outputs/apk/release/app-release.apk
[[ -f "$APK" ]] || die "APK not built"

# ---- checks ----
step "verify signature"
"$APKSIGNER" verify "$APK" || die "apksigner verify failed"
CERT="$("$APKSIGNER" verify --print-certs "$APK" | sed -n 's/^Signer #1 certificate SHA-256 digest: //p')"
[[ "$CERT" == "$EXPECTED_CERT" ]] || die "certificate mismatch: $CERT"
NAME="$("$AAPT2" dump badging "$APK" | sed -n "s/.*versionName='\([^']*\)'.*/\1/p" | head -1)"
[[ "$NAME" == "$VERSION" ]] || die "APK versionName is $NAME, expected $VERSION"
unzip -p "$APK" assets/public/app.js | grep -q "name: \"$VERSION\"" || die "APK web code is not $VERSION (app-dist stale?)"
cp "$APK" "$HOME/Downloads/azkar.apk"
SHA="$(shasum -a 256 "$APK" | cut -d' ' -f1)"
echo "  cert OK, versionName $NAME, sha256 $SHA"

# ---- commit + push (tracked files only) ----
step "commit + push"
git add -u
git commit -q -m "v$VERSION: ${NOTES:-release}"
git push origin main
COMMIT="$(git rev-parse HEAD)"

# ---- GitHub release ----
step "GitHub release v$VERSION"
TOKEN="$(printf 'protocol=https\nhost=github.com\n\n' | git credential fill 2>/dev/null | sed -n 's/^password=//p')"
[[ -n "$TOKEN" ]] || die "no GitHub credential in the git credential helper"
auth() { printf 'header = "Authorization: Bearer %s"\n' "$TOKEN"; }  # fed to curl on stdin, never on the command line
BODY="$(V="$VERSION" N="$NOTES" C="$COMMIT" node -e 'process.stdout.write(JSON.stringify({tag_name:"v"+process.env.V,target_commitish:process.env.C,name:"v"+process.env.V,body:process.env.N}))')"
REL="$(auth | curl -sS -K - -X POST "https://api.github.com/repos/$REPO/releases" -H "Accept: application/vnd.github+json" --data-binary "$BODY")"
REL_ID="$(printf '%s' "$REL" | node -e 'let s="";process.stdin.on("data",d=>s+=d).on("end",()=>{const r=JSON.parse(s);if(!r.id){console.error(r.message,JSON.stringify(r.errors||""));process.exit(1)}console.log(r.id)})')" || die "could not create the release"
UP="$(auth | curl -sS -K - -X POST "https://uploads.github.com/repos/$REPO/releases/$REL_ID/assets?name=azkar.apk" -H "Content-Type: application/vnd.android.package-archive" --data-binary @"$APK")"
printf '%s' "$UP" | node -e 'let s="";process.stdin.on("data",d=>s+=d).on("end",()=>{const a=JSON.parse(s);if(a.state!=="uploaded"){console.error(a.message||s);process.exit(1)}})' || die "upload failed"
unset TOKEN

# ---- check what people will download ----
step "check the uploaded file"
TMP="$(mktemp -d)"
curl -sSL -o "$TMP/azkar.apk" "https://github.com/$REPO/releases/download/v$VERSION/azkar.apk"
GOT="$(shasum -a 256 "$TMP/azkar.apk" | cut -d' ' -f1)"; rm -rf "$TMP"
[[ "$GOT" == "$SHA" ]] || die "downloaded sha256 $GOT differs from built $SHA"

echo
echo "✓ v$VERSION shipped"
echo "  commit  $COMMIT"
echo "  release https://github.com/$REPO/releases/tag/v$VERSION"
echo "  sha256  $SHA"
echo "  APK     $HOME/Downloads/azkar.apk"
