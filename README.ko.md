# 여기저기 · Here or There

[English](README.md) · **한국어**

방의 가로, 세로, 높이를 입력하고 가구를 움직여 보세요. iPhone, iPad, Mac에서 입체 화면과 평면도를 오가며 공간을 확인할 수 있습니다.

[고객 지원](SUPPORT.md) · [문의하기](https://github.com/dusskapark/here-or-there/issues/new?template=support.yml) · [개인정보 처리방침](PRIVACY.md) · [예제 거실 다운로드](https://raw.githubusercontent.com/dusskapark/here-or-there/main/examples/LivingRoom.glb)

![Mac에서 가상의 거실에 소파와 책상을 배치한 화면](examples/Room.png)

## Mac에 설치하기

[GitHub Releases에서 Mac용 DMG 다운로드](https://github.com/dusskapark/here-or-there/releases/latest) · [빌드 및 배포 절차](docs/development/Mac-Release.md)

macOS 14 이상에서 Apple Silicon과 Intel Mac을 지원합니다. DMG를 열고 **Here or There**를 **Applications**로 드래그하세요. 정식 DMG에는 Developer ID 서명과 Apple 공증이 포함됩니다. 복원 엔진과 로컬 MCP도 앱에 들어 있습니다.

GitHub와 Mac App Store 배포판은 같은 앱 이름과 번들 ID를 사용합니다. 배포판을 바꾸기 전에 프로젝트를 백업하고 앱을 종료한 다음 기존 앱을 교체하세요. 이전 버전은 새 프로젝트 형식을 지원하지 않을 수 있습니다. GitHub판은 새 DMG를 받아 업데이트합니다.

## 예제 열기

1. [거실 모델](examples/LivingRoom.glb)을 파일로 저장하세요. 실제 집을 촬영한 데이터가 없는 가상 공간입니다.
2. iPhone이나 iPad에서는 **내 공간 → 3D 파일 열기**에서 GLB를 선택하고 공간에 연결하세요. Mac에서는 **⌘O**를 누르고 파일을 선택하세요.
3. **입체**에서 방을 돌려 보고 **평면**에서 가구 사이 거리를 확인하세요. 구매나 시공 전에 실제 치수도 확인하세요.

## 공간과 가구 배치 편집하기

iPhone, iPad, Mac에서 Swift와 Metal로 공간을 표시합니다. 가구 치수는 직접 입력하거나 상품 링크와 규격을 붙여 넣을 수 있습니다. 편집과 내보내기에는 AI 계정이 필요 없습니다.

### Mac에서 공간 열기

1. Finder에서 **`.spatialhome`** 파일을 더블클릭하거나 앱에서 **⌘O**로 엽니다. iPhone에서 받은 촬영 ZIP도 그대로 열 수 있습니다. 촬영 ZIP을 열면 Mac에서 구간을 합치고 복원 진행률을 보여 줍니다.
2. 왼쪽 위 **내 공간** 메뉴에서 편집할 공간을 바꿉니다. 같은 공간에서 다른 배치를 시도하려면 캔버스 상단 **＋**에서 시작 배치와 이름을 고르고 **배치안 만들기**를 누릅니다. **복원 결과(⇧⌘N) → 새 공간으로 추가…**는 복원한 모델과 사진으로 별도 공간을 만듭니다. 기존 공간의 배치안은 복사되지 않습니다.
3. 공간 상세 화면에서 **가구 목록 보기**를 눌러 사진과 치수를 확인하고 **내 것** 또는 **집주인**을 선택하세요. **소유자 미지정**을 누르면 아직 분류하지 않은 가구만 볼 수 있습니다.
4. **공유 및 내보내기**에서 공간과 배치안 이름을 확인하세요. PNG 이미지와 GLB·USDZ 모델에는 선택한 배치가 담깁니다.

### 다른 Mac에서 이어서 편집하기

1. **⌘S** 또는 **공유 및 내보내기 → 편집 프로젝트 → .spatialhome → 저장…**을 선택합니다. 현재 공간의 3D 모델, 가구 정보, 모든 배치안이 한 파일에 저장됩니다. 촬영 원본이 연결돼 있으면 다른 구간의 사진과 카메라 정보까지 포함되므로 받는 사람을 확인하세요.
2. 다른 Mac에 이 형식을 지원하는 여기저기를 설치하고 파일을 더블클릭하세요. 저장한 배치안이 새 공간으로 열립니다. 편집 내용은 그 Mac에 자동 저장됩니다. 변경한 프로젝트를 옮길 때는 다시 **⌘S**로 저장하세요.
3. 예전 프로젝트 ZIP, JSON 및 이전 형식의 `.spatialhome`도 열 수 있습니다. 이전 버전으로 전달할 때는 촬영 원본을 포함한 ZIP이나 사진을 제외한 JSON을 사용하세요.

### 선택 사항 · 로컬 MCP 1.6.0

Mac 앱에 복원 엔진과 MCP 서버가 포함됩니다. **설정(⌘,)** 에서 기본 AI 앱, 요청문 언어, 플러그인과 사진 공유 권한을 관리합니다. 사진 공유는 기본으로 꺼져 있습니다.

- **AI → AI로 가구 보완**에서 요청문을 복사해 선택한 AI 앱에 보냅니다. 해당 앱은 한 시간 동안 측정 요약과 복원 진행 상황을 조회할 수 있습니다. 사진 공유를 켠 경우 축소 사진으로 가구를 보완하고 결과를 별도 사본으로 저장할 수 있습니다.
- 가구를 만들 때 방과 기준 가구를 지정하세요. 공간이나 통로가 충분한지 판단하기 어려우면 보관함에만 추가합니다.
- **AI → 현재 배치 미러링**을 요청하면 대화 옆에 이 Mac의 편집 화면을 표시합니다. 공간을 전환하거나 MCP를 끄면 미러링이 종료됩니다.

[공간 열기와 가구 보완](ios/AIPlugins/plugins/here-or-there/skills/build/SKILL.md) · [전체 공간 복원](ios/AIPlugins/plugins/here-or-there/skills/reconstruct/SKILL.md) · [AI 가구 제작](ios/AIPlugins/plugins/here-or-there/skills/furniture/SKILL.md) · [파일 공유](ios/AIPlugins/plugins/here-or-there/skills/share/SKILL.md)

## 소스에서 실행하기

아래 명령은 모두 저장소 루트에서 실행하세요.

빌드하는 Mac에는 Xcode, XcodeGen, uv, CMake가 필요합니다. 처음 빌드할 때 내장 복원 엔진용 의존성을 다운로드합니다. Swift 패키지는 Xcode가 가져옵니다. 별도 웹 빌드는 없습니다.

```sh
ios/generate.sh
open ios/SpatialCapture.xcodeproj
```

- iPhone과 iPad는 `SpatialCapture`, Mac은 `SpatialCaptureMac` 스킴으로 Debug를 실행합니다.
- 로컬 플러그인과 연결하려면 아래 명령으로 Mac용 Debug 앱을 빌드하고 실행하세요. 앱 설정에서 MCP를 켜고 AI 도구를 연결한 다음 새 대화에서 시작하세요.
- 공개 소스에는 실제 집의 촬영 자료와 도면, 서명 자료 및 Firebase 설정 파일이 없습니다. Debug에서는 분석 데이터를 전송하지 않습니다. GitHub 배포판과 개발판의 개인정보 안내는 [한국어](docs/development/Privacy.ko.md)와 [영어](docs/development/Privacy.en.md)로 확인할 수 있습니다.

```sh
build="$HOME/Library/Caches/HereOrThere-LocalDebug"
xcodebuild -project ios/SpatialCapture.xcodeproj -scheme SpatialCaptureMac \
  -configuration Debug -destination 'platform=macOS' -derivedDataPath "$build" build
open "$build/Build/Products/Debug/Here or There Debug.app"
```

외장 디스크에서 Mac용 Debug 앱을 반복해서 빌드하면 임시 서명이 바뀌어 macOS가 파일 접근 권한을 다시 물을 수 있습니다. 개발 인증서가 있다면 위 명령의 마지막 `build` 앞에 `DEVELOPMENT_TEAM="$TEAM_ID" CODE_SIGN_IDENTITY="Apple Development" CODE_SIGN_STYLE=Manual`을 추가하세요. `TEAM_ID`에는 본인의 개발 팀 ID를 지정합니다. 외장 디스크 접근이 필요 없는 테스트는 소스와 테스트 자료, 빌드 폴더를 모두 내장 디스크에 두고 실행하세요.

### 로컬 설정

iOS와 macOS 앱은 `ios/project.yml`의 공통 번들 ID `kr.co.metadata.hot`을 사용합니다. 정식 앱과 함께 설치할 수 있도록 Mac Debug에는 `.debug`가 붙습니다. 공개 소스와 로컬 개발 환경에 같은 규칙이 적용됩니다.

실기기 서명이 필요하면 Git에서 제외된 `ios/project.local.yml`에 개발 팀을 지정하고 저장소 루트에서 `ios/generate.sh`를 실행하세요. 다른 팀에서 별도의 앱 ID가 필요할 때만 이 파일에서 `HOT_BUNDLE_ID`를 재정의하세요.

```yaml
include:
  - path: project.yml
settings:
  base:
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

## 고객 지원

[GitHub 이슈](https://github.com/dusskapark/here-or-there/issues/new?template=support.yml)를 열거나 [dusskapark@gmail.com](mailto:dusskapark@gmail.com)으로 이메일을 보내 주세요. GitHub 이슈는 누구나 볼 수 있습니다. 집 사진, 주소, 촬영 자료, 평면도나 개인적인 대화 내용은 올리지 마세요.

## 라이선스

© 2026 JooHyung Park. 프로젝트 소스는 [MIT 라이선스](LICENSE)로 배포합니다. 외부 라이브러리에는 각각의 라이선스가 적용됩니다. 앱에 포함된 오픈소스 고지를 참고하세요.
