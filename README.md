# MyNotch

MacBook 노치를 펼쳐 음악, 파일, 클립보드, 타이머, 메모, 일정, 할 일, 시스템 상태를 한곳에서 쓰는 개인용 macOS 유틸리티

저장소 이름은 `notchy`, 앱 이름은 `MyNotch`(가칭)

## 현재 되는 것

모듈 10개를 노치 왼쪽 탭에서 전환하고, 설정에서 끄거나 순서를 바꿀 수 있음

| 모듈 | 기능 |
|---|---|
| 홈 | 음악, 타이머, 일정, 할 일, 시스템 요약을 한 화면에 표시, 제목을 누르면 해당 탭으로 이동 |
| 음악 | Spotify 곡 정보와 진행 시간 표시, 이전·재생·다음, 앨범 커버(선택) |
| 파일 보관함 | 드롭한 파일 보관, 다시 끌어내기, PDF 병합·분할·추출·회전, 이미지 변환·축소·글자 인식 |
| 클립보드 | 복사 기록 검색과 고정, 스니펫, 보존 기간과 제외 앱 |
| 타이머 | 일반 타이머, 뽀모도로, 종료 알림 |
| 메모 | 자동 저장, 검색, 고정, 내보내기 |
| 일정 | 오늘 일정, 진행 중인 일정, 회의 링크 열기 |
| 할 일 | 체크리스트, D-day, 미리 알림 보기(선택) |
| 시스템 | 배터리, CPU, 메모리, 네트워크, 잠자기 방지 |
| 사운드 | 볼륨, 음소거, 출력 장치 선택 |

## 실행 방법

아래 두 명령으로 빌드하고 실행

```bash
xcodebuild -scheme MyNotch -destination 'platform=macOS' -derivedDataPath build build
open build/Build/Products/Debug/MyNotch.app
```

필요 환경: macOS 27 이상, Xcode 27, 노치가 있는 MacBook

### 설치

계속 쓰려면 Release로 빌드해 `/Applications`에 복사

```bash
xcodebuild -scheme MyNotch -configuration Release -destination 'platform=macOS' -derivedDataPath build build
rm -rf /Applications/MyNotch.app
ditto build/Build/Products/Release/MyNotch.app /Applications/MyNotch.app
open /Applications/MyNotch.app
```

- 업데이트할 때는 메뉴바에서 앱을 먼저 종료한 뒤 같은 명령 실행
- 기존 앱을 지우지 않고 덮어쓰면 옛 파일이 남아 서명이 깨질 수 있음

## 사용법

노치에 포인터를 올리면 펼쳐지고, 빈 영역을 클릭하면 고정됨

| 조작 | 동작 |
|---|---|
| 노치에 포인터 올리기 | 펼침, 포인터가 나가면 닫힘 |
| 빈 영역이나 핀 버튼 클릭 | 펼친 상태로 고정하고 키보드 포커스를 받음 |
| 파일을 노치로 끌기 | 파일 보관함에 추가, 원본은 제자리에 유지 |
| ⌘1 ~ ⌘9, ⌘0 | 고정한 상태에서 탭 전환 |
| Esc 또는 바깥 클릭 | 고정한 패널을 닫음 |
| 메뉴바 아이콘 | 노치 펼치기·숨기기, 로그인 시 실행, 설정, 종료 |

### 권한

권한은 해당 기능을 처음 쓸 때만 묻고, 거부해도 나머지 기능은 그대로 동작, 홈 탭은 권한을 묻지 않음

| 권한 | 쓰는 곳 | 묻는 때 |
|---|---|---|
| 자동화(Spotify) | 음악 | Spotify를 켜고 음악 탭을 펼칠 때 |
| 캘린더 | 일정 | 일정 탭을 처음 펼칠 때 |
| 미리 알림 | 할 일 | 미리 알림 보기를 켤 때 |
| 알림 | 타이머, 일정 | 타이머를 처음 시작할 때, 캘린더를 허용한 뒤 일정 탭을 열 때 |
| 다른 앱에서 붙여넣기 | 클립보드 | "기록 시작"을 누를 때 |

### 데이터

모든 데이터는 `~/Library/Application Support/MyNotch`에만 저장

- 다른 사용자가 읽지 못하는 권한으로 저장하지만 암호화하지는 않음
- 클립보드는 비밀번호 관리자처럼 비밀로 표시된 내용과 제외 앱의 내용을 기록하지 않음
- 파일 보관함은 파일 위치만 기억하며 원본을 복사, 이동, 삭제하지 않음
- 네트워크는 앨범 커버 표시를 켰을 때만 사용, 기본값은 꺼짐

### Spotify 연결

Spotify를 켠 상태에서 음악 탭을 처음 열 때 macOS가 묻는 제어 권한을 허용하면 연결 완료

- 권한을 거부했다면 시스템 설정 > 개인정보 보호 및 보안 > 자동화에서 MyNotch의 Spotify 켜기
- Spotify는 직접 실행해야 하며, 꺼져 있어도 앱이 대신 실행하지 않음
- API 키와 로그인 불필요

### 로그인 시 실행

`/Applications`에 설치한 앱의 메뉴바 아이콘에서 "로그인 시 실행"을 켜면 설정 완료, 기본값은 꺼짐

- 켠 뒤 앱을 옮기거나 지우면 안 되므로 `build` 폴더의 앱에서는 켜지 않기
- 시스템 설정 > 일반 > 로그인 항목에서도 끌 수 있음
- 시스템 승인이 필요하면 메뉴에 안내 표시

## 알려진 제한

- Spotify 외 다른 음악 플레이어는 지원하지 않음
- 노치가 없는 화면에는 표시하지 않음
- 움직이는 GIF는 첫 장면만 변환
- 압축하지 않은 TIFF와 BMP는 뒷부분이 잘린 파일인지 알아내지 못함
- 볼륨과 밝기 키를 눌렀을 때 나오는 시스템 표시는 대체하지 않음
- 화면 공유 제외는 요청일 뿐이라 일부 녹화 앱에는 노치가 보일 수 있음
- hover로만 펼친 상태에서는 Esc가 동작하지 않음([ADR-001](Docs/ADR/ADR-001-notch-panel.md))

## 테스트

노치가 있는 Mac의 로그인 세션에서 아래 명령 실행

```bash
xcodebuild -scheme MyNotch -destination 'platform=macOS' -derivedDataPath build test
```

- 패널 테스트는 다른 환경에서 통과하지 않음
- 실행 중 잠깐 키보드 포커스를 가져감

디자인을 확인할 때는 폴더를 지정해 모듈 화면을 PNG로 저장

```bash
TEST_RUNNER_MYNOTCH_GALLERY=/tmp/mynotch-gallery xcodebuild -scheme MyNotch -destination 'platform=macOS' -derivedDataPath build test
```

## 서명

기본값은 ad-hoc이며 별도 설정 없이 빌드 가능

ad-hoc 서명은 다시 빌드하면 Spotify 권한을 다시 물을 수 있음

빌드마다 같은 인증서로 서명하려면 `Config/Local.xcconfig`를 만들어 아래 내용 입력

```text
CODE_SIGN_IDENTITY = Apple Development
DEVELOPMENT_TEAM = <팀 ID>
```

이 파일은 Git에서 제외됨

- 유료 Apple Developer Program 가입 없이 서명
- 인증서로 서명하면 다시 빌드해도 macOS가 같은 앱으로 볼 조건이 유지됨, 권한 창이 다시 뜨지 않는지는 확인 전
- 인증서가 만료되어 새로 발급받으면 권한을 다시 물을 수 있음(미확인)

## 브랜치 전략

작업은 `develop`에 PR로 모으고, 직접 써 보고 확인한 버전만 `main`에 병합

| 브랜치 | 용도 |
|---|---|
| `main` | 실사용까지 확인한 버전, `develop`에서 PR로만 병합 |
| `develop` | 다음 버전을 모으는 곳, 항상 빌드되고 테스트를 통과해야 함, 직접 커밋하지 않음 |
| `feature/<module>-<task>` | 체크박스 하나 또는 작은 연관 작업 묶음, 예: `feature/core-notch-spike` |
| `fix/<module>-<task>` | 버그 수정 |

1. `develop`에서 브랜치 생성
2. 빌드와 테스트를 통과시키고 PR을 열어 `develop`에 병합한 뒤 브랜치 삭제
3. 실제로 써 보고 확인한 항목만 개발 계획에 체크
4. 마일스톤을 확인하면 `develop`을 PR로 `main`에 병합하고 태그 추가, 예: `v0.1.0`, `v0.3.0-mvp`

커밋 메시지 형식: `feat(core): ...`, `fix(clip): ...`, `docs: ...`

## 문서

- [PRD](Docs/PRD.md): 요구 사항
- [개발 계획](Docs/DEVELOPMENT_PLAN.md): 마일스톤과 작업 체크리스트
- [ADR-001](Docs/ADR/ADR-001-notch-panel.md): 노치 패널을 직접 구현한 이유와 제약
- [ADR-002](Docs/ADR/ADR-002-spotify.md): Spotify 연동 방식과 제약
- [ADR-003](Docs/ADR/ADR-003-signing-login.md): 로컬 서명과 로그인 시 실행 방식
- [ADR-004](Docs/ADR/ADR-004-modules-storage.md): 모듈 구조, 저장 방식, 클립보드 개인정보 보호
- [ADR-005](Docs/ADR/ADR-005-design.md): 펼친 노치의 화면 구성과 참고한 범위
