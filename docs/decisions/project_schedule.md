# 타이머 · 시한 · 재시도 스케줄 (2026-12-05)

상태: 검토. 구현 전. 사용자 제안(Effect-ts의 `Schedule`처럼 정한 간격으로 재시도하는 기능을 구조적 동시성과 함께 제공).

## 지금 있는 것과 없는 것

- 있는 것: `Fiber` · `suspend` · `scope` 블록 · `Scope` · `cancel` · `Future` · `FutureResolver` · `Future.wait_any`.
  fiber 안의 `await`는 그 fiber만 멈춘다. `scope`는 오류가 나면 나머지 fiber를 취소한다.
- 없는 것: 시간으로 깨어나는 대기. 대기 루프(`Future.await`의 루트 경로, `@fibers_wait`, `@scope_wait`)는 future가 끝나야만
  깨어난다. future를 끝내는 쪽은 spawn한 스레드, 같은 스레드의 `FutureResolver`, 호스트 셋뿐이다.
- `time.sleep`은 스레드 전체를 막는다(`sleep_ns_`를 100 ms씩). fiber 안에서 부르면 형제 fiber도 함께 멈춘다.
- 측정(10코어, ReleaseFast CLI):
  - `scope` 안의 fiber 5개가 각자 `time.sleep(100 ms)`: 520 ms. 차례로 잔다.
  - fiber 20개가 각자 `spawn nap(100).await()`: 228 ms. 동작은 하지만 타이머 하나가 워커 스레드 하나를 자는 동안 잡고,
    워커 수만큼씩 묶여 돈다. 지금 쓸 수 있는 우회지만 타이머 원천으로 삼을 수는 없다.

## 비교

| 할 일 | Effect | Trio | Kotlin | Go | Rust tokio | Python | Nim | Zig 0.17 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 그 일만 잠들기 | `Effect.sleep` | `trio.sleep` | `delay` | `time.Sleep`(goroutine) | `time::sleep` | `asyncio.sleep` | `sleepAsync` | `Io.sleep` |
| 시한 | `Effect.timeout` | `fail_after` · `move_on_after`(cancel scope) | `withTimeout` | `context.WithTimeout` | `time::timeout` | `asyncio.timeout()` | `withTimeout` | `Io` 취소 |
| 주기 실행 | `Effect.repeat(Schedule.spaced)` | 루프 + `sleep` | `flow` · 루프 | `time.Ticker` | `time::interval` | 루프 | 루프 | 루프 |
| 재시도 | `Effect.retry(Schedule)` | 없음 | 없음 | 없음 | 없음(`backoff` · `tokio-retry`) | 없음(`tenacity`) | 없음 | 없음 |

- 재시도 정책을 값으로 다루는 것은 Effect와 라이브러리(tenacity, backoff)뿐이다. 언어 표준은 sleep · 시한 · 주기까지만 둔다.
- 구조적 동시성과 시한을 묶은 가장 가까운 모델은 Trio의 cancel scope와 Kotlin의 `withTimeout`이다. 시한이 지나면 그 범위의
  일을 모두 취소하고 범위 밖으로 오류(또는 조용한 종료)를 낸다. Cyber `scope`의 "오류 하나가 나머지를 취소"와 같은 모양이다.
- Effect의 `Schedule`은 합성 대수(`union` · `intersect` · `andThen` · `whileInput` · `jittered` · `upTo`)다. 실제 쓰임의 대부분은
  고정 간격 · 지수 백오프 + 상한 · 횟수 · 총 시간 · 지터의 조합이다.

## 제안

세 층으로 나눈다. 아래 층이 없어도 위 층은 동작하지만(블로킹 sleep), 아래 층이 생기면 위 층이 그대로 동시성을 얻는다.

### 1. 런타임 타이머 (스레드별)

- 스레드마다 마감 시각의 최소 힙. 항목은 `FutureValue`를 가리키고 마감에 `fiber_wait.wakeFuture`로 끝낸다.
- `time.after(d) -> Future[void]`. 루트에서 `await`하면 그 시각까지 블로킹, fiber 안에서는 그 fiber만 멈춘다.
- `time.sleep`을 fiber 인식으로 바꾼다. fiber 안에서는 `time.after(d).await()`, 루트에서는 지금처럼 블로킹. `await`가 이미
  colorless이므로 같은 원칙이다(1.0 전, 깨지는 변경 허용). Go의 `time.Sleep`과 같은 감각.
- 대기 루프 세 곳이 "가장 이른 마감"까지만 기다린다. `pool.waitProgress`의 10 ms 대기를 `min(10 ms, 남은 시간)`으로,
  깨어나면 만료된 타이머를 먼저 처리한다. single-threaded 빌드(wasm)의 `waitProgress`는 spin이라 실제 sleep이 필요하다.
- 호스트 경로: 지금은 spawn 스레드 future가 없으면 `RET_AWAIT`로 호스트에 넘긴다(CLI는 'Abandoned while awaiting a future.').
  - 타이머만 남았으면 VM이 스스로 잔다. 100 ms씩 끊어 `cl_vm_interrupt`를 본다(`time.sleep`과 같음).
  - 호스트 future와 타이머가 섞이면 `RET_AWAIT`로 넘기되 `cl_vm_next_deadline()`(C API)으로 다음 마감을 알려,
    호스트가 그 시각에 재개하게 한다. tars-agent 임베딩 문서에 반영할 부분.
- 취소 · 해제: 타이머 future가 drop되면(`FutureValue.@deinit`) 힙에서 뺀다. 취소된 fiber의 `await`는 지금처럼
  `unregister`된다.
- 크기: `fiber_wait.zig`(힙과 만료 처리), `builtins/core.zig`의 대기 세 곳, `time.cy`, C API 하나. 중간 규모.

### 2. 시한 있는 scope

새 문법 없이 `Scope`에 둔다:
```cy
scope |s|:
    s.deadline(time.seconds(5))        -- 지나면 남은 fiber를 취소하고 `error.TimedOut`
    s.start(fetch, {'a', &out_a})
    s.start(fetch, {'b', &out_b})
```
- `run` 루프가 scope의 마감을 타이머로 등록하고, 만료되면 `cancel_all` 뒤 `err = error.TimedOut`. 오류 전파 · 취소 경로는
  지금 그대로다.
- 단일 작업용 함수는 그 위의 얇은 함수다: `time.timeout(d, func, {args}) -> !T`. fiber 진입 함수가 `void`를 돌려주므로 결과는
  scope 빌림으로 받아 돌려준다.
- Trio의 `move_on_after`(오류 없이 조용히 끝남)는 필요가 보이면 `s.deadline(d, .quiet)` 같은 선택지로 더한다.

### 3. 재시도 · 반복 스케줄

순수 Cyber 라이브러리. 런타임 변경이 필요 없어 1층보다 먼저 할 수 있다.
```cy
use schedule

policy := schedule.exponential(time.millis(100))   -- 100, 200, 400 ms ...
    .cap(time.seconds(5))                          -- 한 번의 대기 상한
    .jitter(0.2)
    .times(5)                                      -- 첫 시도 뒤 최대 5번
    .up_to(time.seconds(30))                       -- 총 시간 상한

res := schedule.retry(policy, || http.get(url, {timeout=time.seconds(3)}))!
res := schedule.retry_if(policy, || http.get(url), |err| err == error.TimedOut)!

-- 주기 실행: 오류가 나거나 정책이 끝나면 멈춘다.
schedule.repeat(schedule.spaced(time.minutes(1)), || check_sites(&sites))!
```
- `Schedule`은 합성 대수 대신 값 필드를 가진 struct(첫 지연, 배수, 상한, 지터, 횟수, 총 시간)와 체이닝 메서드로 시작한다.
  사용자 정의는 나중에 trait(`next(&&self, attempt int, elapsed Duration, err error) -> ?Duration`)로 연다.
- 대기는 `time.sleep`을 쓴다. 1층이 들어오면 fiber 안에서 여러 재시도가 동시에 돈다.
- `retry`는 마지막 오류를 돌려준다. `repeat`의 지연은 고정 간격(Effect `spaced`, 실행 시간 뒤에 잰다)과 고정 박자
  (`fixed`, Go `Ticker`처럼 시작 시각 기준, 밀리면 건너뜀) 둘을 둔다.
- 모듈 이름 · 위치는 열린 질문이다. 타이머(`after` · `timeout`)는 `time`에, 정책은 새 모듈(`schedule`)에 두는 안을 권한다.
  Rust · Python처럼 재시도를 표준 밖에 두는 언어가 많지만, 예제(사이트 점검기)에 바로 쓰이고 크기가 작다.

## 한계

- 블로킹 I/O는 취소되지 않는다. `net` · `http`는 fiber가 아니라 스레드를 막는다. fiber 안의 `http.get`에 시한을 걸어도
  그 호출이 끝나야 취소가 일어난다. Effect의 `timeout`이 `fetch`를 `AbortSignal`로 끊는 것과 다르다.
  - 당장의 답: I/O 자체의 시간 제한(`net.connect` · `http.get`의 `timeout`)을 함께 쓴다. 또는 `spawn http.get(...)`을 fiber에서
    `await`하면 fiber는 바로 취소되지만 스레드는 자기 소켓 시간 제한까지 돈다.
  - 근본적인 답은 비동기 I/O(poll · kqueue · epoll · IOCP) 리액터다. 1층의 "가장 이른 마감까지 대기"가 그 리액터의
    대기 자리이므로, 타이머 힙을 그 자리에 두면 나중에 fd 준비 대기를 같은 루프에 더할 수 있다. 별도의 큰 작업이다.
- 스레드는 취소되지 않는다(문서의 계획 없음 목록). 스레드 안에서 도는 재시도는 그 스레드의 블로킹 sleep이다.
- 1층은 런타임 대기 경로(`builtins/core.zig`, `fiber_wait.zig`)를 고친다. 다른 세션의 언어 수정 · `http` 작업과 겹칠 수
  있으므로 그 작업이 들어간 뒤에 한다. 3층은 겹치지 않는다.

## 순서 (권장)

1. 3층 `schedule`(블로킹 sleep). `net` 결정의 `site_checker.cy`(정한 간격마다 GET)를 이것으로 쓴다.
2. 1층 타이머와 fiber 인식 `time.sleep`. 측정 시나리오(fiber 5개 × 100 ms가 약 100 ms)를 테스트로.
3. 2층 `Scope.deadline` · `time.timeout`.
4. (별도 결정) 비동기 I/O 리액터.
