# MyNotch — Development Plan

> v0.1 · PRD.md 연계 · 개인용 macOS 앱 · 1인 개발

## 1. 개발 전략

P0를 먼저 완성하여 매일 사용할 수 있는 앱을 만든 후, 모듈 단위로 확장한다. 예상 기간은 주당 8~12시간 투입을 가정한 계획값이며 실제 구현 난이도에 따라 변경한다. AI API, 백엔드, 상용 배포 작업은 제외한다.

## 2. 마일스톤

| 기간 | 버전 | 작업 | 완료 기준 |
|---|---|---|---|
| 1주 | Spike | 기기·OS 확인, 노치 패널, 음악 연동, 권한 실험 | 핵심 기술 가능성 및 대체안 문서화 |
| 2~3주 | v0.1 | Core, 모듈 계약, 설정, 이벤트 중재 | 패널 안정 동작 및 모듈 토글 |
| 4~5주 | v0.2 | File Shelf, Clipboard, Battery | 파일·텍스트 일상 사용 및 데이터 유지 |
| 6~7주 | v0.3 MVP | 음악, 타이머, Quick Notes, QA | P0 완료, 7일 실사용 시작 |
| 8~10주 | v0.4 | 캘린더, 할 일, PDF, 이미지, 시스템 제어 | P1 주요 도구 통합 |
| 11~13주 | v0.5 | Workspace, Context-aware, Launcher | 프로필 실행 및 앱별 UI 전환 |
| 14~16주 | v0.6 | 개발·연구 모듈 | Git/포트/SSH/논문/LaTeX 연동 |
| 17~19주 | v0.7 | 사용 시간, 습관, 예산, 리포트 | 로컬 집계 및 내보내기 |
| 20~22주 | v1.0 | 자동화, 안정화, 문서화 | 안전한 규칙 실행 및 회귀 테스트 |
| 이후 | vNext | 실험 기능 | 실제 필요에 따라 별도 계획 |

MVP 약 7주(56~84시간), 전체 핵심 확장 약 22주(176~264시간) 계획. 전체 기능 동등 구현을 보장하는 일정은 아니다.

## 3. Sprint backlog

### Sprint 0 — 기술 검증 (1주)
- [x] S0-01: sw_vers, Xcode 버전, 화면 안전 영역, 노치 좌표 확인.
- [x] S0-02: SwiftUI + NSPanel 최소 앱 생성; hover/click/Esc 및 focus 검증.
- [x] S0-03: DynamicNotchKit 사용 vs 직접 구현 비교; 라이선스와 지원 OS 확인 후 ADR 작성.
- [x] S0-04: 실제 음악 플레이어의 메타데이터·재생 제어 가능성 검증; 불가 시 해당 기능을 후순위로 이동.
- [ ] S0-05: 로컬 서명, 로그인 실행, TCC 권한 흐름 확인. _(로컬 인증서 Debug·Release designated requirement 일치, `Info.plist` TCC 문구 3종·`LSUIElement`, `codesign --verify --strict`, `LoginItemTests` 확인 완료. 로그인 후 자동 실행·시스템 설정 토글·재설치 후 권한 유지의 OS 수동 확인은 [ADR-003](ADR/ADR-003-signing-login.md)·[USAGE_LOG.md](USAGE_LOG.md)에서 진행)_
- [x] S0-06: 저장소 생성, 테스트 타깃, README, PRD 및 계획 추가.

### Sprint 1 — Core (2~3주)
- [ ] S1-01 CORE-01: ScreenGeometryService 및 NSPanel 배치. _(구현 및 자동 테스트 완료, 실사용 확인 전)_
- [ ] S1-02 CORE-02: NotchStateMachine, hover debounce, Escape, 포커스 정책. _(구현 및 자동 테스트 완료, 실사용 확인 전)_
- [ ] S1-03 CORE-03: ModuleRegistry, 모듈 활성화 및 정렬 저장. _(구현 및 자동 테스트 완료, 실사용 확인 전)_
- [ ] S1-04 CORE-05: EventBus 및 우선순위/만료 정책. _(구현 및 자동 테스트 완료, 실사용 확인 전)_
- [ ] S1-05 CORE-04: 설정 창, 메뉴바, 종료 및 로그인 옵션. _(구현 및 자동 테스트 완료, 실사용 확인 전)_
- [ ] S1-06: 화면 변경·전체화면·절전 복귀 smoke test. _(자동화 smoke test 통과: `NotchTests` 화면 변경·전체화면·숨김·`didWake`, `TimerTests`·`UsageTests`·`LifeTests`·`AutomationTests` 절전/시각 복구. 실제 다중 모니터·Spaces·덮개 절전 수동 확인 전)_

### Sprint 2 — Daily utilities (4~5주)
- [ ] S2-01 FILE-01: 파일 드롭, Shelf 저장, Finder 열기, 드래그 아웃. _(구현 및 자동 테스트 완료, 실사용 확인 전)_
- [ ] S2-02 CLIP-01: NSPasteboard changeCount 기반 기록, 검색 및 복사. _(구현 및 자동 테스트 완료, 실사용 확인 전)_
- [ ] S2-03 CLIP-03: 보존 기간, 최대 개수, 제외 앱, 기록 중지, 삭제. _(구현 및 자동 테스트 완료, 실사용 확인 전)_
- [ ] S2-04 SYS-01: 전원 상태 이벤트 및 배터리 위젯. _(구현 및 자동 테스트 완료, 실사용 확인 전)_
- [ ] S2-05: 파일 유실·중복·권한 오류·대용량 입력 테스트. _(구현 및 자동 테스트 완료, 실사용 확인 전)_

### Sprint 3 — MVP (6~7주)
- [ ] S3-01 MED-01: 검증된 플레이어 adapter 및 재생 제어. _(구현 및 자동 테스트 완료, 실사용 확인 전)_
- [ ] S3-02 PROD-01: 타이머 상태 모델, 알림, 절전 복귀 보정. _(구현 및 자동 테스트 완료, 실사용 확인 전)_
- [ ] S3-03 PROD-02: Quick Notes CRUD 및 검색. _(구현 및 자동 테스트 완료, 실사용 확인 전)_
- [ ] S3-04: P0 모듈 간 우선순위 충돌 테스트. _(구현 및 자동 테스트 완료, 실사용 확인 전)_
- [ ] S3-05: idle CPU/RSS 측정, 8시간 soak test, 재시작 및 데이터 검증. _(16모듈 Release 10분 유휴 측정 완료: CPU 평균 `0.06%`, 메모리 마지막 `63MB`/최대 `78MB`, 비정상 종료 `0건`, 로그 `~/Library/Logs/MyNotch/soak-20261225-171148.csv`. 3회 재시작·백업/복원 `StabilityTests` 통과. 8시간 연속 실행은 `Scripts/soak.sh 480 60`으로 진행 예정)_
- [ ] S3-06: 로컬 Release 빌드 설치 및 7일 실사용 기록. _(`/Applications/MyNotch.app` Release 빌드 설치 및 서명 검증 완료. 7일 실사용 기록은 [USAGE_LOG.md](USAGE_LOG.md)에서 진행 예정)_

### Sprint 4 — Utility expansion (8~10주)
- [ ] EventKit 캘린더 및 선택적 Reminders; 권한 거부 fallback. _(구현 및 자동 테스트 완료, 실사용 확인 전)_
- [ ] PDFKit 병합/분할/회전/추출; 이미지 변환 및 Vision OCR. _(구현 및 자동 테스트 완료, 실사용 확인 전)_
- [ ] UTType 기반 Smart Drop Zone; 출력 파일 충돌 및 취소 처리. _(구현 및 자동 테스트 완료, 실사용 확인 전)_
- [ ] CoreAudio 장치 선택, 시스템 리소스, Keep Awake. _(구현 및 자동 테스트 완료, 실사용 확인 전)_
- [ ] 데드라인, 스니펫, 테마; 전체화면/화면 공유 숨김 정책 검증. _(구현 및 자동 테스트 완료, 실사용 확인 전)_

### 추가 요청 (2026-12-25)
- [ ] 노치 화면 디자인 개편([ADR-005](ADR/ADR-005-design.md)). _(구현 및 갤러리 PNG 확인 완료, 실사용 확인 전)_
- [ ] 홈 탭: 음악, 타이머, 일정, 할 일, 시스템, 사용 기록, 생활 요약 카드. _(구현 및 갤러리 PNG 확인 완료, 실사용 확인 전)_

### Sprint 5 — Workspace (11~13주)
- [ ] WorkspaceProfile CRUD 및 앱·URL·폴더 실행. _(구현·자동 테스트·갤러리 확인 완료, PR #10 병합, 실사용 확인 전)_
- [ ] NSWorkspace 활성 앱 이벤트 → Bundle ID 기반 위젯 매핑. _(구현·자동 테스트 완료, PR #10 병합. 유휴 폴링 없이 펼칠 때 확인하는 방식 채택)_
- [ ] 수동 고정 및 자동 전환 일시 중지. _(구현·자동 테스트 완료, PR #10 병합, 실사용 확인 전)_
- [ ] 검색형 Launcher 및 단축키 등록. _(구현·자동 테스트·갤러리 확인 완료, PR #10 병합, 실사용 확인 전)_
- [ ] Accessibility 창 배치 실험; 실패 시 앱 실행만 지원. _(구현·자동 테스트 완료, PR #10 병합, 실제 앱·다중 모니터 수동 확인 전)_

### Sprint 6 — Developer / Research (14~16주)
- [ ] ProcessService: executable allowlist, arguments, timeout, cancellation, redacted logs. _(구현·자동 테스트 완료, PR #10·#11 병합, 실사용 확인 전)_
- [ ] Git 읽기 전용 상태, 포트 조회, 터미널 및 SSH 바로가기. _(구현·자동 테스트·갤러리 확인 완료, PR #11 병합, 실사용 확인 전)_
- [ ] Docker 설치 여부 및 상태 조회. _(구현·자동 테스트·갤러리 확인 완료, PR #11 병합, 실사용 확인 전)_
- [ ] 연구 프로젝트, 논문 PDF 및 Zotero 링크, 학회 데드라인. _(구현·자동 테스트·갤러리 확인 완료, PR #11 병합, 실사용 확인 전)_
- [ ] 로컬 LaTeX 빌드 로그 및 오류 상태. _(구현·자동 테스트·갤러리 확인 완료, PR #11 병합, 실제 TeX 도구 수동 확인 전)_

### Sprint 7 — Personal analytics (17~19주)
- [ ] 활성 앱 세션 및 idle 감지; 추적 제외 목록. _(구현·자동 테스트·갤러리 확인 완료, PR #12 병합, 실사용 확인 전)_
- [ ] 일일/주간 리포트, CSV 내보내기. _(구현·자동 테스트·갤러리 확인 완료, PR #12 병합, 실사용 확인 전)_
- [ ] 습관 체크, 수동 예산·구독 관리, 운동 타이머. _(구현·자동 테스트·갤러리 확인 완료, PR #12 병합, 실사용 확인 전)_
- [ ] 데이터 보존 및 삭제 정책 검증. _(구현·자동 테스트 완료, PR #12 병합, 실사용 확인 전)_

### Sprint 8 — Automation / stabilization (20~22주)
- [ ] typed trigger/action 모델, 시간·앱·파일·기기 이벤트 연결. _(구현·자동 테스트·갤러리 확인 완료, 실사용 확인 전)_
- [ ] 규칙 편집 UI, dry-run, cooldown, 중복 실행 방지. _(구현·자동 테스트·갤러리 확인 완료, 실사용 확인 전)_
- [ ] 사용자 등록 스크립트, timeout, 취소, 위험 작업 확인. _(구현·자동 테스트·갤러리 확인 완료, 실사용 확인 전)_
- [ ] 자동화 전체 중지, 오류 복구, 실행 이력. _(구현·자동 테스트·갤러리 확인 완료, 실사용 확인 전)_
- [ ] 전체 회귀 테스트, 데이터 백업/복원, 사용 문서 및 v1.0 태그. _(전체 회귀 테스트·백업/복원·3회 재시작 테스트·ADR-006·README·USAGE_LOG 작성 완료. 실사용 확인 후 `main` 병합 및 `v1.0.0` 태그 예정)_

### v1.1 (2026-12-26)
자세한 범위와 완료 기준은 [V1_1_PLAN.md](V1_1_PLAN.md)에 있다. 모두 실사용 확인 전이며, 직접 확인할 항목은 이슈 #17에 모은다.

- [ ] CORE-06 노치 없는 화면의 알약 패널. _(구현 및 자동 테스트 완료, PR #52)_
- [ ] SYS-04 볼륨 HUD와 단축키. _(구현 및 자동 테스트 완료, PR #51. 밝기는 공개 API가 없어 제외)_
- [ ] SYS-05 외장 볼륨 추출, 디스플레이 정보, Bluetooth 배터리와 연결. _(구현 및 자동 테스트 완료, PR #47)_
- [ ] FILE-05 ZIP, 영상, 오디오, GIF 변환. _(구현 및 자동 테스트 완료, PR #49)_
- [ ] FILE-06, FILE-07 폴더 정리, 최근 스크린샷, 공유. _(구현 및 자동 테스트 완료, PR #46. 스크린샷 주석은 macOS 마크업을 쓰므로 만들지 않음)_
- [ ] MED-01 Apple Music, 접힌 노치의 커버, 셔플, 반복, 앱 볼륨. _(구현 및 자동 테스트 완료, PR #48)_
- [ ] WORK-05 앱별 단축키와 북마크, 실행기 계산과 환산. _(구현 및 자동 테스트 완료, PR #48)_
- [ ] 클립보드 색상, QR, 서식 지우기. arXiv 등록과 작업 완료 알림. 집중 소리. _(구현 및 자동 테스트 완료, PR #48)_
- [ ] 카메라 미러와 마이크 음소거. _(구현 및 자동 테스트 완료, PR #50)_

## 4. 의존성 및 구현 순서

```text
Screen geometry → Panel → State machine → Module registry → UI modules
Storage + Privacy → Clipboard / Shelf / Notes / Timer
Permissions → Calendar / Window management
File services → Smart Drop Zone / Research PDF
Context events → Workspace / App usage → Reports
Process service + Event bus → Developer tools → Automation
```

Core와 Storage가 안정되기 전에는 대규모 기능 확장을 시작하지 않는다. P3 기능(가사, 시스템 HUD 완전 대체, 범용 에이전트 연동 등)은 별도 spike 후 채택한다.

## 5. 테스트 계획

| 테스트 | 검증 내용 |
|---|---|
| Unit | 상태 전환, 이벤트 우선순위, 타이머 경과 계산, 파일명 충돌, 규칙 cooldown |
| Integration | 로컬 DB 재시작, 파일 드롭, 클립보드, 플레이어 adapter, 권한 거부 |
| UI | hover/click/Esc, 키보드 탐색, 모듈 토글, 설정 변경 |
| Manual | 메뉴바 겹침, Spaces, 전체화면, 외부 모니터, 절전/복귀, 로그인 실행 |
| Performance | idle CPU/RSS 10분 측정, hover latency, 8시간 실행 |
| Safety | 원본 보존, 민감 데이터 제외, 자동화 dry-run, timeout, 중복 실행 |
| Offline | 네트워크 차단 상태에서 P0 기능 사용 |

### Definition of Done

- PRD의 해당 ID와 수용 기준을 충족한다.
- 성공/실패/권한 거부/취소 상태가 처리된다.
- 관련 테스트가 통과하고 기존 P0 기능에 회귀가 없다.
- 로컬 데이터 손실 및 불필요한 외부 전송이 없다.
- README 또는 기능별 문서에 사용법과 알려진 제한을 기록한다.

## 6. 저장소 및 개발 운영

- main: 실사용까지 확인한 버전. develop에서만 병합.
- develop: 다음 버전을 모으는 브랜치. feature/<module>-<task> 단위 작업 후 PR로 병합.
- 커밋 예시: feat(core): implement notch state machine.
- 태그: v0.1.0, v0.2.0, v0.3.0-mvp, v1.0.0.
- DerivedData, 빌드 산출물, 사용자 DB, 클립보드 기록, 토큰 및 개인 경로 설정은 Git 제외.
- ADR: 노치 라이브러리, 저장소, 권한, 음악 연동, 자동화 안전 정책을 기록.
- 로컬 빌드 검증 예시(프로젝트/스킴 생성 후 이름 확인):

```bash
xcodebuild -list
xcodebuild -scheme MyNotch -configuration Debug -destination 'platform=macOS' build
xcodebuild -scheme MyNotch -destination 'platform=macOS' test
```

실제 프로젝트가 아직 생성되지 않았으므로 위 명령은 예정된 예시이며 실행 검증되지 않았다.

## 7. 코딩 에이전트 작업 지침

PRD.md와 DEVELOPMENT_PLAN.md를 먼저 읽고, 현재 Sprint의 체크박스 한 개 또는 작은 연관 작업 묶음만 구현한다. 구현 전 수정 파일·API 가용성·테스트 계획을 제시한다. 공개 macOS API를 우선하고 비공개 API나 유료 서비스가 필요하면 자동 도입하지 말고 대체안과 제약을 기록한다. 사용자 승인 없이 다음 Sprint로 범위를 확대하지 않는다. 작업 후 빌드/테스트 결과, 변경 파일, 남은 이슈를 기록하고 검증된 항목만 체크한다.

## 8. 최초 실행 작업

1. 실제 Mac에서 Xcode 및 macOS 버전 확인.
2. SwiftUI macOS App 프로젝트 생성(MyNotch 가칭), 고정 Bundle ID 설정.
3. Core/NotchEngine에 NSPanel 기반 최소 노치 UI 구현.
4. Idle ↔ Expanded 전환과 메뉴바 충돌 여부 검증.
5. 결과를 ADR-001에 기록하고 Sprint 1 착수.

## 9. 계획 조정 기준

MVP 기간이 초과될 경우 음악 연동의 복잡한 부분, 외형 커스터마이징, 외부 화면 대응을 후순위로 이동한다. 파일 보존, 클립보드 프라이버시, 타이머 정확성, 안정성은 축소하지 않는다. 사용하지 않는 모듈은 추가 개발하지 않는다. AI 기능은 명시적으로 재검토하기 전까지 제외한다.
