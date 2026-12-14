# KeyTile

메뉴 막대에서 실행되는 macOS 13 이상용 앱. 별도 패키지 없음.

- Control + Command + G로 현재 화면에서 열거나 닫기. Tab으로 모니터 전환.
- 두 번째 단계부터 적용할 열 수를 1 / 2 / 3으로 3열 / 4열 / 5열 설정. 선택은 다음 실행에도 유지.
- 첫 화면은 10열 × 3행, 총 30칸. 위에서부터 `QWERTYUIOP`, `ASDFGHJKL;`, `ZXCVBNM,./` 순서. 한글 입력 중에도 같은 물리 키로 선택.
- Ctrl + 영역 키로 그 칸 중앙(민트색 점)을 즉시 좌클릭. 예를 들어 Q → Ctrl + X는 Q → X → Return과 같은 위치를 클릭.
- 숫자 0으로 선택 영역 확대 또는 원본 전환(macOS 14 이상). 첫 화면에서 0을 누르면 첫 영역 선택부터 확대. 두 번째 단계부터 M도 확대에 사용. 화면 기록 권한 필요. 확대 시점의 화면 한 장을 메모리에만 유지하며 닫을 때 해제. 화면이 바뀌면 M을 껐다 켜서 갱신.
- 키를 반복해서 영역을 좁히고 십자선 중심에서 Return으로 클릭. 작은 영역에서 글자가 사라져도 상단 안내 순서대로 선택 가능.
- 방향키로 1포인트, Shift와 함께 10포인트 이동. 미세 조정 중에는 격자 선택 중단.
- Shift + Return 우클릭, Option + Return 더블클릭, Space 포인터만 이동.
- Delete 한 단계 취소, Esc 닫기.
- 첫 클릭 시 시스템 설정 → 개인정보 보호 및 보안 → 손쉬운 사용에서 KeyTile 허용 후 다시 선택. 목록에 없으면 + 버튼으로 ~/Applications/KeyTile.app 추가.

## 빌드

`security find-identity -v -p codesigning`으로 Apple Development 인증서의 40자리 SHA-1 값을 확인하고 프로젝트 루트의 `.signing-identity` 파일에 해당 값 한 줄만 저장합니다. 이 파일은 Git에서 제외됩니다.

빌드 및 자체 테스트는 ./build.sh 실행. 기존 앱 종료 후 ditto build/KeyTile.app ~/Applications/KeyTile.app 으로 설치하고 open ~/Applications/KeyTile.app 실행. Apple Development 인증서로 서명하며 인증서가 없으면 빌드를 중단합니다. 기존 임시 서명에서 전환할 때는 손쉬운 사용 및 확대용 화면 기록 설정에서 기존 KeyTile을 제거하고 설치본을 다시 추가해야 할 수 있습니다.
