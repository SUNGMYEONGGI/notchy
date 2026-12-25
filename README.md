# MyNotch

MacBook 노치를 펼쳐 Spotify를 제어하는 개인용 macOS 유틸리티

저장소 이름은 `notchy`, 앱 이름은 `MyNotch`(가칭)

## 현재 되는 것

- 노치에 포인터를 올리거나 클릭해 패널 펼치기
- 펼친 패널에 Spotify 곡 제목과 아티스트 표시
- 이전, 재생/일시정지, 다음 버튼으로 Spotify 제어

## 실행 방법

아래 두 명령으로 빌드하고 실행

```bash
xcodebuild -scheme MyNotch -destination 'platform=macOS' -derivedDataPath build build
open build/Build/Products/Debug/MyNotch.app
```

필요 환경: macOS 27 이상, Xcode 27, 노치가 있는 MacBook

## 사용법

노치에 포인터를 올리면 펼쳐지고, 빈 영역을 클릭하면 고정됨

| 조작 | 동작 |
|---|---|
| 노치에 포인터 올리기 | 펼침, 포인터가 나가면 닫힘 |
| 빈 영역 클릭 | 펼친 상태로 고정하고 키보드 포커스를 받음 |
| 미디어 버튼 클릭 | Spotify 제어, 패널은 고정되지 않음 |
| Esc 또는 바깥 클릭 | 고정한 패널을 닫음 |
| 메뉴바 아이콘 | 앱 종료 |

### Spotify 연결

Spotify를 켠 상태에서 노치를 처음 펼칠 때 macOS가 묻는 제어 권한을 허용하면 연결 완료

- 권한을 거부했다면 시스템 설정 > 개인정보 보호 및 보안 > 자동화에서 MyNotch의 Spotify 켜기
- Spotify는 직접 실행해야 하며, 꺼져 있어도 앱이 대신 실행하지 않음
- API 키와 로그인 불필요

## 알려진 제한

- 실행 중에 화면 구성이 바뀌면 패널 위치가 갱신되지 않음(S1-01, S1-06)
- Spotify 외 다른 음악 플레이어는 지원하지 않음
- hover로만 펼친 상태에서는 Esc가 동작하지 않음([ADR-001](Docs/ADR/ADR-001-notch-panel.md))

## 테스트

노치가 있는 Mac의 로그인 세션에서 아래 명령 실행

```bash
xcodebuild -scheme MyNotch -destination 'platform=macOS' -derivedDataPath build test
```

- 패널 테스트는 다른 환경에서 통과하지 않음
- 실행 중 잠깐 키보드 포커스를 가져감

## 서명

기본값은 ad-hoc이며 별도 설정 없이 빌드 가능

빌드마다 같은 인증서로 서명하려면 `Config/Local.xcconfig`를 만들어 아래 내용 입력

```text
CODE_SIGN_IDENTITY = Apple Development
DEVELOPMENT_TEAM = <팀 ID>
```

이 파일은 Git에서 제외됨

## 브랜치 전략

`main`은 항상 실행 가능하게 유지하고, 작업은 브랜치에서 한 뒤 PR로 병합

| 브랜치 | 용도 |
|---|---|
| `main` | 항상 빌드되고 실행되는 버전, 최초 커밋 이후 직접 커밋하지 않음 |
| `feature/<module>-<task>` | 체크박스 하나 또는 작은 연관 작업 묶음, 예: `feature/core-notch-spike` |
| `fix/<module>-<task>` | 버그 수정 |

1. `main`에서 브랜치 생성
2. 빌드와 테스트를 통과시키고, 검증한 항목만 개발 계획에 체크
3. PR을 열어 `main`에 병합하고 브랜치 삭제
4. 마일스톤을 끝내면 `main`에 태그 추가, 예: `v0.1.0`, `v0.3.0-mvp`

커밋 메시지 형식: `feat(core): ...`, `fix(clip): ...`, `docs: ...`

## 문서

- [PRD](Docs/PRD.md): 요구 사항
- [개발 계획](Docs/DEVELOPMENT_PLAN.md): 마일스톤과 작업 체크리스트
- [ADR-001](Docs/ADR/ADR-001-notch-panel.md): 노치 패널을 직접 구현한 이유와 제약
- [ADR-002](Docs/ADR/ADR-002-spotify.md): Spotify 연동 방식과 제약
