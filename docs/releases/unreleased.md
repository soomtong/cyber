# 0.5.16 이후 변경 (미릴리스)

0.5.16(2026-12-24) 뒤 master에 들어간 변경을 커밋 순으로 모은다. 다음 릴리스 노트와 `docs/docs.md` 매뉴얼 갱신의
원본이다. 사용자에게 보이는 동작이 바뀌는 커밋은 여기에 바로 적고, 언어 규칙이면 `docs/docs.md`에도 같이 적는다. 전체
발견 이슈 표는 `docs/study/10-findings-register.md`에, 컴파일러 한계의 결정은
`docs/decisions/project_compiler_limits.md`에 있다.

## 문서 사이트 개편과 대화형 tour

- 문서 사이트에 첫 화면(`index.html`)이 생겼다. 매뉴얼은 `docs.html`이고, anchor가 붙은 옛 링크는 그리로 넘어간다.
- 매뉴얼과 API 페이지에 옆 목차, 제목과 본문 검색(`/`), 밝은 테마, 코드 복사와 "Playground에서 열기" 버튼을 넣었다.
  `<host>`처럼 꺾쇠가 든 인라인 코드가 화면에서 사라지던 것을 고쳤다.
- 대화형 튜토리얼 tour(`play/tour.html`)를 더했다. 수업 26개가 브라우저에서 돌고, 과제를 풀면 출력으로 판정한다.
  뒤쪽 절반은 주문 도메인을 타입으로 모델링한다(record · choice · newtype · error set · 의존성을 인자로).
- 매뉴얼 예제 가운데 0.5.16으로 컴파일되지 않던 11곳을 고쳤고, 장 머리에 배경 설명(`Background`) 12개를 더했다.
  "Threads."의 메모리 공유 서술을 실제 동작에 맞게 고쳤다.
- 도구: `task docs:check`(매뉴얼의 `cy` 블록을 기준선과 비교), `task tour:check`(tour 수업을 wasm에서 실행).
  결정은 `docs/decisions/project_docs_site.md`에 있다.
