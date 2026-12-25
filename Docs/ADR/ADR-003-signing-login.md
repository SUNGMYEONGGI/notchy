# ADR-003: 로컬 인증서 서명과 SMAppService 로그인 실행

- 상태: 채택, 실제 확인 전
- 날짜: 2026-12-25
- 관련 항목: S0-05, CORE-04

## 결정

유료 Apple Developer Program에 가입하지 않고, `Config/Local.xcconfig`에 지정한 Apple Development 인증서로 서명한다.

| 서명 | macOS가 앱을 구분하는 기준 | 다시 빌드했을 때 |
|---|---|---|
| Apple Development 인증서 | Bundle ID와 인증서 이름 | 같은 앱으로 볼 조건이 유지됨 |
| ad-hoc(기본값) | 코드 해시 | 해시가 바뀌어 권한을 다시 물을 수 있음 |

로그인 시 실행은 ServiceManagement의 `SMAppService.mainApp`으로 구현한다.

| 방식 | 판단 |
|---|---|
| `SMAppService.mainApp` | 채택. 별도 도우미 앱이나 LaunchAgent 파일이 필요 없음 |
| LaunchAgent plist 직접 설치 | 제외. plist 파일을 앱이 따로 설치하고 관리해야 함 |

## 동작 방식

- 메뉴바 아이콘 메뉴의 "로그인 시 실행"으로 켜고 끈다. 기본값은 꺼짐이다.
- 상태는 앱에 저장하지 않고 시스템에서 읽는다. 시스템 설정 > 일반 > 로그인 항목에서도 끌 수 있다.
- 시스템 설정에서 허용을 끄면 등록은 남고 실행만 막힌다. 이때 메뉴의 체크는 유지하고 "시스템 설정에서 허용 필요…"를 표시한다.
- 켜고 끄기에 실패하면 메뉴를 다시 열었을 때 오류 코드를 표시한다.

## 확인한 내용

- 2026-12-25에 인증서로 서명한 Debug와 `/Applications/MyNotch.app` Release 빌드(16개 모듈 전체 포함)의 designated requirement(macOS가 같은 앱인지 판단하는 조건)를 비교했고, 둘은 같았다. 내용은 `identifier "io.github.sungmyeonggi.MyNotch"`와 `Apple Development: smgsmg226@gmail.com (XS3HLFLWHX)` 인증서 조건이며, 빌드마다 바뀌는 코드 해시(cdhash)는 들어 있지 않다.
- `Info.plist`에 `CFBundleIdentifier = io.github.sungmyeonggi.MyNotch`, `LSUIElement = 1`, TCC 사용 설명 3종(`NSAppleEventsUsageDescription`, `NSCalendarsFullAccessUsageDescription`, `NSRemindersFullAccessUsageDescription`)이 들어 있음을 확인했다.
- `codesign --verify --strict /Applications/MyNotch.app`를 통과했고, `LoginItemTests` 자동 테스트가 통과했다.
- 현재 쓰는 TCC 권한은 Spotify 자동화(음악), 캘린더(일정), 미리 알림(할 일, 선택), 알림(타이머·일정), 다른 앱에서 붙여넣기(클립보드, 동의 후), 손쉬운 사용(작업 공간 창 배치, 선택)이다. 모두 해당 기능을 처음 쓰거나 요청할 때만 묻고, 거부하면 해당 기능만 비활성화한다.
- App Sandbox와 hardened runtime은 꺼져 있다.

## 제약

- 설치할 때 기존 앱을 지우고 복사한다. `ditto`는 옛 파일을 지우지 않아, Debug 빌드 위에 Release를 덮어쓰면 서명 검증이 실패했다.
- 로그인 시 실행을 켠 뒤 앱을 옮기거나 지우면 안 된다. `build` 폴더의 앱이 아니라 `/Applications`에 복사한 앱에서 켠다.
- 현재 인증서는 2027-11-25에 만료된다. 이후 새 인증서로 서명하면 권한을 다시 물을 수 있다. 아직 확인하지 않았다.

## 실제 확인할 항목

서명 조건은 빌드 결과물로만 비교했다. 아래 항목은 사용자가 직접 확인해야 한다.

- [ ] 메뉴에서 켜면 로그인 항목에 MyNotch가 나타남
- [ ] 로그아웃 후 다시 로그인하면 자동 실행됨
- [ ] 시스템 설정에서 허용을 끄면 메뉴에 "시스템 설정에서 허용 필요…"가 나타남
- [ ] 다시 빌드해 설치해도 Spotify 권한을 다시 묻지 않음
