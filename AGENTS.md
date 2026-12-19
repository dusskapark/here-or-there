# 여기저기 개발 및 배포

- 변경 후 로컬 Debug 앱을 직접 실행해 동작을 확인한다. Mac에서는 `ios/SpatialCapture.xcodeproj`의 `SpatialCaptureMac` 스킴으로 `Here or There Debug`를 실행한다. iOS에서는 `SpatialCapture` 스킴으로 시뮬레이터 또는 실기기에서 확인한다.
- iOS와 macOS 모두 사용자가 해당 빌드를 TestFlight에 올리라고 명시적으로 요청한 경우에만 업로드한다. 이전 배포 요청은 이후 빌드에 적용하지 않는다.

- 프로젝트를 갱신할 때 저장소 루트에서 `ios/generate.sh`를 실행한다. 로컬 설정이 있으면 공통 설정에 덧붙이고, 공개 소스만 있으면 예제 설정으로 빌드한다.
- 공통 기능과 테스트는 한 곳에서 관리한다. 개인 자료, 로컬 프로젝트 설정, 서명·심사 자료는 Git에 추가하지 않는다.
