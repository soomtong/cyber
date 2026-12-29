# 표준 모듈 페이지 `docs/std/` (2026-12-29)

## 배경

함수 설명은 `docs/api.json`(`cyber doc --api`)에, 긴 사용법은 `docs.md`의 "Builtin modules."에 있었다. 매뉴얼은 작업 주제별로
나뉘어 있어 "이 모듈은 무엇에 쓰고 어디서 틀리기 쉬운가"를 한곳에서 볼 수 없었다. `examples/`의 실제 코드와도 이어져
있지 않았다.

## 결정

사용자가 고른 방향은 모듈마다 한 장, 전체 모듈이다. 그 뒤 웹 페이지에도 보이기를 요청했다.

- `docs/std/<module>.md`를 모듈마다 둔다. `libc`는 `os`가 쓰는 내부 바인딩이라 뺀다.
- 페이지는 입구다. 긴 설명은 매뉴얼에, 전체 시그니처는 `cyber doc --api`에 두고 연결한다.
- 절은 용도, `API`, `Gotchas`, `Real programs`, `See also`다. 본문은 영어다.
- `cyber doc --std [module]`이 내장한 페이지를 출력한다. 목록은 `docs/std/pages.zig`다. `--api`처럼 옵션으로 두었다.
  `cyber doc <id>`의 id는 매뉴얼의 anchor라서 `/`나 `.`이 지워져 `std/os` 같은 이름을 쓸 수 없다.
- 사이트는 `docs/gen-docs.cy`가 매뉴얼과 같은 렌더러로 `docs/std-html/`을 만들고 배포가 `std/`로 옮긴다. 페이지의 링크는
  GitHub에서도 되는 상대 경로로 쓰고, 생성기가 `.md`를 `.html`로, 저장소 파일을 GitHub 주소로 바꾼다.

## 검사

`src/tools/check_std_docs.py`(`task docs:check`)가 확인한다.

- 모듈마다 페이지, 색인의 링크, `pages.zig`의 항목이 있다.
- `cy` 블록은 `cyber check`를 통과한다. `use test`가 있는 블록은 실행도 한다. 그래서 gotcha는 되도록 assert가 있는 블록으로
  보인다.
- "From [파일](경로):" 바로 뒤의 블록은 발췌다. 그 파일에 그대로 있어야 한다. 예제를 고치면 검사가 알려 준다.

블록 밖의 서술은 검사하지 않는다. std의 동작을 바꾸면 그 모듈의 페이지도 같은 커밋에서 고친다.
