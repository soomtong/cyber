# 타이머 · 시한 · 재시도 스케줄 (2026-12-05)

상태: 3층(`schedule` 모듈, 뒤에 `retry`로 이름 바꿈) 구현(2026-12-05, 사용자 결정: 0.5.9 다음 항목, worktree에서). 같은
날 설계를 검토한 뒤 이름 변경, 오류 집합 보존, 1층, 2층을 진행했다(아래 "설계 검토와 후속 (2026-12-05)"). 사용자가
제안한 기능이다. Effect-ts의 `Schedule`처럼 정한 간격으로 재시도하는 기능을 구조적 동시성과 함께 제공하자는 것이다.

## 지금 있는 것과 없는 것

- 있는 것: `Fiber` · `suspend` · `scope` 블록 · `Scope` · `cancel` · `Future` · `FutureResolver` · `Future.wait_any`.
  fiber 안의 `await`는 그 fiber만 멈춘다. `scope`는 오류가 나면 나머지 fiber를 취소한다.
- 없는 것: 시간으로 깨어나는 대기. 대기 루프(`Future.await`의 루트 경로, `@fibers_wait`, `@scope_wait`)는 future가
  끝나야만 깨어난다. future를 끝내는 쪽은 spawn한 스레드, 같은 스레드의 `FutureResolver`, 호스트 셋뿐이다.
- `time.sleep`은 스레드 전체를 막는다(`sleep_ns_`를 100 ms씩). fiber 안에서 부르면 형제 fiber도 함께 멈춘다.
- 측정(10코어, ReleaseFast CLI):
  - `scope` 안의 fiber 5개가 각자 `time.sleep(100 ms)`: 520 ms. 차례로 잔다.
  - fiber 20개가 각자 `spawn nap(100).await()`: 228 ms. 동작은 하지만 타이머 하나가 자는 동안 워커 스레드 하나를 잡고,
    워커 수만큼씩 묶여 돈다. 지금 쓸 수 있는 우회지만 타이머 원천으로 삼을 수는 없다.
- 다른 세션의 개선 뒤 다시 쟀다(2026-12-05, `0cea0d33`). 같은 fiber 20개 × `spawn nap(100)`이 105 ms가 됐다.
  - 시간을 줄인 개선은 둘이다. `f8de4bbc`는 대기열에 넣은 spawn마다 작업자를 띄운다. `987a7ca3`은 기다리는 스레드를 CPU
    몫에서 뺀다. `c.blocking_begin()` · `blocking_end()`로 표시하고, `time.sleep` · `net` · `http`에 그 표시를
    넣었다(`MaxBlockedWorkers=256`).
  - 우회는 이제 코어 수에 묶이지 않는다. 그래도 타이머 하나가 OS 스레드 하나이고 256개에서 막힌다.
  - fiber 안의 `time.sleep`은 여전히 차례로 잔다(5개 535 ms). 1층의 필요는 그대로다.

## 비교

| 할 일 | Effect | Trio | Kotlin | Go | Rust tokio | Python | Nim | Zig 0.17 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 그 일만 잠들기 | `Effect.sleep` | `trio.sleep` | `delay` | `time.Sleep`(goroutine) | `time::sleep` | `asyncio.sleep` | `sleepAsync` | `Io.sleep` |
| 시한 | `Effect.timeout` | `fail_after` · `move_on_after`(cancel scope) | `withTimeout` | `context.WithTimeout` | `time::timeout` | `asyncio.timeout()` | `withTimeout` | `Io` 취소 |
| 주기 실행 | `Effect.repeat(Schedule.spaced)` | 루프 + `sleep` | `flow` · 루프 | `time.Ticker` | `time::interval` | 루프 | 루프 | 루프 |
| 재시도 | `Effect.retry(Schedule)` | 없음 | 없음 | 없음 | 없음(`backoff` · `tokio-retry`) | 없음(`tenacity`) | 없음 | 없음 |

- 재시도 정책을 값으로 다루는 것은 Effect와 라이브러리(tenacity, backoff)뿐이다. 언어 표준은 sleep, 시한, 주기까지만
  둔다.
- 구조적 동시성과 시한을 묶은 가장 가까운 모델은 Trio의 cancel scope와 Kotlin의 `withTimeout`이다. 시한이 지나면 그
  범위의 일을 모두 취소하고 범위 밖으로 오류(또는 조용한 종료)를 낸다. Cyber `scope`의 "오류 하나가 나머지를 취소"와
  같은 모양이다.
- Effect의 `Schedule`은 합성 대수(`union` · `intersect` · `andThen` · `whileInput` · `jittered` · `upTo`)다. 실제 쓰임의
  대부분은 고정 간격, 지수 백오프와 상한, 횟수, 총 시간, 지터를 조합한 것이다.

## 제안

세 층으로 나눈다. 아래 층이 없어도 위 층은 동작하지만(블로킹 sleep), 아래 층이 생기면 위 층이 그대로 동시성을 얻는다.

### 1. 런타임 타이머 (스레드별)

- 스레드마다 마감 시각의 최소 힙을 둔다. 항목은 `FutureValue`를 가리키고, 마감이 되면 `fiber_wait.wakeFuture`로 끝낸다.
- `time.after(d) -> Future[void]`를 둔다. 루트에서 `await`하면 그 시각까지 블로킹하고, fiber 안에서는 그 fiber만 멈춘다.
- `time.sleep`이 fiber를 인식하게 바꾼다. fiber 안에서는 `time.after(d).await()`로 돌고, 루트에서는 지금처럼 블로킹한다.
  `await`가 이미 colorless이므로 같은 원칙이다(1.0 전, 깨지는 변경 허용). Go의 `time.Sleep`과 같은 감각이다.
- 대기 루프 세 곳이 "가장 이른 마감"까지만 기다린다. `pool.waitProgress`의 10 ms 대기를 `min(10 ms, 남은 시간)`으로
  바꾸고, 깨어나면 만료된 타이머를 먼저 처리한다. single-threaded 빌드(wasm)의 `waitProgress`는 spin이라 실제 sleep이
  필요하다.
- 호스트 경로: 지금은 spawn 스레드 future가 없으면 `RET_AWAIT`로 호스트에 넘긴다(CLI는 'Abandoned while awaiting a
  future.').
  - 타이머만 남았으면 VM이 스스로 잔다. `time.sleep`처럼 100 ms씩 끊어 `cl_vm_interrupt`를 본다.
  - 호스트 future와 타이머가 섞이면 `RET_AWAIT`로 넘긴다. 이때 `cl_vm_next_deadline()`(C API)으로 다음 마감을 알려,
    호스트가 그 시각에 재개하게 한다. tars-agent 임베딩 문서에 반영할 부분이다.
- 취소 · 해제: 타이머 future가 drop되면(`FutureValue.@deinit`) 힙에서 뺀다. 취소된 fiber의 `await`는 지금처럼
  `unregister`된다.
- 크기: `fiber_wait.zig`(힙과 만료 처리), `builtins/core.zig`의 대기 세 곳, `time.cy`, C API 하나. 중간 규모다.

### 2. 시한 있는 scope

새 문법 없이 `Scope`에 둔다:
```cy
scope |s|:
    s.deadline(time.seconds(5))        -- 지나면 남은 fiber를 취소하고 `error.TimedOut`
    s.start(fetch, {'a', &out_a})
    s.start(fetch, {'b', &out_b})
```
- `run` 루프가 scope의 마감을 타이머로 등록한다. 만료되면 `cancel_all`을 부른 뒤 `err = error.TimedOut`으로 둔다. 오류
  전파와 취소 경로는 지금 그대로다.
- 단일 작업용 함수는 그 위의 얇은 함수다: `time.timeout(d, func, {args}) -> !T`. fiber 진입 함수가 `void`를 돌려주므로
  결과는 scope borrow로 받아 돌려준다.
- Trio의 `move_on_after`(오류 없이 조용히 끝남)는 필요가 보이면 `s.deadline(d, .quiet)` 같은 선택지로 더한다.

### 3. 재시도 · 반복 스케줄

순수 Cyber 라이브러리다. 런타임 변경이 필요 없어 1층보다 먼저 할 수 있다.
```cy
use schedule

policy := schedule.exponential(time.millis(100))   -- 100, 200, 400 ms ...
    .cap(time.seconds(5))                          -- 한 번의 대기 상한
    .jitter(0.2)
    .times(5)                                      -- 첫 시도 뒤 최대 5번
    .up_to(time.seconds(30))                       -- 총 시간 상한

res := schedule.retry(policy, || http.get(url, {timeout: time.seconds(3)}))!
res := schedule.retry_if(policy, || http.get(url), |err| err == error.TimedOut)!

-- 주기 실행: 오류가 나거나 정책이 끝나면 멈춘다.
schedule.repeat(schedule.spaced(time.minutes(1)), || check_sites(&sites))!
```
- `Schedule`은 합성 대수 대신 값 필드가 있는 struct(첫 지연, 배수, 상한, 지터, 횟수, 총 시간)와 체이닝 메서드로
  시작한다. 사용자 정의는 나중에 trait(`next(&&self, attempt int, elapsed Duration, err error) -> ?Duration`)로 연다.
- 대기는 `time.sleep`을 쓴다. 1층이 들어오면 fiber 안에서 여러 재시도가 동시에 돈다.
- `retry`는 마지막 오류를 돌려준다.
- `repeat`의 지연은 둘을 둔다. 고정 간격(Effect `spaced`)은 실행 시간 뒤에 잰다. 고정 박자(`fixed`)는 Go `Ticker`처럼
  시작 시각을 기준으로 하고, 밀리면 건너뛴다.
- 모듈 이름과 위치는 열린 질문이다. 타이머(`after` · `timeout`)는 `time`에, 정책은 새 모듈(`schedule`)에 두는 안을
  권한다. Rust · Python처럼 재시도를 표준 밖에 두는 언어가 많지만, 예제(사이트 점검기)에 바로 쓰이고 크기가 작다.

## 한계

- 블로킹 I/O는 취소되지 않는다. `net` · `http`는 fiber가 아니라 스레드를 막는다. fiber 안의 `http.get`에 시한을 걸어도
  그 호출이 끝나야 취소가 일어난다. Effect의 `timeout`이 `fetch`를 `AbortSignal`로 끊는 것과 다르다.
  - 당장의 답: I/O 자체의 시간 제한(`net.connect` · `http.get`의 `timeout`)을 함께 쓴다. 또는 `spawn http.get(...)`을
    fiber에서 `await`한다. 이때 fiber는 바로 취소되지만 스레드는 자기 소켓 시간 제한까지 돈다.
  - 근본적인 답은 비동기 I/O(poll · kqueue · epoll · IOCP) 리액터다. 1층의 "가장 이른 마감까지 대기"가 그 리액터의 대기
    자리다. 타이머 힙을 그 자리에 두면 나중에 fd 준비 대기를 같은 루프에 더할 수 있다. 별도의 큰 작업이다.
- 스레드는 취소되지 않는다(문서의 계획 없음 목록). 스레드 안에서 도는 재시도는 그 스레드의 블로킹 sleep이다.
- 1층은 런타임 대기 경로(`builtins/core.zig`, `fiber_wait.zig`)를 고친다. 다른 세션의 언어 수정이나 `http` 작업과 겹칠
  수 있으므로 그 작업이 들어간 뒤에 한다. 3층은 겹치지 않는다.

## 순서 (권장)

1. 3층 `schedule`(블로킹 sleep). `net` 결정의 `site_checker.cy`(정한 간격마다 GET)를 이것으로 쓴다.
2. 1층 타이머와 fiber 인식 `time.sleep`. 측정 시나리오(fiber 5개 × 100 ms가 약 100 ms)를 테스트로 둔다.
3. 2층 `Scope.deadline` · `time.timeout`.
4. (별도 결정) 비동기 I/O 리액터.

## 3층 구현: `schedule` 모듈 (2026-12-05)

### 재시도 라이브러리 비교

| | Rust `tokio-retry` · `backoff` | Go `cenkalti/backoff` | Python `tenacity` | Effect `Schedule` | Nim · Zig |
| --- | --- | --- | --- | --- | --- |
| 정책 모양 | `Iterator<Item=Duration>`(`ExponentialBackoff` · `FixedInterval` · `.map(jitter).take(n)`) · 설정 struct | 인터페이스 `NextBackOff() Duration`(`Stop`), 설정 struct | 데코레이터 인자(`stop=` · `wait=` · `retry=`) 조합 | 합성 대수(`union` · `intersect` · `andThen`) | 표준에 없음 |
| 지수 | `initial 500ms` · `multiplier 1.5` · `max_interval 60s` | 같은 값 | `wait_exponential(multiplier, min, max)` | `exponential(base, factor=2)` | |
| 지터 | `randomization_factor 0.5`(±) | 같음 | `wait_random` 더하기 · `wait_random_exponential`(전 범위) | `jittered`(0.8 ~ 1.2) | |
| 그만둠 | `.take(n)` · `max_elapsed_time 15min` | `WithMaxRetries` · `MaxElapsedTime` | `stop_after_attempt` · `stop_after_delay` | `recurs(n)` · `upTo(d)` | |
| 거를 오류 | `RetryIf(condition)` · `Error::Permanent` | `Permanent(err)` | `retry_if_exception_type` | `while` · `until` | |
| 주기 | (tokio `interval`) | (`time.Ticker`) | 없음 | `repeat(spaced)` · `fixed`(밀리면 건너뜀) | |

### 결정

- 모듈 이름은 `schedule`이고 Effect를 따랐다. 정책 타입은 `schedule.Schedule`의 되풀이를 피해 `schedule.Policy`로 한다.
- 합성 대수 대신 값 필드 struct와 체이닝 메서드를 쓴다: `spaced(d)` · `exponential(base[, factor])` · `fixed(d)`,
  `times(n)` · `up_to(d)` · `cap(d)` · `jitter(f)`. `delay(n)`은 지터 없는 n번째 대기를 돌려준다(문서 · 시험용). 사용자
  정의 정책 trait은 필요가 보이면 연다.
- 진행 상태는 `Backoff`(`policy.start()`, `next() -> ?Duration`, `retries()`, `elapsed()`)에 둔다. tokio-retry의
  반복자와 Go의 `NextBackOff`를 합친 꼴이다. `retry` · `repeat`도 이것으로 짠다. 로그를 남기거나 상태 코드를 보느라
  손으로 짜는 루프에 쓴다.
- 함수는 마지막 인자로 받는다: `retry(policy, op)`, `retry_if(policy, when, op)`, `repeat(policy, op)`. `|_|):` 블록
  꼴로 쓰기 위해서다. `retry`는 마지막 오류를 돌려준다(tenacity `reraise=True`, backoff와 같음). 오류 집합은 남지
  않는다(`!T`, `%E` 없음).
- `cap`은 지터 전에 적용한다(tokio-retry `max_delay` 뒤 `map(jitter)`, Effect). 그래서 지터로 상한을 `f`만큼 넘을 수
  있다. 상한에서 모두 같은 대기로 몰리지 않게 하려는 것이다. 지터는 대칭 ±`f`(backoff `randomization_factor`)이고, `f`는
  0 ~ 1이다.
- `up_to`는 "다음 시도가 시작할 시각"으로 잰다. 그 시각이 처음부터 `d`를 넘으면 그만둔다. 마지막 시도의 길이는 들어가지
  않는다.
- `fixed`는 시작 시각을 기준으로 하고, 밀린 박자는 건너뛴다(Effect `fixed`, Go `Ticker`). `repeat`의 `times(n)`은
  `n + 1`번 부른다(Effect `recurs`).
- 대기는 `time.sleep`(블로킹)이다. 1층이 들어오면 fiber 안에서 그 fiber만 멈추게 된다. 지터는 스레드 생성기를
  쓴다(`random.seed`로 재현).
- 자라는 대기는 float 나노초로 셈하고 약 95년(3e18 ns)에서 멈춘다. `int` 범위를 넘지 않게 하려는 것이다.
- 라이브러리 기본 로더(임베딩)에도 싣는다(`cl_mod_bind_schedule`). tars-agent 허용 표(spec 05)에 넣을지는 그쪽에서
  정한다.

### 예제가 드러낸 언어 마찰과 고침

`retry(policy, |_|):` 꼴을 쓰려다 셋이 드러났다. 우회 대신 언어를 고쳤다.

1. 블록 lambda의 결과 타입을 추론하지 않았다('The result type of a lambda with a block is not inferred.'). 이제 첫
   검사에서 `return` 값의 타입을 모아 결과 타입을 정하고, 그 서명으로 다시 검사한다(`sema_expr.semaLambdaMultiInferRet`,
   `sema_stmt.noteInferRetValue`). 식 lambda의 두 번 검사(`semaLambdaInferRetBody`)와 같은 틀이다.
   - 결과 타입은 첫 값의 타입이다. `return error.X`나 밖으로 나가는 `!`면 `!U`, `T` 뒤 `!T`면 `!T`, 값이 없으면
     `void`다.
   - `none` · `{...}` · `.name`뿐이면 오류다.
   - 겹쳐 싣기에서 블록 lambda도 식 lambda처럼 추론을 시도한다. 전에는 불일치로 다음 후보로
     넘어갔다(`meta/infer_param_overload_template.cy` 기대 바꿈).
2. 오류 문구가 권하던 `%T type` 우회가 깨져 있었다. `fn run(%T type, op fn() -> T)`에 lambda를 넘기면 'Expected type
   `dependent`, got `int`'가 났다. 함수 타입의 반환 자리가 `FoundDependentType`을 삼켜(`resolveReturnType`) 매개변수가
   dependent로 표시되지 않았다. 매개변수 자리(`fn(T) -> T`)에서는 됐다. 이제 `resolveFuncType`이 반환 타입을
   `cte.evalType`으로 읽는다.
3. `&OpaqueFunc[...]` · `&&Func[...]` 매개변수를 `f(x)`로 부를 수 없었다('Expected callee, found borrow.'). core는
   `key.*(x)`로 썼다. 이제 `semaCallValue`가 함수 값의 borrow를 스스로 푼다(Rust의 `&dyn Fn` 호출과 같음).

Fable 리뷰(1차) 반영:

- 겹쳐 싣기에서 블록 lambda의 본문이 첫 값으로 정한 타입에 맞지 않으면 다음 후보로 넘어간다(`soft_ret_fits`). 첫 구현은
  컴파일 오류로 끝나 전에 고르던 `fn(T) -> ?T` · `fn(T) -> float` 후보를 놓쳤다.
- `return panic(...)`(`never`)은 타입을 정하지 않는다.
- `none`이 다른 값과 함께면 `?U`다.
- `|_|` 매개변수를 세는 방법을 `inferLambdaSig`와 맞췄다.
- 예전부터 있던 miscompile도 찾았다. `sema_lit.semaFitTarget`이 함수 포인터를 `&OpaqueFunc[F]`로 감쌀 때 서명을 보지
  않았다. 그래서 `fn() -> int`가 `&OpaqueFunc[fn() -> ?int]`로 넘어가 결과 태그를 잘못 읽었다. 값으로 받는 `Func[F]`
  분기처럼 `sigFits`로 거른다.

`fn() -> !%T` 자리에 값만 돌려주는 lambda(`|_| 3`)를 넘기면 'Expected template `Result`. Found `Int`.' 오류가 났다.
구조체면 'Expected `Token` to be an expanded type.'였다. 식 lambda도 같았고 예전부터 있던 문제다. 이것도 고쳤다.
매개변수의 함수 타입이 반환 자리에 `!%U` · `?%U`를 적으면 lambda의 결과를 `!U` · `?U`로 감싼다(`sema_expr.InferRetForm`,
`sema_func.inferRetForm`).

남은 것:

- lambda가 캡처한 지역 변수의 `&x`는 lambda의 복사를 빌린다(`project_closure_copy_capture.md`의 결정대로). 재시도 횟수를
  셀 때 `^0`이나 lambda 앞의 `c := &count`를 써야 한다(문서에 적음).
- 결과 `!Conn` 지역 변수를 `c := conn!`으로 풀면 `NoCopy` 복사 오류라 `retry(...)!:`로 바로 푼다.

### 시험

- `src/test/modules/schedule.cy`: 대기 값, `retry` · `retry_if` · `repeat`, `times(0)`, 오류 집합 함수, `fixed` 박자와
  건너뜀, `up_to`, `times`, 지터 범위.
- `modules/schedule_jitter_panic.cy`, `functions/lambda_block_infer_result.cy` · `lambda_block_infer_untyped_error.cy` ·
  `lambda_block_infer_missing_return_error.cy`, `functions/func_type_dependent_param.cy`.

Fable 리뷰(2차, 모듈) 반영:

- `fixed`가 밀린 뒤 새 격자로 이어지던 것을 원래 박자(처음 시도부터 `d`의 배수)로 되돌린다(Go `Ticker`).
- `spaced` · `cap`의 긴 길이(95년 넘음)는 float를 거치지 않아 그대로이고, 자라는 `exponential`만 95년에서 멈춘다.
- 대기를 반올림한다. `exponential(100ms, 1.7).delay(3)`이 288.999999ms였다.
- `factor`는 유한해야 한다. `fixed(0)`은 panic이다. panic 문구를 std 꼴('Expected ..., found ...')로 바꿨다.
- 문서에 세 가지를 적었다. `Backoff.next`는 호출자가 그만큼 기다린다고 가정한다. `spaced(0)`은 쉼 없이 재시도한다.
  `NoCopy` 결과는 호출에서 바로 푼다.
- 시험: 밀린 뒤 박자, `retry`의 `up_to`, `cap` + `jitter`, `NoCopy` 결과, 긴 길이.

Fable 리뷰(3차, 감싸기) 반영:

- 오류 보고용 재검사 표시를 `Chunk.rematch_template`(그 템플릿만)으로 좁혀 lambda 본문 안의 다른 호출에 새지 않게 했다.
- 닫힌 `E!%U`는 감싸지 않는다(열린 `!U`는 `E!U`가 아니다).
- `?%U` 자리의 `!T` 결과는 `?!T`로 감싸지 않는다.
- `!%U` 자리에 `error`만 돌려주는 식 lambda는 블록처럼 `!void`다.
- 남은 것: 함수 타입 별칭(`f MapFn[T, %U]`)은 감싸지 않는다(문서에 적음). jitter가 있으면 95년 넘는 대기가 95년에서
  멈춘다.

## 설계 검토와 후속 (2026-12-05)

3층을 구현한 뒤 언어 설계 관점에서 다시 봤다(사용자 요청).

맞는 점은 다음과 같다. 정책(값)과 대기 방법(`time.sleep`)이 떨어져 있어 1층이 들어오면 모듈을 고치지 않고 동시성을
얻는다. 원칙 3(새 문법 없음) · 4(합성 대수 대신 struct) · 6(한 줄 호출)과 맞는다. `cancel`은 오류 값이 아니라 프레임을
되감으므로 `retry`의 `!else`가 취소를 삼키지 못한다. tenacity의 `CancelledError`나 Kotlin의 `CancellationException`을
재시도하는 흔한 실수가 구조적으로 없다.

문제와 결정(사용자, 2026-12-05: "오류 집합이 무너지면 안 된다. 나머지는 추천대로, 이름 변경 승인"):

1. 오류 집합이 지워졌다(원칙 1 · 6과 충돌). `retry(policy, op fn() -> !%T) -> !T`가 닫힌 집합을 열린 `!T`로 넓혀
   `retry_if`의 `err == error.TimedOt` 오타를 잡지 못했다. 언어에 `%E!%T`를 열어 고쳤다(`project_error_sets.md` "집합
   infer 파라미터"). 서명은 `run(policy, op fn() -> %E!%T) -> E!T`, `run_if(policy, op, when fn(E) -> bool) -> E!T`,
   `repeat(policy, op fn() -> %E!void) -> E!void`다. lambda 매개변수 타입은 앞 인자로 정하므로 `when`이 `op` 뒤로 갔다.
   `when`은 짧은 식이거나 블록(`|err|):`)이다.
2. 이름: fiber가 있는 언어에서 `schedule`은 런타임 스케줄러나 cron으로 읽힌다. 모델이 `schedule.every(...)`를 지어낼 수
   있다. `retry`로 바꿨다: `retry.run` · `retry.run_if` · `retry.repeat`, `retry.Policy` · `retry.Backoff`,
   `cl_mod_bind_retry`. 릴리스 전이라 호환 비용이 없다.
3. 1층이 들어오기 전까지 fiber 안의 `retry`는 형제 fiber를 같이 멈추고, 대기 중 취소도 안 된다. 문서에 적고 1층을 바로
   한다.
4. `up_to`는 다음 시도의 시작만 본다. 한 시도의 시간은 I/O의 `timeout`이나 2층 시한으로 막는다고 문서에 적었다.
5. 끝나지 않는 `repeat` fiber가 있으면 `scope`가 끝나지 않는다. 2층에서 Trio `move_on_after`에 해당하는 조용한 끝냄을
   함께 둔다.
6. (남김) 지터가 스레드 생성기를 소비해, `random.seed`로 재현하던 사용자 난수 순서가 재시도 횟수에 따라 달라진다. 필요가
   보이면 `Policy`에 생성기를 둔다.

## 1층 구현: 런타임 timer (2026-12-05)

제안대로 하되 자료 구조와 호스트 경로를 정했다.

- 자료 구조: 스레드마다 `Thread.timers`(시각 · 번호 · future의 이진 힙, `std.PriorityQueue`)와 `Thread.timer_ids`(future
  → 번호)를 둔다. timer는 future를 retain하지 않는다.
  - 완료되지 않은 future가 해제되면 `FutureValue.@deinit`이 `@timer_forget`을 불러 `timer_ids`에서만 뺀다. 힙의 항목은
    맨 앞에 올 때 버린다. 같은 주소의 새 future와는 번호로 가른다. 버린 항목이 산 것의 두 배를 넘으면 힙을 줄인다.
  - 처음 구현(정렬된 배열 + 선형 `isTimer`)은 마감이 흩어진 fiber 5000개에서 CPU를 0.46 s 썼다. 지금은 0.17 s다.
- 완료: `fiber_wait.fireTimers`가 만료된 timer의 `data ?void`를 `some`으로 바꾸고, `completed`를 켜고, `wakeFuture`한다.
  대기 루프 네 곳(`vm.zAwait`의 루트 경로, `await_any`, `fibers_wait`, `scope_wait`)과 `scope_pop`이 먼저 부른다.
- 잠: 기다릴 future 중 spawn 스레드 것이 아닌 것이 모두 timer면(`onlyTimers`) 다음 timer까지 자되 길어야 100 ms
  잔다(`waitTimer`, 작업자 진행이 깨움, `enterBlocking`). spawn 스레드를 기다리는 루프의 10 ms 대기도 다음 timer까지로
  줄인다(`Pool.waitProgressFor`). 호스트 future가 섞이면 `CL_AWAIT`로 나가되 timer는 호스트 목록에서
  뺀다(`setHostPending`). 호스트는 `cl_vm_next_timer`로 재개 시각을 안다.
- `time.sleep`: fiber 안이면 `after(d).await()`이고, 아니면 전처럼 100 ms 조각의 블로킹 sleep이다. 그 fiber가 부른
  호스트 함수 안은 fiber 안으로 치지 않는다(`in_fiber_`).
- panic 스윕(`freeAllQueues`)과 스레드 정리가 timer를 비운다. future가 `@deinit` 없이 함께 사라지기 때문이다.
- `Future.wait_any`는 한 타입의 future만 받아서, `time.after`로 다른 타입의 future 대기에 시한을 걸 수 없다. 그 일은
  2층이 한다.
- 측정(ReleaseFast): fiber 5개 × 100 ms `time.sleep`이 101 ms(전 520 ms), 2000개 × 50 ms가 55 ms, 2만 개가 81 ms.
- 시험: `concurrency/fiber_sleep.cy`(순서로 확인: 깨는 순서, 취소, 중첩 scope, spawn 스레드 안의 fiber, 루트 `after`,
  `wait_any`), `modules/retry.cy`의 두 fiber 재시도 순서.

## 2층 구현: scope 시한 (2026-12-06)

- `Scope.timeout(d)`: 시한이 지나면 끝나지 않은 fiber를 취소하고 scope가 `error.TimedOut`으로 실패한다(Trio
  `fail_after`, Kotlin `withTimeout`).
- `Scope.cancel_after(d)`: 똑같이 취소하지만 오류가 없다(Trio `move_on_after`). 끝나지 않는 `repeat` fiber를 멈추는
  수단이 이것이다.
- 시간은 부른 때부터 재고, 다시 부르면 바꾼다. 시한이 지난 scope에는 시한이 없다.
- 이름: `deadline`(시각) 대신 기간을 받는 두 이름을 골랐다. Trio처럼 실패하는 쪽과 조용한 쪽을 메서드 이름으로 가른다.
  시각을 받는 판은 `time.Instant`류의 쓰임이 나오면 더한다.
- 오류: core에 닫힌 집합 `TimeoutError`(case `TimedOut`)를 두었다. sema가 `s.timeout(...)`을 블록 이름의 알려진 쓰임으로
  보고 블록의 오류 타입에 `TimeoutError`를 합친다(`noteScopeTimeout`, `s.start`의 fiber 집합과 같은 길). 닫힌 집합을
  돌려주는 함수에서는 `s.timeout` 자리에서 '`!` would return `error.TimedOut` ...' 오류가 난다. `cancel_after`는
  아무것도 더하지 않는다. 오류 집합이 무너지지 않는다는 결정(위 1번)에 맞춘 것이다. 먼저 실패한 fiber가 있으면 그 오류가
  남는다.
- 인자: core는 `time`을 볼 수 없다. 그래서 `d %D`를 받고 `type.name(D) == 'Duration'`을 compile time에 확인한 뒤
  `d.secs()` · `d.subsec_nanos()`로 나노초를 만든다(약 285년 넘으면 포화, 음수는 0). 다른 타입은 'Expected a
  `time.Duration`, found `int`.'다.
- 런타임: 1층 timer 힙에 `kind = .scope` 항목을 넣는다(`fiber_wait.setDeadline`, 대상은 `ScopeQueue`).
  - 만료되면 `deadline_due`를 켜고 그 scope를 기다리는 fiber(`q.waiter`)를 깨운다. 루트의 `@scope_wait`은
    `deadline_due`를 보고 돌아온다.
  - `Scope.run`은 `ScopeState.deadline`일 때만 `@scope_deadline_due`를 부르고, 그 안에서 `fireTimers`가 돈다. 그 결과에
    따라 오류를 넣거나 `cancel_all`한다.
  - `suspend`만 하는 fiber도 다음 차례에서 취소된다. 큐가 해제되면 timer도 잊는다.
- 호스트 · CLI: 시한이 있는 scope의 fiber가 timer 아닌 future(호스트 future, 아무도 완료하지 않는 `FutureResolver`)를
  기다리면 eval은 `CL_AWAIT`로 나간다. CLI(`main.resumeAtTimers`)와 behavior 러너는 `cl_vm_next_timer`가 있으면 그때까지
  자고 `cl_vm_resume`한다. 전에는 CLI가 바로 '버려진 await'로 끝냈다. timer가 없으면 전과 같다.
- `time.timeout(d, op)`(함수 하나에 시한)는 두지 않았다. `scope` 하나로 쓸 수 있고, 값을 돌려주는 모양은 결과 타입
  추론(`%E!%T`)과 함께 따로 정한다.
- 남은 한계: 취소는 fiber가 멈춘 자리에서만 일어난다. `suspend` 없이 계산만 하는 fiber, fiber 밖에서 스레드를 막는 호출,
  spawn한 스레드의 일은 시한에 끊기지 않는다. spawn한 스레드는 끝까지 돌고 결과는 버려진다.
- 시험:
  - `concurrency/scope_timeout.cy`: timeout, 먼저 실패한 fiber, 시한 전 완료, `retry.repeat` + `cancel_after`,
    `FutureResolver`, `suspend`만 하는 fiber, fiber 안 scope, 바깥 시한의 중첩 취소, 교체, 시한 뒤 재사용, 포화, 0.
  - `scope_timeout_set_error.cy`, `scope_timeout_duration_error.cy`, lib 테스트 "The deadline of a scope cancels a fiber
    that waits for a host future.".

### 리뷰 뒤 고침 (2026-12-06)

1층 커밋(`095fa016`)의 Fable 리뷰가 찾은 것:

- `Fiber.wait_ready` 없이 `resume`이나 `waiting`만 쓰는 루프에서 timer가 완료되지 않아 끝나지 않았다. 이제
  `FIBER_RESUME`(기다리던 fiber일 때, `zFireTimers`)와 `@fiber_waiting`이 `fireTimers`를 부른다.
- timer와 다른 future(아무도 완료하지 않는 듯한 `FutureResolver`)가 섞이면, 자던 fiber가 그것을 완료할 수 있는데도
  eval이 끝났다. 이제 호스트에 넘길 수 있는 곳에서는 넘긴다(`CL_AWAIT`, CLI와 behavior 러너는 `cl_vm_next_timer`에
  재개). 넘길 수 없는 곳(spawn한 스레드, 호스트 함수 안)에서는 timer가 있으면 잔다(`fiber_wait.sleepsForTimers`).
  `cyber.h`의 "호스트는 abandon" 안내에 "timer가 없을 때"를 붙였다.
- `time.after`에 아주 큰 음수 기간을 주면 `sat_ns`가 넘쳤다. 이제 음수는 0이다.
- 이 커밋과 무관하게 panic 뒤 `cl_vm_reset` → `cl_vm_deinit`이 메시지를 두 번 해제했다. 고쳤다.
- 남긴 것: `time.after(d).await()`를 fiber 안 호스트 콜백에서 부르면 'Cannot await across a host
  call.'이다(`time.sleep`은 그 자리에서 스레드를 막는다). `Future.inner.completed`를 손으로 켜고 버리면 timer가 잊히지
  않는다(의도적 오용).

### 2층 리뷰 뒤 고침 (2026-12-06)

2층 커밋(`2beeca73`)의 Fable 리뷰가 찾은 것:

- 루트의 plain `await`가 timer를 발화하지 않아 만료된 timer가 힙에 남았다. 그러면 `cl_vm_next_timer`가 계속 0을 돌려주어
  CLI의 `resumeAtTimers`(와 테스트 러너)가 CPU를 다 쓰며 돌았다. 이제 `zAwait`가 먼저 `fireTimers`를 부른다. 그리고
  `cl_vm_next_timer`는 plain `await`에서 멈춘 eval에 -1을 준다. 그 대기는 fiber를 돌리지 않아 timer가 깨울 수 없다.
- `cl_vm_next_timer`와 `sleepsForTimers`는 깨울 수 있는 timer만 센다(`nextWakeNs`). fiber가 기다리는 future의 timer와,
  fiber가 남은 scope의 시한이 그것이다. 변수에만 쥔 `time.after(1h)`가 아무도 완료하지 않는 future 대기를 한 시간 붙잡던
  것이 없어졌다.
- `sleepsForTimers`가 `canSuspendEval`을 불러 panic 메시지를 매번 할당했다(spawn한 스레드에서 누수, 낡은 panic 상태).
  부작용 없는 `vm.evalCanLeave`를 쓴다.
- `Fiber.wait_ready`로 돌리는 fiber 안의 scope 시한이 루트 루프를 깨우지 못했다. 다른 timer까지 늦어지거나, timer가
  없으면 '버려진 await'로 끝났다. 그래서 `deadlineDue`가 `Thread.deadline_fired`를 켜고, 루트의 `@fibers_wait`가 그것을
  보면 1을 돌려주게 했다(이 플래그는 아래 세 번째 리뷰에서 없앴다). 한 번 더 돌아도 해가 없는 쪽이다.
- fiber가 모두 끝난 뒤 시한을 보면 `error.TimedOut`이었다. 이제 `run`은 fiber가 남았을 때만 시한을 보고, 끝에서 지난
  시한을 소비한다. Trio `fail_after`와 같이 취소할 것이 없으면 성공이다.
- 고치다 찾은 것이 둘 있다.
  - 1층부터 spawn한 스레드의 fiber도 잠든다. 그래서 여러 스레드의 `@scope_wait` · `@fibers_wait`이 함께
    `Compiler.await_buf`(메인 스레드가 호스트에 넘기는 목록)에 썼다(경쟁, `appendSlice` assert). 이제 spawn한 스레드는
    `Thread.await_scratch`에 모은다(`core.awaitBuf`).
  - 루트 `Future.wait_any`의 timer는 fiber가 기다리는 것이 아니어서 `nextWakeNs`에 잡히지 않는다. 그래서
    `setHostPending`이 `Compiler.await_timer`로 남기고, spawn한 스레드에서는 `sleepsForTimers`가 목록 안의 timer를 본다.
- 세 번째 리뷰(`b271a988`): 스레드 단위 `deadline_fired` 플래그는 `waiting()`으로 거르는 루프(문서의 이디엄)를 깨우지
  못했다. 또 낡은 채 남아 `Fiber.wait_ready()`가 한 번 헛되이 `true`였다. 플래그를 없애고 fiber 단위로 본다. scope가
  아닌 waiter는 시한이 와도 `waiting_in`을 쥐고(`deadlineDue`), `fiber_wait.deadlineWakes`를 `Fiber.waiting` · 루트
  `@fibers_wait` · `ownedReady` · `park`가 본다. waiter가 다시 돌면 `@scope_wait`이 큐를 놓는다.
- 남긴 것: 아무도 돌리지 않는 fiber의 `time.sleep`이나 join하지 않은 `Scope`의 시한도 `nextWakeNs`에 잡힌다. 그런 eval은
  그 시각까지 기다린 뒤 abandon된다(변수에만 쥔 timer보다 드물다).
- 남긴 것: `D` 확인은 이름(`Duration`)만 본다. `join` 뒤에도 아직 오지 않은 시한은 다음 `join`까지 남는다(문서에 적음).
  CLI의 `resumeAtTimers`는 한 번에 잔다(CLI에 SIGINT 처리가 없어 지금은 차이가 없다).
