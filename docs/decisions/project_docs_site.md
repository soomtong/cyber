# 문서 사이트 개편과 대화형 tour (2026-12-24)

문서 사이트(`https://soomtong.github.io/cyber/`)를 읽기 쉽게 고치고, playground 옆에 대화형 튜토리얼을 두었다.
브랜치는 `docs-site-upgrade`다.

## 구성

| 주소 | 원본 | 내용 |
| --- | --- | --- |
| `index.html` | `docs/home.html` | 첫 화면. 전에는 매뉴얼의 symlink였다. 매뉴얼 anchor가 붙은 옛 링크는 `docs.html`로 넘긴다 |
| `docs.html` | `docs/docs.md` + `docs/gen-docs.cy` | 매뉴얼. 한 페이지를 유지한다 |
| `api.html` | `src/builtins` · `src/std`의 `.cy` + `docs/api_template.html` | API |
| `play/index.html` | `examples/web-playground/` | playground |
| `play/tour.html` | `examples/web-playground/tour.*` | tour |

스타일과 스크립트는 `docs/style.css`와 `docs/site.js` 둘이고 `gen-docs.cy`가 두 페이지에 넣는다. `simple.css`와
`github-dark.min.css`는 지웠다. 색은 CSS 변수로 두고 어두운 테마와 밝은 테마를 함께 둔다. 처음에는 시스템 설정을
따르고, 고른 값은 localStorage `cyber-theme`에 남는다. tour와 첫 화면은 같은 변수 값을 각자 가진다(배포가 파일을
따로 복사하므로 공유하지 않았다).

## 결정

1. 매뉴얼은 한 페이지로 둔다. `docs.md`의 제목은 `cyber doc <id>`의 키이고 anchor를 가리키는 링크가 이미 있다.
   나누는 대신 옆 목차(장과 절, 지금 읽는 곳 표시)와 검색(제목과 본문)을 넣었다.
2. 생성기가 본문을 HTML로 escape한다. 전에는 `<host>`, `<dir>` 같은 인라인 코드가 태그로 읽혀 화면에서 사라졌다.
   md4c의 entity와 raw HTML 텍스트는 그대로 둔다.
3. 배경 설명은 인용문으로 쓴다: `> _Background._ ...`. 이미 쓰던 `> _Planned Feature_`와 같은 꼴이라 GitHub와
   `cyber doc`에서도 읽히고, 사이트는 첫 강조 글자를 보고 모양을 입힌다. 내용은 결정 문서와 `docs/history`에 근거가
   있는 것만 쓴다. upstream의 의도처럼 근거가 해석뿐인 것은 사실만 적는다.
4. 매뉴얼 예제는 기준선과 비교한다(`src/tools/check_doc_examples.py`, `task docs:check`). 매뉴얼의 `cy` 블록 703개 중
   283개는 조각이거나 오류를 보이는 예라서 컴파일되지 않는다. 그래서 실패 자체가 아니라 `docs/examples-baseline.tsv`와
   달라진 것을 본다. 표준 모듈의 `use`만 빠진 블록은 붙여서 다시 검사한다. URL import가 있는 블록은 건너뛴다.
5. tour의 원본은 Markdown 한 파일이다(`tour.md`). 페이지와 검사기가 같은 파서(`tour-parse.js`)를 쓴다. 검사기
   (`check-tour.mjs`, `task tour:check`)는 수업마다 시작 코드와 풀이를 wasm 빌드로 돌려 기대 출력과 비교하고, 배포
   workflow가 배포 전에 돌린다. 풀이 판정은 표준 출력을 기대 출력과 비교한다(줄 끝 공백과 마지막 줄바꿈은 무시).
6. tour의 예제는 주문을 받는 가게 하나를 도메인으로 삼고, Scott Wlaschin의 "Domain Modeling Made Functional" 방식으로
   쓴다(사용자 요청): record와 choice, newtype, 표현할 수 없는 잘못된 상태, smart constructor, `!`로 잇는 railway,
   단계마다 타입이 다른 workflow. effect system은 Cyber에 없으므로(`project_effect_native_notes.md`, 미착수) 의존성은
   인자로 받는 관례로 가르친다. "서명이 필요한 것 · 실패 · 결과를 말한다"까지만 쓰고, 컴파일러가 effect를 추적하지
   않는다는 점을 본문에 적었다.

## 검증에서 고친 매뉴얼 예제

0.5.16으로 컴파일되지 않던 예제 11곳을 고쳤다: `var v = ...` 둘, `@init_sequence` · `@init_record`(반환 타입과
`meta.init_type`의 필드), `@get`의 반환 타입, `if (x)`의 정수 조건, `for:` 둘(`while:`), `!` 없는 `read_file`,
`use c` 없는 `#[extern]` 둘. "Threads."의 "sharing memory safely"는 `project_spawn_globals.md`와 맞지 않아 고쳤다.

## 하지 않은 것

- 매뉴얼 본문 전체의 다시 쓰기. 2026-12-24에 `writing-guide.md` 기준으로 다듬은 직후다.
- `--> 출력` 주석과 실제 출력의 대조. 컴파일만 본다.
- playground 페이지의 밝은 테마. 위쪽 메뉴만 맞췄다.
- README의 Homepage · Playground 링크는 upstream 주소(`cyberscript.dev`)를 가리킨다. 바꾸지 않았다.
