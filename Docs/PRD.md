# MyNotch — Product Requirements Document

> v0.1 · 2026-12-25 · Draft · 개인용 macOS Native Utility

## 1. 제품 정의

MyNotch(가칭)는 MacBook의 물리적 노치 주변을 활용하여 시스템 제어, 파일 처리, 생산성, 개발 및 연구 작업을 하나의 상시 접근형 인터페이스로 통합하는 개인용 앱이다. Notchy(https://notchy.dev/)를 기능 및 인터랙션 벤치마크로 삼되, 모든 기능을 복제하기보다 실제 개인 사용 빈도에 따라 구현한다.

### 목표
- 앱 전환 없이 자주 사용하는 작업을 1~2회의 조작으로 수행한다.
- 로컬 우선, 오프라인 우선, 지속적인 유료 API 비용 0원을 유지한다.
- 본인의 연구·개발 환경에 최적화하고 모듈별 활성화 및 설정을 지원한다.
- 노치가 작업을 방해하지 않도록 기본적으로 축소 상태를 유지한다.

### 비목표
- App Store 출시, 상용 배포, 결제, 계정, 다중 사용자, 클라우드 동기화.
- LLM API, AI Agent 오케스트레이션, 유료 백엔드, 플러그인 마켓플레이스.
- 모든 macOS 버전 및 하드웨어 지원. 본인 기기를 우선한다.
- Notchy의 소스·브랜드·디자인 자산 복제.

## 2. 사용자 및 사용 시나리오

단일 사용자: 연구와 소프트웨어 개발을 병행하는 MacBook 사용자.

| 상황 | 기대 동작 |
|---|---|
| 문서 작성 중 | 음악 제어, 클립보드 검색, 타이머 확인 |
| PDF 다운로드 | 노치에 드롭해 보관하거나 병합·분할 |
| 연구 시작 | Research 프로필을 선택해 지정 앱·폴더 실행 |
| 개발 시작 | Git 상태, 로컬 포트, 터미널 바로가기 표시 |
| 회의 직전 | 다음 일정 확인, 회의 링크 실행, 메모 작성 |
| 하루 종료 | 집중 시간 및 작업 완료 현황 확인 |

## 3. 제품 원칙 및 범위

P0 = 최초 실사용 MVP, P1 = 핵심 확장, P2 = 개인 특화, P3 = 실험/보류. 아래 목록은 제안 범위이며 Notchy의 현재 기능 전체를 검증한 결과가 아니다. MVP는 P0만 포함한다.

## 4. 기능 요구사항

| ID | 우선순위 | 기능 | 요구사항 및 수용 기준 |
|---|---|---|---|
| CORE-01 | P0 | 노치 위치 | NSScreen 안전 영역을 기준으로 실제 노치 주변에 패널 배치; 메뉴바와 겹침 및 화면 변경 검증 |
| CORE-02 | P0 | 상태 전환 | Idle/Compact/Expanded/Drop 상태; hover/click/Esc로 전환; 포커스 불필요 시 기존 앱 유지 |
| CORE-03 | P0 | 모듈 관리 | 모듈 활성화·비활성화·순서 변경; 재시작 후 설정 유지 |
| CORE-04 | P0 | 설정 및 실행 | 메뉴바 설정, 종료, 로그인 시 실행 옵션; Dock 표시 여부 선택 |
| CORE-05 | P0 | 이벤트 중재 | 드롭·사용자 조작·상태 알림의 우선순위 처리; 자동 확장 억제 및 알림 만료 |
| CORE-06 | P1 | 화면 대응 | 외부 모니터, Spaces, 전체화면, 화면 공유 시 숨김 설정; 미지원 감지 시 수동 숨김 제공 |
| CORE-07 | P1 | 외형 | 크기, 색상, 애니메이션 속도, hover 지연 설정 |
| MED-01 | P0 | 음악 제어 | 선택한 플레이어의 제목·아티스트·재생/정지·이전/다음; 연동 실패 시 명확한 상태 표시 |
| MED-02 | P1 | 앨범 아트 | 제공되는 로컬 또는 플레이어 메타데이터 표시 |
| MED-03 | P1 | 오디오 제어 | 출력 장치 선택 및 볼륨 조절; 지원 장치만 제어 |
| MED-04 | P3 | 가사·스펙트럼·앱별 믹서 | 로컬 가사 및 허용된 오디오 캡처 기반 검토; 유료 가사 API 제외 |
| SYS-01 | P0 | 배터리 | 잔량·충전 여부 표시; 전원 연결 변경 시 갱신 |
| SYS-02 | P1 | 리소스 | CPU·메모리·네트워크 속도 표시; 샘플링 간격 조절 |
| SYS-03 | P1 | Keep Awake | 사용자 지정 시간 동안 절전 방지; 종료 시 assertion 해제 |
| SYS-04 | P1 | 볼륨/밝기 HUD | 앱 자체 제어 HUD 우선; 시스템 HUD 대체 가능성 별도 검증 |
| SYS-05 | P2 | 디스플레이·외부 장치 | 연결 상태 및 안전한 추출; 밝기 제어는 장치 지원 여부에 따름 |
| SYS-06 | P3 | 센서·팬·키보드 백라이트 | 공개 API 제한으로 보류; 팬 제어는 기본 범위 제외 |
| FILE-01 | P0 | File Shelf | 파일 드롭·목록·Finder 열기·다른 앱으로 드래그; 원본 이동/삭제 금지 |
| FILE-02 | P1 | Smart Drop Zone | UTType에 따라 작업 메뉴 표시; 변환 결과는 별도 파일로 저장 |
| FILE-03 | P1 | PDF Tools | 병합·분할·회전·페이지 추출; 원본 보존 및 결과 열기 |
| FILE-04 | P1 | 이미지 도구 | PNG/JPEG 변환·리사이징·OCR; 결과 미리보기 |
| FILE-05 | P2 | 미디어·압축 | 영상/오디오 변환, GIF, ZIP 압축/해제; 외부 바이너리 선택 설치 |
| FILE-06 | P2 | 다운로드 정리 | 규칙 기반 분류; dry-run 및 충돌 처리, 자동 삭제 금지 |
| FILE-07 | P2 | 스크린샷·공유 | 최근 캡처 목록, 주석, 시스템 공유 시트; AirDrop 직접 자동화는 제외 |
| CLIP-01 | P0 | 클립보드 | 텍스트 기록, 검색, 복사, 삭제; 재시작 후 유지 |
| CLIP-02 | P1 | 스니펫·컬렉션 | 즐겨찾기, 그룹, 이미지 기록 옵션 |
| CLIP-03 | P0 | 프라이버시 | 기록 일시 중지, 앱 제외 목록, 보존 기간 및 최대 개수; 민감 정보 탐지는 보조 수단 |
| PROD-01 | P0 | 타이머 | Pomodoro·일반 타이머 시작/정지/재개; 절전 복귀 시 경과 시간 재계산 |
| PROD-02 | P0 | Quick Notes | 메모 생성·수정·검색; 로컬 저장 |
| PROD-03 | P1 | 캘린더 | EventKit 읽기 권한으로 다음 일정 표시; 회의 링크 열기 |
| PROD-04 | P1 | 할 일 | 로컬 체크리스트 및 선택적 Reminders 연동; 권한 거부 시 로컬 모드 |
| PROD-05 | P1 | 데드라인 | 날짜·프로젝트별 D-day, 완료 처리 |
| PROD-06 | P2 | 시간 추적 | 활성 앱 및 유휴 시간 기반 사용 시간 집계; 콘텐츠·키 입력 수집 금지 |
| PROD-07 | P2 | 리포트 | 일일/주간 집중 시간·완료 업무·앱 사용 시간 집계 |
| WORK-01 | P1 | Workspace | 앱·폴더·URL·선택적 윈도우 위치를 프로필에 저장하고 실행 |
| WORK-02 | P1 | Context-aware | 활성 앱 Bundle ID 기반 위젯 매핑; 수동 고정 가능 |
| WORK-03 | P1 | Launcher | 앱·폴더·URL·사용자 등록 명령 검색 및 실행 |
| WORK-04 | P2 | Window Manager | Accessibility 권한으로 창 위치/크기 저장·복원; 실패 항목 표시 |
| WORK-05 | P2 | 단축키·북마크 | 앱별 사용자 정의 단축키 및 링크 관리 |
| DEV-01 | P2 | Git | 지정 저장소의 브랜치·dirty 상태·최근 커밋; 읽기 전용 |
| DEV-02 | P2 | Port Manager | 로컬 포트 및 프로세스 표시; 종료는 명시적 확인 후 |
| DEV-03 | P2 | Terminal/SSH | 지정 경로 터미널 열기, 등록한 SSH 명령 실행; 비밀번호 저장 금지 |
| DEV-04 | P2 | Docker | 로컬 Docker CLI 상태 조회; 설치되지 않으면 비활성화 |
| DEV-05 | P3 | CLI Agent Monitor | 기존 에이전트의 로컬 이벤트/로그만 선택 연동; 추가 API 호출 없음 |
| RES-01 | P2 | 연구 프로젝트 | 연구별 폴더·문서·마감일·아이디어 메모 연결 |
| RES-02 | P2 | 논문 관리 | PDF Shelf 및 Zotero 링크/내보내기 연동; 원본 DB 직접 수정 금지 |
| RES-03 | P2 | LaTeX | 로컬 빌드 상태 및 오류 로그 표시; 설치된 도구만 사용 |
| LIFE-01 | P2 | 습관 | 일일 체크 및 주간 달성률 |
| LIFE-02 | P2 | 예산·구독 | 수동 지출·월 예산·정기 결제일 기록; 금융 API 미사용 |
| LIFE-03 | P2 | 운동 타이머 | EMOM/AMRAP/인터벌 프리셋; 의료·웨어러블 연동 제외 |
| AUTO-01 | P2 | 규칙 엔진 | 시간·앱 활성화·파일 변경·기기 이벤트 → 등록된 작업 실행 |
| AUTO-02 | P2 | 스크립트 | 명시적으로 등록한 로컬 스크립트만 실행; timeout, 결과 로그, 취소 |
| AUTO-03 | P2 | 안전장치 | 중복 실행 방지, cooldown, dry-run, 위험 작업 확인, 전체 비활성화 |

## 5. UX 및 인터랙션

- Idle: 실제 노치 주변을 검은색 패널로 연결; 불필요한 정보 노출 없음.
- Compact: 음악·타이머·배터리 등 우선순위가 높은 상태 한두 개 표시.
- Expanded: 클릭/hover로 모듈 탭 또는 카드 표시; 입력이 필요한 경우에만 키보드 포커스 획득.
- Drop: 파일 유형에 따른 작업 제공; 드롭 취소 시 기존 상태 복귀.
- Settings: 별도 창에서 모듈, 권한, 단축키, 외형, 데이터 보존 설정.
- 이벤트 우선순위: 직접 조작/드롭 > 오류 및 타이머 완료 > 상태 업데이트. 자동 확장은 기본 제한.
- 화면 공유 및 전체화면에서 민감한 콘텐츠가 노출되지 않도록 숨김 옵션 제공. 자동 감지는 검증 전 보장하지 않는다.

## 6. 비기능 요구사항

| 항목 | 제안 목표 및 검증 |
|---|---|
| 비용 | 필수 유료 서비스 0원; 네트워크 없이 P0 기능 사용 |
| 응답성 | hover 후 첫 UI 반응 p95 150ms 이하 목표; 실제 기기 측정 |
| 자원 | idle CPU 평균 1% 이하, RSS 150MB 이하 초기 목표; 10분 안정화 후 측정 |
| 안정성 | 8시간 상시 실행, 절전/복귀 5회, 재시작 3회에서 치명적 오류 없음 |
| 데이터 | 로컬 저장, 원본 파일 보존, 사용자 삭제 및 내보내기 지원 |
| 보안 | 최소 권한, 비밀번호·토큰 평문 저장 금지, 외부 전송 기본 비활성화 |
| 접근성 | 키보드 탐색, VoiceOver 레이블, Reduce Motion 설정 반영 |

수치 목표는 초기 제안이며 측정 후 조정한다. 실제 성능을 검증한 수치는 아니다.

## 7. 기술 설계

- Swift + SwiftUI: 모듈별 View 및 설정 화면.
- AppKit / NSPanel / NSScreen: 패널 위치, 화면 및 포커스 관리.
- Swift Concurrency / AsyncStream: 이벤트 전달; UI 변경은 MainActor.
- SwiftData(지원 OS 확인 후) 또는 SQLite: 메모, 타이머, 프로필, 규칙, 클립보드 메타데이터.
- UserDefaults: UI 및 모듈 설정. Keychain: 필요할 때만 비밀 저장.
- FileManager, UTType, PDFKit, Vision, Core Image, AVFoundation: 파일 처리.
- EventKit, NSWorkspace, IOKit, CoreAudio, Process: 일정·앱·전원·오디오·CLI 연동.
- Accessibility API: 선택적 윈도우 제어. 권한 거부 시 기능만 비활성화.
- 로컬 데이터 경로: ~/Library/Application Support/MyNotch/; 캐시는 ~/Library/Caches/MyNotch/.
- 배포: Xcode에서 로컬 빌드, 고정 Bundle ID와 일관된 로컬 서명 사용. 유료 Apple Developer Program 미가입. App Sandbox는 필요한 경우 비활성화하되 TCC 및 SIP는 유지한다.

### 구조

```text
MyNotch/
  App/                 # 앱 생명주기, DI, 설정 창
  Core/                # NotchEngine, EventBus, ModuleRegistry, Context
  Modules/             # Media, System, Files, Clipboard, Productivity,
                       # Workspace, Developer, Research, Personal, Automation
  Services/            # Storage, Permissions, Process, System, File
  UI/                  # Components, Themes, Animations
  Models/
  Tests/               # Unit, Integration, UI
  Docs/                # PRD, DEVELOPMENT_PLAN, ADR
```

모듈 계약: id, title, availability, compactView, expandedView, start/stop, settings. 이벤트는 typed enum으로 정의하고 각 모듈은 직접 다른 모듈의 내부 상태를 변경하지 않는다. 파일/CLI 작업은 백그라운드에서 수행하고 취소 가능하게 설계한다.

### 주요 데이터 모델

| 모델 | 핵심 필드 |
|---|---|
| ModulePreference | moduleID, enabled, order, configurationVersion |
| ClipboardItem | id, type, contentRef, createdAt, pinned, sourceApp? |
| ShelfItem | id, fileURL/bookmark, addedAt, displayName |
| TimerSession | id, kind, startedAt, duration, pausedAt, status |
| Note / Task | id, title, body, timestamps, status |
| WorkspaceProfile | id, name, appIDs, URLs, paths, windowFrames, moduleIDs |
| AppUsageSession | bundleID, start, end, idleDuration |
| AutomationRule | id, trigger, conditions, action, enabled, cooldown |
| ExecutionLog | ruleID, start, end, status, redactedError |

## 8. 위험 및 검증 필요 사항

- 물리적 노치 내부는 렌더링할 수 없다. 주변 패널을 사용한다.
- 범용 Now Playing 제어 및 시스템 HUD 대체는 공개 API만으로 완전 지원하기 어렵다. 첫 MVP는 선택한 플레이어에 대한 공식/허용된 연동으로 제한한다.
- 클립보드 기록은 민감한 정보가 포함될 수 있다. 기록 중지·제외·삭제·보존 정책을 필수로 한다.
- 앱별 오디오 믹싱, 팬, 밝기, 알림 미러링, 화면 공유 감지는 기기/OS별 기술 검증 전 확정하지 않는다.
- 로그인 실행, TCC 권한 유지, EventKit 권한은 로컬 서명 및 OS 환경에 따라 검증한다.
- 자동화는 임의 외부 명령 실행, 원본 삭제, 무확인 프로세스 종료를 기본 금지한다.

## 9. 성공 기준

P0 기능을 7일간 일상적으로 사용하고, 기존 작업 흐름에서 불필요한 앱 전환이 줄었는지 자체 기록한다. P0 수용 기준 및 비기능 테스트 통과, 데이터 손실 0건, 필수 구독 비용 0원일 때 MVP 완료로 판단한다.

## 10. 미결정 사항

실제 macOS 버전/기종, 음악 플레이어, 외부 모니터 사용 여부, 기본 단축키, 노치 프레임워크 채택 여부는 개발 시작 시 확인한다. 제품명과 우선순위는 가칭 및 제안이다. Notchy의 세부 기능·라이선스 및 각 API 가용성은 구현 전 재검증한다.
