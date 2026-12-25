# MyNotch

MacBook 노치 주변을 활용하는 개인용 macOS 유틸리티. 저장소 이름은 `notchy`, 앱 이름은 `MyNotch`(가칭)이다.

- [PRD](Docs/PRD.md)
- [개발 계획](Docs/DEVELOPMENT_PLAN.md)

## 빌드와 테스트

macOS 27 이상, Xcode 27, 노치가 있는 MacBook이 필요하다.

```bash
xcodebuild -scheme MyNotch -destination 'platform=macOS' -derivedDataPath build build
xcodebuild -scheme MyNotch -destination 'platform=macOS' -derivedDataPath build test
open build/Build/Products/Debug/MyNotch.app
```

패널 테스트는 노치가 있는 Mac의 로그인 세션에서만 통과한다. 실행 중 잠깐 키보드 포커스를 가져간다.

서명 기본값은 ad-hoc이다. 빌드마다 같은 인증서로 서명하려면 `Config/Local.xcconfig`를 만든다. 이 파일은 Git에서 제외된다.

```text
CODE_SIGN_IDENTITY = Apple Development
DEVELOPMENT_TEAM = <팀 ID>
```

## 사용법

| 조작 | 동작 |
|---|---|
| 노치에 포인터 올리기 | 펼침. 포인터가 나가면 닫힘 |
| 클릭 | 펼친 상태로 고정하고 키보드 포커스를 받음 |
| Esc 또는 바깥 클릭 | 고정한 패널을 닫음 |
| 메뉴바 아이콘 | 앱 종료 |

알려진 제한: 실행 중에 화면 구성이 바뀌면 패널 위치가 갱신되지 않는다(S1-01, S1-06). hover로만 펼친 상태에서는 Esc가 동작하지 않는다([ADR-001](Docs/ADR/ADR-001-notch-panel.md)).

## 브랜치 전략

| 브랜치 | 용도 |
|---|---|
| `main` | 항상 빌드되고 실행되는 버전. 최초 커밋 이후 직접 커밋하지 않음 |
| `feature/<module>-<task>` | 체크박스 하나 또는 작은 연관 작업 묶음. 예: `feature/core-notch-spike` |
| `fix/<module>-<task>` | 버그 수정 |

1. `main`에서 브랜치를 만든다.
2. 빌드와 테스트를 통과시키고, 검증한 항목만 개발 계획에 체크한다.
3. PR을 열어 `main`에 병합하고 브랜치를 삭제한다.
4. 마일스톤을 끝내면 `main`에 태그를 단다. 예: `v0.1.0`, `v0.3.0-mvp`

커밋 메시지는 `feat(core): ...`, `fix(clip): ...`, `docs: ...` 형식을 쓴다.
