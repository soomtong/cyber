# 0.5.4 이후 변경 (미릴리스)

0.5.4(2026-11-30) 뒤 master에 들어간 변경을 커밋 순으로 모은다. 다음 릴리스 노트와 `docs/docs.md` 매뉴얼 갱신의 원본이다.
사용자에게 보이는 동작이 바뀌는 커밋은 여기에 바로 적고, 언어 규칙이면 `docs/docs.md`에도 같이 적는다.
전체 발견 이슈 표는 `docs/study/10-findings-register.md`, 컴파일러 한계의 결정은 `docs/decisions/project_compiler_limits.md`.


## `error` set 타입 (2026-11-30)

호환성: 깨지는 변경. 컴파일되던 일부 코드가 컴파일 오류가 된다.

- `type E error:`로 오류 이름의 집합을 선언하고(`case Name` 줄), 결과 타입에 `E!T`로 붙인다. 집합은 정적 정보뿐이라
  `E!T`의 레이아웃 · 런타임 값은 `!T`와 같다. `A || B`는 두 집합의 합이고(같은 이름은 하나, 원소가 같은 집합은 같은 타입),
  별칭(`type LoadError = FsError || ParseError`)이나 괄호(`(A || B)!T`)로 쓴다. 괄호 없는 `A || B!T`는 괄호를 쓰라는 오류다.
- 암시 변환: `E` → `error`, 부분집합 `E1` → `E2`, `E1!T` → `E2!T`, `E!T` → `!T`. 거꾸로(`error` → `E`, `!T` → `E!T`)는
  'Expected `FsError!int`, got `!int`. An open `error` can hold any name ...' 오류다.
- 검사: `E!T` 함수의 `return error.X`는 X ∈ E, `f()!`의 전파는 `f`의 집합 ⊆ E(열린 `!U`면 오류), `err == error.X`는 X가 `err`의
  집합에 있어야 한다(오타 차단: '`error.NotFoud` is not in the error set `FsError`, so the comparison is always false. Did you mean
  `error.NotFound`? ...'). 집합 타입의 `switch`는 모든 이름을 다루면 `else`가 필요 없고, 빠진 이름이 있으면 그 이름을 대는 오류다.
- `!else |err|`의 `err`는 결과의 집합 타입, `try ... else |err|`의 `err`는 본문 `!`들의 집합의 합(하나라도 열린 결과면 `error`).
- 그대로: 선언된 함수의 집합은 추론하지 않고, 식 람다는 열린 `!U`를 추론한다(본문이 `E!U`여도). 함수 타입 · trait 메서드는
  집합까지 같아야 맞는다. 제네릭 `%T`는 집합 값을 `error`로 받는다.
- 표준: `int.parse` → `ParseIntError!Self`(`InvalidCharacter`, `Overflow`), `float.parse` → `ParseFloatError!Self`,
  `str.from_utf8` → `Utf8Error!str`, `meta.enum_from_int` → `EnumValueError!T`, `cy.eval` → `cy.EvalError!Object`.
  이 함수들의 오류와 집합에 없는 이름을 비교하던 분기(원래 죽은 코드)는 이제 컴파일 오류다.
- `Result` 템플릿의 파라미터가 둘이 됐다(`Result[T, E]`, `!T`는 `Result[T, error]`). `Result[int]`로 직접 쓰던 코드는
  `Result[int, error]`나 `!int`로 고친다.
- 결정과 구현 안내는 `docs/decisions/project_error_sets.md`.
