# 0.5.9 이후 변경 (미릴리스)

0.5.9(2026-12-05) 뒤 master에 들어간 변경을 커밋 순으로 모은다. 다음 릴리스 노트와 `docs/docs.md` 매뉴얼 갱신의 원본이다.
사용자에게 보이는 동작이 바뀌는 커밋은 여기에 바로 적고, 언어 규칙이면 `docs/docs.md`에도 같이 적는다.
전체 발견 이슈 표는 `docs/study/10-findings-register.md`, 컴파일러 한계의 결정은 `docs/decisions/project_compiler_limits.md`.

## 블록 lambda의 결과 타입 추론과 함수 값 고침

`schedule` 모듈(다음 커밋)의 `retry(policy, |_|):` 꼴이 드러낸 마찰. 결정 `docs/decisions/project_schedule.md`.

- 언어: lambda의 블록이 결과 타입을 정한다. `fn(T) -> %U` 자리의 `|x|:` · `|_|):` 블록이 `return` 값으로 `U`를 정한다(첫
  값의 타입, `none`도 돌려주면 `?U`, `return error.X`나 밖으로 나가는 `!`면 `!U`, 값이 없으면 `void`, `return panic(...)`은 세지
  않는다). 전에는 'The result type of a lambda with a block is not inferred.' 오류였다. 겹쳐 싣기에서 블록 lambda도 식 lambda처럼 추론하는 후보에 맞는다: 전에 `fn(float) -> float`
  후보로 가던 `conv(1, |x|):` 블록이 이제 `conv(x %T, f fn(T) -> %U)`로 간다(깨지는 변경).
- 고침: `fn run(%T type, op fn() -> T)`처럼 함수 타입이 앞서 받은 타입 매개변수를 반환 자리에만 쓰면 lambda 인자가 'Expected
  type `dependent`, got `int`.'로 거부됐다. 오류 문구가 권하던 우회(`%T type`)였다.
- 더함: 빌린 함수 값을 `.*` 없이 부른다. `f &OpaqueFunc[fn(int) -> int]` · `f &&Func[...]`에 `f(x)`가 `f.*(x)`와 같다. 전에는
  'Expected callee, found borrow.'였다.
- 고침(Fable 리뷰가 찾음, 예전부터 있던 것): 이름 있는 함수나 캡처 없는 lambda가 서명이 다른 `&OpaqueFunc[F]` 매개변수에
  넘어갔다. `fn opt_run(op &OpaqueFunc[fn() -> ?%T])`에 `|_| 5`(`fn() -> int`)가 컴파일되고 결과 `?int`를 읽을 때 'Expected active
  choice tag' panic이 났다. 이제 'Expected type `&OpaqueFunc[fn() -> ?int]`. Found `fn() -> int`.' 컴파일 오류다. 오류 집합만
  작은 함수(`fn() -> E!int`를 `fn() -> !int` 자리에)는 전처럼 넘어간다.
