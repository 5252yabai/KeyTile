# 설치와 권한

```mermaid
flowchart LR
    A[소스 받기] --> B[서명과 빌드]
    B --> C[앱 설치]
    C --> D[손쉬운 사용 허용]
    D --> E[키보드로 클릭]
    E -. 확대할 때만 .-> F[화면 기록 허용]
```

## 처음 설치할 때

[최신 소스(zip)](https://github.com/5252yabai/yodaka/archive/refs/heads/main.zip)를 받아 압축을 풉니다. [이전 릴리스](https://github.com/5252yabai/yodaka/releases)는 해당 버전의 설치 안내를 따르세요. 이름 변경 전 버전은 `KeyTile.app`으로 빌드됩니다.

macOS 13 이상과 macOS 14 SDK 이상을 포함한 Xcode 개발 도구가 필요합니다. 터미널에서 소스 폴더로 이동해 서명 인증서를 확인합니다.

```sh
security find-identity -v -p codesigning
```

목록에 Apple Development 인증서가 없다면 Xcode의 계정 설정에서 Apple ID를 추가하고 인증서 관리에서 발급합니다. 사용할 인증서 왼쪽의 40자리 SHA-1 값 한 줄을 소스 폴더의 `.signing-identity` 파일에 저장합니다. 이 파일은 Git에서 제외됩니다.

```sh
./build.sh
```

자체 테스트가 통과하면 앱을 설치합니다. 업데이트할 때는 실행 중인 앱을 먼저 종료합니다. 아이콘을 모두 숨겼다면 [설정](usage.md#settings)을 열고 `⌘Q`를 누르세요. 이전 이름인 KeyTile에서 업데이트한다면 기존 `KeyTile.app`과 `yodaka.app`을 동시에 실행하지 마세요. 기존 설정을 이어 쓰도록 번들 ID를 유지했습니다.

```sh
mkdir -p ~/Applications
ditto build/yodaka.app ~/Applications/yodaka.app
open ~/Applications/yodaka.app
```

## 권한 확인

시스템 설정 → 개인정보 보호 및 보안에서 설치한 `~/Applications/yodaka.app`을 허용합니다. yodaka [설정](usage.md#settings)의 **권한**에서 각 항목을 눌러 시스템 설정을 열 수 있습니다.

| 기능 | 확인할 값 |
| --- | --- |
| 클릭 대상과 스크롤 영역 찾기 | `Accessibility=true` |
| 마우스 클릭과 스크롤 보내기 | `PostEvent=true` |
| 격자 확대 및 두 손가락으로 확대한 웹 본문 확인 · macOS 14 이상 | `ScreenCapture=true` |

```sh
~/Applications/yodaka.app/Contents/MacOS/yodaka --permissions
```

- **허용했는데 클릭이 안 될 때** 이전과 같은 인증서와 설치 경로를 사용했는지 봅니다. 서명을 바꿨다면 권한 목록에서 기존 앱을 제거하고 설치본을 다시 추가합니다.
- **메뉴에서는 열리지만 단축키가 안 될 때** 메뉴의 단축키 등록 상태와 Karabiner 등에서 키가 재지정됐는지 확인합니다.
- **버튼이 안 잡힐 때** 화면이 바뀌었다면 다시 호출합니다. 캔버스와 터미널은 [격자 선택](usage.md#grid)을 사용합니다.
