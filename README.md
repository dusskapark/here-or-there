# 여기저기 · Here or There

방의 가로, 세로, 높이를 입력하고 가구를 움직여 보세요. iPhone, iPad, Mac에서 입체 화면과 평면도를 오가며 공간을 확인할 수 있습니다.

[고객 지원](SUPPORT.md) · [문의하기](https://github.com/dusskapark/here-or-there/issues/new?template=support.yml) · [개인정보 처리방침](PRIVACY.md) · [예제 거실 다운로드](https://raw.githubusercontent.com/dusskapark/here-or-there/main/examples/LivingRoom.glb)

![Mac에서 가상의 거실에 소파와 책상을 배치한 화면](examples/Room.png)

## 예제 열기

1. [거실 모델](examples/LivingRoom.glb)을 파일로 저장하세요. 실제 집을 촬영한 데이터가 없는 가상 공간입니다.
2. iPhone이나 iPad에서는 **내 공간 → 3D 파일 열기**에서 GLB를 선택하고 공간에 연결하세요. Mac에서는 **⌘O**를 누르고 파일을 선택하세요.
3. **입체**에서 방을 돌려 보고 **평면**에서 가구 사이 거리를 확인하세요. 구매나 시공 전에 실제 치수도 확인하세요.

## 개발 중인 1.1

이 저장소는 1.1 개발판 소스입니다. App Store 심사에 제출한 1.0의 사용 방법은 [고객 지원](SUPPORT.md)에서 확인하세요.

iPhone과 iPad, Mac은 Swift와 Metal로 공간을 표시합니다. 가구는 치수를 직접 입력하거나 상품 링크와 규격을 붙여 넣어 만들 수 있습니다. 앱은 상품 페이지를 직접 방문하지 않습니다. 모델을 전달할 때는 시스템 공유 메뉴에서 GLB 또는 USDZ를 선택하세요. 파일에 집의 구조와 치수가 포함되므로 받는 사람을 확인하세요.

### Mac에서 ZIP 한 개로 시작하기

- **이전 배치를 이어서 편집하려면** Mac에서 프로젝트 ZIP을 그대로 엽니다. 원본이 포함된 ZIP은 저장된 배치와 연결된 사진을 함께 엽니다.
- **촬영본으로 새로 만들려면** 로컬 AI 플러그인에서 “같은 ZIP의 촬영 원본으로 집을 다시 만들어 줘”라고 요청하세요. 측정한 모든 구간을 확인하고 사진으로 위치가 맞는 구간을 합칩니다. 합칠 근거가 부족하면 구간별 초안을 확인할 수 있습니다.
- **실시간으로 확인하려면** Mac 편집기에서 원하는 공간을 열고 MCP를 켠 뒤 미러링을 요청하세요. 이 Mac에서만 열리는 주소는 일시적으로 유효합니다. 외부 AI에 개인 촬영 자료를 첨부할 필요가 없습니다.

[모델 열기와 만들기](ios/AIPlugins/plugins/here-or-there/skills/build/SKILL.md) · [전체 공간 복원](ios/AIPlugins/plugins/here-or-there/skills/reconstruct/SKILL.md) · [AI 가구 제작](ios/AIPlugins/plugins/here-or-there/skills/furniture/SKILL.md) · [파일 공유](ios/AIPlugins/plugins/here-or-there/skills/share/SKILL.md)

## 소스에서 실행하기

macOS에서 Xcode와 XcodeGen을 준비합니다. Swift 패키지는 Xcode가 가져옵니다. 별도 웹 빌드는 없습니다.

```sh
cd ios
xcodegen generate
open SpatialCapture.xcodeproj
```

- iPhone과 iPad는 `SpatialCapture`, Mac은 `SpatialCaptureMac` 스킴으로 Debug를 실행합니다. 실기기에서는 본인의 개발 팀과 고유한 번들 ID를 설정하세요.
- 로컬 플러그인과 연결하려면 저장소 최상위 폴더에서 아래 명령으로 Mac 앱을 설치합니다. 앱 설정에서 MCP를 켜고 AI 도구를 연결한 다음 새 대화에서 시작하세요. 전체 공간을 합치는 로컬 엔진 설치 방법은 [복원 스킬](ios/AIPlugins/plugins/here-or-there/skills/reconstruct/SKILL.md)에 있습니다.
- 공개 소스에는 실제 집의 촬영 자료와 도면, 내장 상품 목록, 서명 자료 및 Firebase 설정 파일이 없습니다. Debug에서는 분석 데이터를 전송하지 않습니다. 공개 개발판의 개인정보 안내는 [한국어](docs/development/Privacy.ko.md)와 [영어](docs/development/Privacy.en.md)로 확인할 수 있습니다.

```sh
build="$HOME/Library/Caches/HereOrThere-LocalDebug"
xcodebuild -project ios/SpatialCapture.xcodeproj -scheme SpatialCaptureMac \
  -configuration Debug -destination 'platform=macOS' -derivedDataPath "$build" build
open "$build/Build/Products/Debug/Here or There Debug.app"
```

외장 디스크에서 Mac용 Debug 앱을 반복해서 빌드하면 임시 서명이 바뀌어 macOS가 파일 접근 권한을 다시 물을 수 있습니다. 개발 인증서가 있다면 위 명령의 마지막 `build` 앞에 `DEVELOPMENT_TEAM="$TEAM_ID" CODE_SIGN_IDENTITY="Apple Development" CODE_SIGN_STYLE=Manual`을 추가하세요. `TEAM_ID`에는 본인의 개발 팀 ID를 지정합니다. 외장 디스크 접근이 필요 없는 테스트는 소스와 테스트 자료, 빌드 폴더를 모두 내장 디스크에 두고 실행하세요.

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
