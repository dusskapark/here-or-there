# 여기저기 · Here or There

방의 가로, 세로, 높이를 입력하고 가구를 움직여 보세요. iPhone, iPad, Mac에서 입체 화면과 평면도를 오가며 공간을 확인할 수 있습니다.

[고객 지원](SUPPORT.md) · [문의하기](https://github.com/dusskapark/here-or-there/issues/new?template=support.yml) · [개인정보 처리방침](PRIVACY.md) · [예제 거실 다운로드](https://raw.githubusercontent.com/dusskapark/here-or-there/main/examples/LivingRoom.glb)

![Mac에서 가상의 거실에 소파와 책상을 배치한 화면](examples/Room.png)

## 예제 열기

1. [거실 모델](examples/LivingRoom.glb)을 파일로 저장하세요. 실제 집을 촬영한 데이터가 없는 가상 공간입니다.
2. iPhone이나 iPad에서는 **내 공간 → 3D 파일 열기**에서 GLB를 선택하고 공간에 연결하세요. Mac에서는 **⌘O**를 누르고 파일을 선택하세요.
3. **입체**에서 방을 돌려 보고 **평면**에서 가구 사이 거리를 확인하세요. 구매나 시공 전에 실제 치수도 확인하세요.

## 여기저기 1.1

iPhone, iPad, Mac에서 Swift와 Metal로 공간을 표시합니다. 가구 치수는 직접 입력하거나 상품 링크와 규격을 붙여 넣을 수 있습니다. 편집과 내보내기에는 AI 계정이 필요 없습니다.

### Mac에서 공간 열기

1. **⌘O**로 iPhone에서 받은 ZIP을 그대로 엽니다. 촬영 ZIP은 Mac에서 구간을 합치고 복원 진행률을 보여 줍니다. 프로젝트 ZIP은 편집하던 배치와 포함된 사진을 연결합니다.
2. 왼쪽 위 **내 공간** 메뉴에서 편집할 공간을 바꿉니다. 같은 공간에서 다른 배치를 시도하려면 캔버스 상단 **＋**에서 시작 배치와 이름을 고르고 **배치안 만들기**를 누릅니다. **복원 결과(⇧⌘N) → 새 공간으로 추가…**는 복원한 모델과 사진으로 별도 공간을 만듭니다. 기존 공간의 배치안은 복사되지 않습니다.
3. **가구 보관함 → 촬영 가구**에서 사진과 치수를 확인하고 **내 것** 또는 **집주인**을 선택합니다. **미분류** 개수를 누르면 남은 가구만 볼 수 있습니다.
4. **공유 및 내보내기**에서 공간과 배치안 이름을 확인하세요. PNG 이미지와 GLB·USDZ 모델에는 선택한 배치가 담깁니다. **프로젝트 백업**은 이 공간의 모든 배치안을 저장합니다. ZIP에는 촬영 원본과 사진이 포함되고 JSON에는 포함되지 않습니다. 파일에 집 구조와 치수가 포함되므로 받는 사람을 확인하세요.

### 선택 사항 · 로컬 MCP 1.6.0

Mac 앱에 복원 엔진과 MCP 서버가 포함됩니다. **설정(⌘,)** 에서 기본 AI 앱, 요청문 언어, 플러그인과 사진 공유 권한을 관리합니다. 사진 공유는 기본으로 꺼져 있습니다.

- **AI → AI로 가구 보완**에서 요청문을 복사해 선택한 AI 앱에 보냅니다. 해당 앱은 한 시간 동안 측정 요약과 복원 진행 상황을 조회할 수 있습니다. 사진 공유를 켠 경우 축소 사진으로 가구를 보완하고 결과를 별도 사본으로 저장할 수 있습니다.
- 가구를 만들 때 방과 기준 가구를 지정하세요. 공간이나 통로가 충분한지 판단하기 어려우면 보관함에만 추가합니다.
- **AI → 현재 배치 미러링**을 요청하면 대화 옆에 이 Mac의 편집 화면을 표시합니다. 공간을 전환하거나 MCP를 끄면 미러링이 종료됩니다.

[공간 열기와 가구 보완](ios/AIPlugins/plugins/here-or-there/skills/build/SKILL.md) · [전체 공간 복원](ios/AIPlugins/plugins/here-or-there/skills/reconstruct/SKILL.md) · [AI 가구 제작](ios/AIPlugins/plugins/here-or-there/skills/furniture/SKILL.md) · [파일 공유](ios/AIPlugins/plugins/here-or-there/skills/share/SKILL.md)

## 소스에서 실행하기

빌드하는 Mac에는 Xcode, XcodeGen, uv, CMake가 필요합니다. 처음 빌드할 때 내장 복원 엔진용 의존성을 다운로드합니다. Swift 패키지는 Xcode가 가져옵니다. 별도 웹 빌드는 없습니다.

```sh
cd ios
./generate.sh
open SpatialCapture.xcodeproj
```

- iPhone과 iPad는 `SpatialCapture`, Mac은 `SpatialCaptureMac` 스킴으로 Debug를 실행합니다. 실기기에서는 본인의 개발 팀과 고유한 번들 ID를 설정하세요.
- 로컬 플러그인과 연결하려면 저장소 최상위 폴더에서 아래 명령으로 Mac 앱을 설치합니다. 앱 설정에서 MCP를 켜고 AI 도구를 연결한 다음 새 대화에서 시작하세요.
- 공개 소스에는 실제 집의 촬영 자료와 도면, 서명 자료 및 Firebase 설정 파일이 없습니다. Debug에서는 분석 데이터를 전송하지 않습니다. 공개 개발판의 개인정보 안내는 [한국어](docs/development/Privacy.ko.md)와 [영어](docs/development/Privacy.en.md)로 확인할 수 있습니다.

```sh
build="$HOME/Library/Caches/HereOrThere-LocalDebug"
xcodebuild -project ios/SpatialCapture.xcodeproj -scheme SpatialCaptureMac \
  -configuration Debug -destination 'platform=macOS' -derivedDataPath "$build" build
open "$build/Build/Products/Debug/Here or There Debug.app"
```

외장 디스크에서 Mac용 Debug 앱을 반복해서 빌드하면 임시 서명이 바뀌어 macOS가 파일 접근 권한을 다시 물을 수 있습니다. 개발 인증서가 있다면 위 명령의 마지막 `build` 앞에 `DEVELOPMENT_TEAM="$TEAM_ID" CODE_SIGN_IDENTITY="Apple Development" CODE_SIGN_STYLE=Manual`을 추가하세요. `TEAM_ID`에는 본인의 개발 팀 ID를 지정합니다. 외장 디스크 접근이 필요 없는 테스트는 소스와 테스트 자료, 빌드 폴더를 모두 내장 디스크에 두고 실행하세요.

### 로컬 설정

`ios/generate.sh`는 공통 설정인 `project.yml`을 사용합니다. 같은 폴더에 `project.local.yml`이 있으면 이 파일을 진입점으로 사용해 공통 설정에 로컬 설정을 추가합니다. 새로 복제한 저장소에서는 예제 번들 ID로 실행됩니다. 실기기용 번들 ID와 개발 팀은 Git에서 제외된 `ios/project.local.yml`에서 지정하고 `./generate.sh`를 다시 실행하세요. 아래 예시의 값은 본인의 값으로 바꿔 주세요.

```yaml
include:
  - path: project.yml
settings:
  base:
    HOT_BUNDLE_ID: com.example.myspace
    DEVELOPMENT_TEAM: "YOUR_TEAM"
```

개인 모델과 촬영 자료는 `private/`에 보관하세요. 기기별로 필요한 소스와 테스트는 `ios/Local/` 아래에 두고 로컬 설정에서만 대상에 추가하세요. 이 파일들은 Git으로 복구할 수 없으므로 별도로 백업하세요. 공통 앱 기능은 공개 소스 한 곳에서 관리합니다.

### 로컬 검증

두 스킴의 테스트는 Xcode에서 실행할 수 있습니다. Mac 앱을 빌드한 뒤 저장소 최상위 폴더에서 촬영 파일 검증과 MCP 연결 테스트를 실행할 수도 있습니다.

```sh
python3 -B -m unittest discover -s tools -p test_verify_capture.py
python3 -B tools/test_mcp_access.py "$HOME/Library/Caches/HereOrThere-LocalDebug/Build/Products/Debug/Here or There Debug.app/Contents/Helpers/HereOrThereMCP"
```

공개 이슈, 커밋 및 테스트 데이터에는 개인의 주거 정보나 인증 정보를 올리지 마세요.

## Support

[Open a support issue](https://github.com/dusskapark/here-or-there/issues/new?template=support.yml) or email [dusskapark@gmail.com](mailto:dusskapark@gmail.com). Issues are public. Keep home photos, addresses, room scans, floor plans and private correspondence out of issues.

© 2026 JooHyung Park
