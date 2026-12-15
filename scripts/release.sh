#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ $# != 1 || ! $1 =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]]; then
    echo '사용법: ./scripts/release.sh 1.0.0' >&2
    exit 1
fi
if [[ $(git branch --show-current) != main || -n $(git status --porcelain) ]]; then
    echo "변경 사항을 커밋하고 main에서 실행하세요." >&2
    exit 1
fi
git fetch origin main --tags
if [[ $(git rev-parse HEAD) != $(git rev-parse FETCH_HEAD) ]]; then
    echo "로컬과 원격 main을 먼저 동기화하세요." >&2
    exit 1
fi

tag="v$1"
python3 scripts/release_notes.py "$tag" --prepare
./build.sh
git add Info.plist
git commit -m "chore: $tag 릴리스 준비" -- Info.plist
git tag -a "$tag" -m "$tag"
git push --atomic origin main "refs/tags/$tag"
