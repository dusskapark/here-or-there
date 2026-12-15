# 여기저기 · Here or There

방의 가로, 세로, 높이를 입력하고 가구를 움직여 보세요. iPhone, iPad, Mac에서 입체 화면과 평면도를 오가며 공간을 확인할 수 있습니다.

[고객 지원](SUPPORT.md) · [문의하기](https://github.com/dusskapark/here-or-there/issues/new?template=support.yml) · [개인정보 처리방침](PRIVACY.md) · [예제 거실 다운로드](https://raw.githubusercontent.com/dusskapark/here-or-there/main/examples/LivingRoom.glb)

![Mac에서 가상의 거실에 소파와 책상을 배치한 화면](examples/Room.png)

## 예제 열기

1. [거실 모델](examples/LivingRoom.glb)을 파일로 저장하세요. 실제 집을 촬영한 데이터가 없는 가상 공간입니다.
2. iPhone이나 iPad에서는 **내 공간 → 3D 파일 열기**에서 GLB를 선택하고 공간에 연결하세요. Mac에서는 **⌘O**를 누르고 파일을 선택하세요.
3. **입체**에서 방을 돌려 보고 **평면**에서 가구 사이 거리를 확인하세요. 구매나 시공 전에 실제 치수도 확인하세요.

## 소스에서 실행하기

공개 개발판은 개인 촬영 자료, 특정 주거지의 도면과 좌표, 내장 상품 목록 및 배포용 서명 정보를 제외합니다. 빈 방이나 위의 예제 파일을 사용하고 가구 치수는 직접 입력할 수 있습니다. 외부 제품 페이지 조회는 사용자가 링크를 입력했을 때만 실행합니다.

macOS에서 Xcode, XcodeGen, Node.js와 npm을 준비하세요. 이 프로젝트는 Xcode 27.2, XcodeGen 2.49, Node.js 22로 확인했습니다.

```sh
npm ci
npm run build
npm test
cd ios
xcodegen generate
open SpatialCapture.xcodeproj
```

- iPhone 및 iPad는 `SpatialCapture`, Mac은 `SpatialCaptureMac` 스킴을 선택해 Debug로 실행합니다. 실기기는 본인의 개발 팀과 고유 번들 ID를 사용하세요.
- `sites/room-viewer`에는 앱과 MCP가 불러오는 뷰어 소스가 있습니다. 수정 후 루트에서 `npm run build`를 다시 실행하세요.
- [로컬 플러그인](ios/AIPlugins/plugins/here-or-there)에는 [모델 만들기](ios/AIPlugins/plugins/here-or-there/skills/build/SKILL.md), [촬영 복원](ios/AIPlugins/plugins/here-or-there/skills/reconstruct/SKILL.md), [파일 공유](ios/AIPlugins/plugins/here-or-there/skills/share/SKILL.md), [ChatGPT Sites](ios/AIPlugins/plugins/here-or-there/skills/sites/SKILL.md), [Claude Artifacts](ios/AIPlugins/plugins/here-or-there/skills/artifacts/SKILL.md) 안내가 들어 있습니다. 외부 도구를 사용하려면 별도로 연결하세요. 개발판과 App Store판에서 사용할 수 있는 도구가 다릅니다.
- `python3 -m unittest discover -s tools -p test_verify_capture.py`로 합성 촬영 자료 검증을 실행할 수 있습니다.

공개 이슈, 커밋 및 테스트 데이터에는 개인의 주거 정보나 인증 정보를 올리지 마세요.

## Support

[Open a support issue](https://github.com/dusskapark/here-or-there/issues/new?template=support.yml) or email [dusskapark@gmail.com](mailto:dusskapark@gmail.com). Issues are public. Keep home photos, addresses, room scans, floor plans and private correspondence out of issues.

© 2026 JooHyung Park
