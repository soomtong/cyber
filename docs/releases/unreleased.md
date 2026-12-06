# 0.5.9 이후 변경 (미릴리스)

0.5.9(2026-12-05) 뒤 master에 들어간 변경을 커밋 순으로 모은다. 다음 릴리스 노트와 `docs/docs.md` 매뉴얼 갱신의 원본이다.
사용자에게 보이는 동작이 바뀌는 커밋은 여기에 바로 적고, 언어 규칙이면 `docs/docs.md`에도 같이 적는다.
전체 발견 이슈 표는 `docs/study/10-findings-register.md`, 컴파일러 한계의 결정은 `docs/decisions/project_compiler_limits.md`.

## 블록 lambda의 결과 타입 추론과 함수 값 고침

`retry` 모듈(다음 커밋, 처음 이름은 `schedule`)의 `run(policy, |_|):` 꼴이 드러낸 마찰. 결정 `docs/decisions/project_schedule.md`.

- 언어: lambda의 블록이 결과 타입을 정한다. `fn(T) -> %U` 자리의 `|x|:` · `|_|):` 블록이 `return` 값으로 `U`를 정한다(첫
  값의 타입, `none`도 돌려주면 `?U`, `return error.X`나 밖으로 나가는 `!`면 `!U`, 값이 없으면 `void`, `return panic(...)`은 세지
  않는다). 전에는 'The result type of a lambda with a block is not inferred.' 오류였다. 겹쳐 싣기에서 블록 lambda도 식 lambda처럼 추론하는 후보에 맞는다: 전에 `fn(float) -> float`
  후보로 가던 `conv(1, |x|):` 블록이 이제 `conv(x %T, f fn(T) -> %U)`로 간다(깨지는 변경).
- 고침: `fn run(%T type, op fn() -> T)`처럼 함수 타입이 앞서 받은 타입 매개변수를 반환 자리에만 쓰면 lambda 인자가 'Expected
  type `dependent`, got `int`.'로 거부됐다. 오류 문구가 권하던 우회(`%T type`)였다.
- 더함: 빌린 함수 값을 `.*` 없이 부른다. `f &OpaqueFunc[fn(int) -> int]` · `f &&Func[...]`에 `f(x)`가 `f.*(x)`와 같다. 전에는
  'Expected callee, found borrow.'였다.
- 고침: `fn() -> !%T` · `fn() -> ?%T` 자리에 값만 돌려주는 lambda(`|_| 6`)가 'Expected template `Result`. Found `Int`.'(구조체면
  'Expected `Token` to be an expanded type.')로 거부됐다. 이제 `!int` · `?int`로 맞는다(식 lambda와 블록 lambda 모두). 겹쳐 싣기에서는 전처럼 꼴이 맞아야 하고, 아니면 다음
  후보로 간다.
- 고침(Fable 리뷰가 찾음, 예전부터 있던 것): 이름 있는 함수나 캡처 없는 lambda가 서명이 다른 `&OpaqueFunc[F]` 매개변수에
  넘어갔다. `fn opt_run(op &OpaqueFunc[fn() -> ?%T])`에 `fn five() -> int`가 컴파일되고 결과 `?int`를 읽을 때 'Expected active
  choice tag' panic이 났다. 이제 'Expected type `&OpaqueFunc[fn() -> ?int]`. Found `fn() -> int`.' 컴파일 오류다. 오류 집합만
  작은 함수(`fn() -> E!int`를 `fn() -> !int` 자리에)는 전처럼 넘어간다.

## 재시도 · 반복 정책(`retry` 모듈)

Effect-ts `Schedule`처럼 정한 간격으로 다시 부르는 표준 모듈. 결정 `docs/decisions/project_schedule.md`(3층). 처음 커밋의
이름은 `schedule`이었고 릴리스 전에 `retry`로 바꿨다(런타임 스케줄러나 cron으로 읽히는 이름이라).

- 더함: 모듈 `retry`. 정책 `retry.Policy`를 `spaced(d)` · `exponential(base[, factor])` · `fixed(d)`로 만들고
  `times(n)` · `up_to(d)` · `cap(d)` · `jitter(f)`로 제한한다. `run(policy, op)`는 성공할 때까지 부르고 그만두면 마지막
  오류를, `run_if(policy, op, when)`는 `when`이 받은 오류만 다시, `repeat(policy, op)`는 성공하는 동안 다시 부른다.
  `policy.start()`의 `Backoff`(`next()` · `retries()` · `elapsed()`)로 직접 루프를 짠다. 대기는 `time.sleep`이라 fiber
  안에서는 그 fiber만 멈춘다(아래 "fiber 안의 `time.sleep`").
- 결과는 `op`의 오류 집합을 지킨다: `retry.run(p, |_| http.get(url))`은 `http.Error!http.Response`이고, `run_if`의 `|err|`는
  그 집합이라 `.TimedOut`으로 쓰고 집합에 없는 이름은 컴파일 오류다.
- 임베딩: 라이브러리 기본 로더가 `retry`를 싣는다. `cyber.h`에 `cl_mod_bind_retry`가 늘었다. 모듈 허용 표를 쓰는
  호스트는 `retry`를 표에 더해야 스크립트가 쓸 수 있다.

## 오류 집합 infer 파라미터 `%E!%T`

결정 `docs/decisions/project_error_sets.md`의 "집합 infer 파라미터 (2026-12-05)".

- 더함: 매개변수 타입 `%E!%T`가 결과 인자의 오류 집합을 `E`로 묶는다(열린 `!T`면 `error`). 함수를 받아 그 결과를 돌려주는
  고차 함수가 `-> E!T`로 집합을 지키고, 뒤따르는 매개변수가 `fn(E) -> bool`처럼 `E`를 쓴다. 전에는 집합 infer 파라미터가
  없어서 그런 함수는 열린 `!T`로 넓혔다.

## fiber 안의 `time.sleep`과 `time.after`

결정 `docs/decisions/project_schedule.md`의 1층.

- 깨지는 변경: fiber 안의 `time.sleep(d)`가 그 fiber만 멈춘다(형제 fiber가 돈다). 전에는 스레드를 막아 `scope`의 fiber 5개가
  각자 100 ms를 자면 약 520 ms였고, 이제 약 100 ms다. 자는 동안 취소된 fiber는 그 자리에서 끝난다. fiber 밖에서는 전처럼
  스레드를 막는다. 자는 순서에 기대어 차례로 도는 것을 가정한 fiber 코드는 순서가 바뀐다.
- 더함: `time.after(d) -> Future[void]`. 스레드가 `d` 뒤에 완료한다. fiber에서 `await`하면 그 fiber만, 루트에서는 스레드가
  그때까지 잔다. `Future.wait_any`에 함께 넣을 수 있다(한 타입의 future만 받으므로 `Future[void]`끼리). 버린 timer는 잊힌다.
- 대기 루프(`await`, `Future.wait_any`, `Fiber.wait_ready`, `scope`)가 기다릴 것이 timer뿐이면 호스트로 넘기지 않고 다음
  timer까지 잔다(100 ms마다 `cl_vm_interrupt`를 본다). spawn한 스레드와 호스트 함수 안처럼 eval이 VM을 나갈 수 없는 곳에서는
  다른 future가 섞여 있어도 timer가 있으면 잔다(자던 fiber가 그 future를 완료할 수 있다). `Fiber.resume`과
  `Fiber.waiting`도 만료된 timer를 완료하므로, `wait_ready` 없이 fiber를 돌리는 루프도 깨어난다.
- 임베딩: `cl_vm_next_timer(vm)`(다음 timer까지의 나노초, 없으면 -1)가 늘었다. timer future는
  `cl_vm_pending_futures`에 들어가지 않는다. 호스트 future와 timer를 함께 기다리는 eval은 `CL_AWAIT`로 나오고, 호스트는
  늦어도 그 시각에 `cl_vm_resume`한다.

## scope 시한: `Scope.timeout` · `Scope.cancel_after`

결정 `docs/decisions/project_schedule.md`의 2층.

- 더함: `s.timeout(d)`는 끝나지 않은 fiber를 `d` 뒤에 취소하고 scope가 `error.TimedOut`으로 실패한다. `s.cancel_after(d)`는
  같은 취소에 오류가 없다(끝나지 않는 `retry.repeat` fiber를 멈출 때). `d`는 `time.Duration`이고, 다른 타입은
  'Expected a `time.Duration`, found `int`.'.
- 더함: core 오류 집합 `TimeoutError`(case `TimedOut`). `scope` 블록에서 `s.timeout`을 부르면 블록의 오류 타입에 들어간다.
  닫힌 집합을 돌려주는 함수는 그 집합에 `TimeoutError`를 합쳐야 한다(`(Fail || TimeoutError)!void`). 아니면
  '`!` would return `error.TimedOut` from a function that returns `Fail!void`, ...'.
- 시한이 오기 전에 fiber가 모두 끝났으면(시한을 넘겨 돌다 끝난 fiber 포함) 오류가 없다. `join` 뒤에 다시 쓰는 `Scope`에서는
  아직 오지 않은 시한이 다음 `join`까지 남는다.
- `cl_vm_next_timer`는 eval을 깨울 수 있는 timer만 센다: fiber가 기다리는 future의 timer와 fiber가 남은 scope의 시한. 변수에만
  쥔 timer는 세지 않고, 루트의 plain `await`에서 멈춘 eval에는 -1이다.
- 고침: CLI가 `CL_AWAIT`로 나온 eval을 timer가 남아 있으면 다음 timer에 재개한다. 전에는 아무도 완료하지 않는 future를
  기다리는 fiber가 있으면 sleeping fiber나 시한이 있어도 '버려진 await' panic으로 끝났다.

## 고침: panic 뒤 `cl_vm_reset`과 `cl_vm_deinit`의 double free

- panic(또는 `cl_vm_abandon`) 뒤 `cl_vm_reset`을 하고 `cl_vm_deinit`하면 panic 메시지를 두 번 해제했다(Debug allocator가
  abort). `Thread.free_panic`이 메시지를 해제한 뒤 panic 상태도 지운다. lib 테스트 "A reset after a panic and the deinit free
  its message once.".

## 다음 줄의 `.name`으로 체인 잇기

결정 `docs/decisions/project_chain_continuation.md`.

- 언어: 문장보다 깊게 들여 쓴 줄이 `.name` · `.?` · `.*` · `.!name` · `?.name`으로 시작하면 앞 줄의 식을 잇는다.
  `retry.exponential(...)` 다음 줄에 `.cap(...)` · `.times(5)`를 한 줄에 하나씩 쓸 수 있다. 사이의 빈 줄과 주석 줄은 건너뛴다.
  전에는 'Unexpected indentation.'이었다.
  - 덜 들여 쓴 줄의 오류 문구: 'Unexpected indentation. A line that continues a chain with `.name` is indented deeper than the statement it continues.'
- 깨지는 변경: 호출 안에서 줄 끝으로 인자를 나누고 다음 인자가 `.`으로 시작하면, 두 인자가 하나로 이어진다.
  - `f(.red\n    .green)`은 `f(.red.green)`으로 읽힌다.
  - 세로로 늘어놓은 `f(\n    .red\n    .green\n)`도 같다.
  - 두 인자 사이에 쉼표를 쓴다.
- 문서: "괄호 안의 어떤 토큰이든 다음 줄로 넘길 수 있다"를 실제 규칙으로 고쳤다. 여는 괄호, 쉼표, 연산자 뒤에서 끊는다.
  `docs/docs.md`의 `retry` 정책 예제는 그대로 둔다. 이제 그대로 실행된다.
- tree-sitter 문법(`exts/tree-sitter`): 같은 줄을 이어 읽는다.
- LSP: 이어 쓰는 줄의 `.` 뒤에서 앞 줄 receiver의 멤버를 완성한다. 사이의 빈 줄, 주석 줄, 앞 줄 끝 주석은 건너뛴다.

## 성능: 시작 · 컴파일 비용

결정 `docs/decisions/project_startup_compile_cost.md`. 0.4.3에 비해 본문 실행은 같고 시작 · 컴파일이 늘었다(`use os` 하나가
2.5 ms → 8.2 ms).

- 함수 호출을 맞출 때마다 256칸 배열 여덟 개(약 20 KB)를 채우던 인자 빌림 기록(`ArgBorrows`)을 인자 수만큼만 쓴다(여덟 개까지
  제자리, 넘으면 할당). `port_scanner.cy` 컴파일 -7%.
- 토큰 배열을 소스 길이로 미리 잡는다(3바이트에 하나). core.cy 같은 큰 모듈에서 배열을 자라게 하며 복사 · 해제하던 비용이
  없어졌다.
- core와 표준 모듈의 함수 본문을 프로그램이 닿을 때만 검사 · 생성한다(호출, 함수 값, trait 구현, 소멸자). `use os` +
  `print(1)`이 컴파일하던 함수 696개가 168개가 됐다. wall time은 17.8 → 9.8 ms(0.4.3은 9.2 ms), 메모리 15.0 → 11.1 MiB,
  `port_scanner.cy` 컴파일 38.5 → 22.3 ms. 벤치(`fib` · `heap` · `string/index`)는 0.4.3과 0~8% 안이다.
  - 닿지 않는 표준 모듈 본문의 오류는 보고되지 않는다. 오류 복구 모드(`cl_vm_set_error_recovery`, LSP)는 전부 검사하고,
    테스트 "Every body of the standard modules compiles."가 모든 표준 모듈을 그렇게 검사한다.
  - 사용자 스크립트와 사용자 모듈은 전처럼 모두 검사한다.
  - 임베딩: `cl_mod_lazy_bodies(mod)`가 늘었다. 로더가 부르면 그 모듈도 같은 방식을 쓴다(`docs/docs.md` "Checking bodies on
    use.").
  - `cyber compile`의 덤프에 닿지 않는 core · 표준 함수가 나오지 않는다.
- 고침(Fable 리뷰가 찾음, 예전부터 있던 것): 세션에서 코드 생성 도중 실패한 컴파일(뒤 모듈의 'String literal too long')이
  앞 청크의 템플릿 인스턴스를 생성해 둔 채 끝나면, 다음 eval이 그 함수를 다시 생성하며 'Func already completed'로 호스트가
  멈췄다. 실패한 컴파일이 생성한 슬롯을 비운다.
