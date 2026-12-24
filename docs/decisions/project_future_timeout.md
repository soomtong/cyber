# Future 시간 제한과 `await_all`

2026-12-07. API 빈틈 검토 2순위의 "`Future` 조합 함수 · 시간 제한 `await`"다. `Future.wait_any`(첫 완료의 인덱스)는 이미
있다. 이 함수는 spawn 스레드의 Future, fiber의 Future, `time.after`의 타이머를 한 번에 기다린다(`src/builtins/core.zig`
`await_any`).

## 비교

| | 모두 기다림 | 첫 하나 | 시간 제한 |
| --- | --- | --- | --- |
| JS | `Promise.all` · `allSettled` | `Promise.race` · `any` | `AbortSignal.timeout`, `race`에 타이머 |
| Python asyncio | `gather` | `wait(FIRST_COMPLETED)` | `wait_for(aw, timeout)` → `TimeoutError`, `asyncio.timeout(d)` 블록 |
| Rust tokio | `join!` · `join_all` | `select!` | `time::timeout(d, fut)` → `Result<T, Elapsed>` |
| Go | `sync.WaitGroup` · `errgroup` | `select` | `select`에 `time.After(d)` |
| Kotlin | `awaitAll` | `select` | `withTimeout` · `withTimeoutOrNull` |
| Cyber 지금 | `for`로 `await` | `Future.wait_any` | 없음 |

## 결정

- `time.await_timeout(fut, d) -> TimeoutError!T`는 `d` 안에 끝나면 결과를, 아니면 `error.TimedOut`을 준다. tokio
  `timeout`처럼 오류로 돌려주므로 `!`로 넘기거나 `!else`로 기본값을 줄 수 있다. 옵션 `?T`는 `T`가 옵션일 때 헷갈린다.
  `time`에 두는 것은 타이머(`time.after`)가 `time`에 있기 때문이다. `Duration` 타입은 2026-12-07에 core로
  옮겼다(`project_io_blocking_model.md`).
  - 구현은 `wait_any`의 `@await_any`에 `fut`과 `time.after(d)`의 타이머를 함께 넘긴다. 둘의 타입이 달라도 커널은
    `FutureValue` 포인터만 본다. fiber 안에서는 fiber만 멈춘다.
  - 시간이 지나도 일은 멈추지 않는다. 스레드를 멈출 방법이 없다. spawn 스레드는 계속 돌고, 프로그램이 끝나면 다른 spawn
    스레드처럼 멈춘다. 같은 Future를 다시 `await`하거나 `await_timeout`할 수 있다(Go · tokio와 같다).
  - 오류 집합은 core의 `TimeoutError`다(`Scope.timeout`과 같다). `!T` 함수의 Future면 결과가 `TimeoutError!!T`라 `!!`로
    푼다. `(E || TimeoutError)!U`로 펴려면 제네릭 오류 집합의 합이 필요해 미룬다.
  - 리뷰에서 시간 제한이 듣지 않는 경우를 찾았다. 기다리는 스레드는 교착을 피하려고 큐에 남은 spawn 태스크를 직접
    돌린다(`run_queued_task`). 그동안은 타이머를 보지 못해, spawn 직후의 `await_timeout`이 시간 제한 없이 결과를
    기다렸다. 이제 목록에 타이머가 있으면 태스크를 워커에 맡기고 기다리기만 한다. 워커가 모두 바쁘면 시간 초과로 끝난다.
- `Future.await_all(futs) -> []T`는 결과를 순서대로 준다. JS `Promise.all`, Kotlin `awaitAll`과 같다. spawn 스레드는
  이미 함께 돌므로 차례로 `await`해도 같은 시간이 걸리지만, 흔한 꼴이라 한 줄로 둔다. 하나가 panic하면 그 `await`처럼
  panic한다.
- `allSettled`(성공 · 실패 모음)는 Cyber의 결과가 `!T` 값이라 `await_all`로 된다. `race`는 `wait_any`로 된다.
- `Trap`과 엮기(`wait_any`에 신호)는 미룬다. Trap은 Future가 아니고, 기다리는 쪽이 `wait(timeout)`으로 돈다.
