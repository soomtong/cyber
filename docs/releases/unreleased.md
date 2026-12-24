# 0.5.16 이후 변경 (미릴리스)

0.5.16(2026-12-24) 뒤 master에 들어간 변경을 커밋 순으로 모은다. 다음 릴리스 노트와 `docs/docs.md` 매뉴얼 갱신의
원본이다. 사용자에게 보이는 동작이 바뀌는 커밋은 여기에 바로 적고, 언어 규칙이면 `docs/docs.md`에도 같이 적는다. 전체
발견 이슈 표는 `docs/study/10-findings-register.md`에, 컴파일러 한계의 결정은
`docs/decisions/project_compiler_limits.md`에 있다.

## 언어 서버(`cyber-lsp`)

- 완성 목록이 쓸 법한 이름부터 나온다. 전에는 이름순이라 `fn foo(s s`에서 `Scope`, `ScopeState`, `Slice_elem`이
  `str`보다 앞에 있었다. 이제 커서의 자리(타입, 값, 문장의 첫 단어, 멤버)와 이름의 출처, 그 이름이 스크립트에 쓰이는
  횟수로 순서를 정해 `sortText`로 보낸다. 횟수는 저장소의 예제에서 센 표(`src/lsp/rank_uses.zig`)다. 사용자가 무엇을
  고르는지는 기록하지 않는다. 예제의 이름을 첫 글자만 남기고 물었을 때 원하는 이름이 맨 앞에 온 비율이 18%에서 83%로
  올랐다(표를 만들 때 뺀 예제로 잰 값. 새로 짓는 이름처럼 목록에 없는 것은 셈에 넣지 않았다).
- 값 뒤의 `.`에 수신자가 없는 타입 함수(`str::from_utf8`)를 내지 않는다. 고르면 컴파일 오류였다(N-207).
- 주석과 문자열 안에서는 완성하지 않는다. `use ` 뒤에는 표준 모듈의 이름만 나온다(N-208). 탭으로 들여쓴 주석에서
  signature help가 나오던 것도 고쳤다.
- 범위의 끝(`xs[0..n`)에서 이름이 완성된다. 전에는 빈 목록이었다.

## 임베딩(C API)

- `CLItem`에 `origin`이 생겼다: 지역 변수(`CL_ORIGIN_LOCAL`), main 소스(`CL_ORIGIN_MAIN`), 다른
  모듈(`CL_ORIGIN_MODULE`), 내장(`CL_ORIGIN_BUILTIN`). 구조체의 크기가 바뀌므로 이 구조체를 쓰는 호스트는 새 `cyber.h`로
  다시 컴파일한다.
- `cl_vm_members_at`이 값에 대해서는 수신자가 없는 타입 함수, 타입, 상수, enum과 choice의 case를 주지 않는다. 타입
  이름에 물으면 전처럼 준다.

## 컴파일러

- `//`와 `/*`로 시작하는 주석에 고치는 법을 말한다: 'A comment starts with `--`, not `//`.' 식 뒤의 `//`는 Python의 정수
  나눗셈일 수도 있어 'To divide integers, use `/`, which rounds toward zero.'를 덧붙인다. 전에는 'Unknown token:
  slash.'나 'Expected an operand on the right.'였다.
- `x /*b`는 이제 오류다. 전에는 `x / (*b)`, 곧 포인터로 나누는 식으로 읽었다. 그 뜻이면 `x / *b`로 띄어 쓴다.
- REPL과 `persist_main` 세션에서 타입을 다시 선언한 뒤의 오류가 어느 쪽이 앞 입력의 타입인지 밝힌다. 전에는 'Expected
  type `P`, found `P`.'뿐이었다. 이제 'The expected `P` is from an earlier input. `P` was declared again since. Declare
  or make again what has the earlier one.'이 붙는다.
