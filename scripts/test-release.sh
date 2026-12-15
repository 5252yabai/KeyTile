#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
git init -q --bare "$tmp/remote.git"
git init -q -b main "$tmp/project"
cp -R scripts Info.plist "$tmp/project/"
cd "$tmp/project"
git config user.name 'Release Test'
git config user.email test@example.invalid
git remote add origin "$tmp/remote.git"
printf '#!/bin/bash\nplutil -lint Info.plist\n' > build.sh
chmod +x build.sh
git add .
git commit -qm 'feat: initial'
git push -q origin main
export GITHUB_REPOSITORY=example/test
if ./scripts/release.sh 1.0; then exit 1; fi
./scripts/release.sh 1.0.0
python3 scripts/release_notes.py v1.0.0 | tee "$tmp/one"
grep -q '커밋 2개' "$tmp/one"
grep -q 'feat: initial' "$tmp/one"
if ./scripts/release.sh 1.0.0; then exit 1; fi
if ./scripts/release.sh 0.9.0; then exit 1; fi
git commit -q --allow-empty -m 'fix: second'
git push -q origin main
./scripts/release.sh 1.0.1
python3 scripts/release_notes.py v1.0.1 | tee "$tmp/two"
grep -q '커밋 2개' "$tmp/two"
grep -q 'fix: second' "$tmp/two"
if grep -q 'initial' "$tmp/two"; then exit 1; fi
grep -q 'compare/v1.0.0...v1.0.1' "$tmp/two"
test "$(git rev-parse HEAD)" = "$(git --git-dir="$tmp/remote.git" rev-parse 'v1.0.1^{commit}')"
if python3 scripts/release_notes.py v1.0.0; then exit 1; fi
echo "Release simulation OK"
