# MyNotch

MacBook 노치 주변을 활용하는 개인용 macOS 유틸리티. 저장소 이름은 `notchy`, 앱 이름은 `MyNotch`(가칭)이다.

- [PRD](Docs/PRD.md)
- [개발 계획](Docs/DEVELOPMENT_PLAN.md)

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
