# 버전과 릴리스

[버전별 커밋 보기](https://github.com/5252yabai/KeyTile/releases) · [자동 발행 실행 내역](https://github.com/5252yabai/KeyTile/actions/workflows/release.yml)

```mermaid
flowchart LR
    A[새 버전 입력] --> B[Info.plist 갱신]
    B --> C[빌드 · 서명 · 자체 테스트]
    C --> D[버전 커밋과 태그 동시 푸시]
    D --> E[GitHub Actions]
    E --> F[커밋 목록과 소스 발행]
```

## 새 버전 발행

[빌드 환경](install.md)과 원격 쓰기 권한이 필요합니다. 변경 사항을 먼저 커밋하고 푸시합니다. 작업 트리가 깨끗하고 원격과 일치하는 `main`에서 다음 버전을 지정합니다.

```sh
./scripts/release.sh 1.0.1
```

- 호환되지 않는 변경은 첫째 숫자, 기능 추가는 둘째, 버그 수정은 셋째 숫자를 올립니다.
- [발행 스크립트](../scripts/release.sh)가 앱 버전을 설정하고 빌드 번호를 1 올립니다. 테스트 통과 후 버전 커밋과 `v1.0.1` 태그를 함께 푸시합니다.
- [워크플로](../.github/workflows/release.yml)는 태그와 앱 버전을 대조하고 GitHub Release를 만듭니다. 일반 커밋만 푸시하면 릴리스는 생기지 않습니다.
- [이력 생성기](../scripts/release_notes.py)는 첫 버전에는 전체 커밋을, 다음부터는 현재 커밋에서 도달 가능한 가장 높은 이전 버전 이후의 커밋을 기록합니다. 각 항목에 커밋 링크를 붙이고 두 번째 버전부터 비교 링크도 제공합니다.

## 점검과 복구

| 상황 | 대응 |
| --- | --- |
| 발행 과정을 로컬에서 검증 | `./scripts/test-release.sh`로 임시 저장소에 두 버전 발행. 실제 앱 빌드와 GitHub 발행은 생략 |
| 빌드 실패 | `git diff -- Info.plist`로 미커밋 변경 확인. 이번 버전 변경만 되돌리고 원인을 해결한 뒤 재실행 |
| 원격 푸시 실패 | 로컬 커밋과 태그를 확인하고 원인 해결 후 `git push --atomic origin main refs/tags/v1.0.1`로 재시도 |
| 태그는 올라갔으나 발행 실패 | Actions 로그와 Releases에서 생성 여부 확인. 발행 전 일시 오류라면 실패한 작업만 재실행 |

이미 공개한 태그는 옮기지 않습니다. 수정 사항은 다음 버전에 포함합니다.

[처음으로](../README.md)
