# Mac용 GitHub 배포

GitHub에서 배포할 때는 [Mac release](https://github.com/dusskapark/here-or-there/actions/workflows/mac-release.yml)를 사용합니다. TestFlight 업로드나 App Store Connect 심사 제출은 이 워크플로에 포함되지 않습니다.

## 릴리스 만들기

1. 공개 소스에서 `ios/project.yml`의 `SpatialCaptureMac` 버전과 변경 사항을 검토하고 `main`에 반영합니다. 버전은 이전 GitHub 릴리스보다 높여야 합니다.
2. 서명 없이 먼저 빌드를 확인하려면 GitHub Actions에서 브랜치를 선택하고 **Run workflow**를 누릅니다. 이때 생성되는 중간 파일은 설치용이 아닙니다.
3. 배포할 커밋에 `mac-v1.2.0` 형태의 태그를 만들어 푸시합니다. 태그의 버전이 앱과 일치해야 합니다. 빌드 번호는 기존 52번 이후로 워크플로 실행마다 증가합니다.
4. 새 Mac 러너에서 공증과 Gatekeeper 검증, DMG 설치 및 MCP 초기화와 도구 목록 조회를 통과하면 GitHub Releases에 DMG와 SHA-256 파일을 공개합니다. 체크섬 검사는 두 파일을 한 폴더에 둔 뒤 그곳에서 `shasum -a 256 -c Here-or-There-1.2.0.dmg.sha256`처럼 실행합니다.

실패한 실행은 원인을 확인한 뒤 해당 작업부터 다시 실행할 수 있습니다. 이미 공개한 버전은 덮어쓰지 말고 새 버전으로 배포합니다.

## 유지 관리

- 저장소 관리자로 `mac-v*` 태그 생성·변경·삭제를 제한합니다. `macos-release` 환경에는 같은 **태그**만 허용합니다. 태그 보호 규칙을 적용해야 서명 작업이 실행됩니다.
- 이 환경에만 `APPLE_TEAM_ID`, `DEVELOPER_ID_CERTIFICATE_BASE64`(개인 키가 포함된 암호화된 Developer ID Application P12), `DEVELOPER_ID_CERTIFICATE_PASSWORD`, `NOTARY_KEY_BASE64`(App Store Connect 팀 API 키 P8), `NOTARY_KEY_ID`, `NOTARY_ISSUER_ID`를 등록합니다. 개인 키와 내보낸 인증서를 커밋하거나 빌드 산출물에 포함하지 마세요.
- 서명 작업은 일회용 GitHub 호스팅 Mac에서 임시 키체인을 사용합니다. 공개 소스 빌드와 설치 테스트는 서명 키에 접근하지 않습니다. GitHub Release 쓰기 권한은 마지막 작업에만 부여합니다.
- 앱과 도우미에는 기존 샌드박스 정책을 사용합니다. 공개 빌드에는 개인 Firebase 설정 및 전용 키체인 그룹을 포함하지 않습니다. 개발용 임시 서명은 공증 전에 내장 네이티브 모듈부터 앱까지 순서대로 교체합니다.
- 로컬에서 재현할 때는 개인 설정이 없는 새 체크아웃에서 Xcode와 Metal Toolchain, XcodeGen, uv, CMake를 준비한 뒤 저장소 루트에서 `tools/macos/build.sh "$(mktemp -d)" 53`을 실행합니다.
- 배포판은 `/Applications/Here or There.app`에 설치합니다. 설정에서 MCP를 켜고 `python3 -B tools/macos/verify_mcp.py`로 확인합니다. 이 검사는 프로젝트나 사진을 요청하지 않습니다.
