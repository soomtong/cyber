---
aliases: [코루틴, 동시성, 제너레이터, fiber, structured concurrency, 07장]
tags:
  - study
  - cyber
  - coroutine
  - generator
  - fiber
  - concurrency
  - structured-concurrency
  - cancellation
---

# 07. 코루틴과 동시성: stackless generator, stackful fiber, `scope`, timer, 격리된 스레드

> 기준: 커밋 `c2e4dbd0`(Release 0.5.10). 줄 번호는 모두 이 커밋 기준이다.
> 대상 소스: `src/vm.c`(fiber · generator · await 명령), `src/thread.zig`(fiber 스택 · 취소 unwind), `src/fiber_wait.zig`(대기 표 · 준비 큐 · timer), `src/vm.zig`(`zAwait`), `src/worker.zig` · `src/sync.zig`(spawn 스레드), `src/builtins/core.cy` · `core.zig`(`Generator` · `Fiber` · `Scope` · `Future`), `src/sema_stmt.zig` · `sema_call.zig` · `bc_gen.zig`(scope 블록 · cancel pad), `src/std/time.*` · `src/std/retry.cy`, `src/lib.zig` · `src/include/cyber.h`(호스트 대기 C API)
> 선행: [04-bytecode-gen.md](04-bytecode-gen.md)(호출 규약, landing pad), [05-vm-runtime.md](05-vm-runtime.md)(프레임, 스택 성장, panic), [06-memory-ownership.md](06-memory-ownership.md)(borrow, last-use, `@deinit`)
> 다음: [08-embedding-builtins-tests.md](08-embedding-builtins-tests.md)
> 실험 파일: 작업용 scratchpad의 `ex/07/`(저장소 밖). 출력은 macOS aarch64와 Linux aarch64(musl 정적, Docker `alpine`) ReleaseSafe 바이너리(`0.5.10-DEV build-0-local`)의 실제 출력이다. 경로는 `<ex>/`로 줄였다.

## 1. 한줄 요약

Cyber 0.5.10은 코루틴을 역할로 나눈다. 값을 내는 쪽은 stackless generator(프레임 하나를 힙에 두고 `next()`마다 소비자 스택으로 memcpy), 기다리는 쪽은 stackful fiber(64칸 자기 스택, VM 명령 세 개로 전환)이고, 그 둘과 격리 힙의 `spawn` 스레드와 호스트를 `Future.await()` 하나가 잇는다. `await`는 색이 없다(colorless). `scope |s|:` 블록이 fiber lifetime을 어휘 범위에 묶고(structured concurrency), 취소는 예외가 아니라 cancel pad를 통한 강제 unwind이며, 스케줄러는 0.4.22부터 futex식 대기 표와 준비 큐(push), 0.5.10부터 스레드별 timer heap을 가진다.

## 2. 이 장이 다루는 설계 문제

동시성 설계는 다섯 개의 독립된 축에서 하나씩 고르는 일이다. 주류 언어의 답을 같이 놓는다.

| 축 | 선택지 | 대표 |
| --- | --- | --- |
| 중단 단위 | stackless(프레임 하나, 컴파일러 변환) / stackful(자기 스택) / one-shot continuation · effect handler | Rust · C# · Kotlin · JS / Lua · Go · Java Loom / OCaml 5 |
| 중단 표시 | 색 있음(`async fn`, `suspend fun`) / 색 없음 | C# · JS · Rust · Swift · Kotlin / Go · Lua · Loom · Zig(옛 async) |
| lifetime | 비구조(`go f()`, detached task) / 구조(nursery, task group) | Go / Trio · Kotlin `coroutineScope` · Swift `withTaskGroup` · Java `StructuredTaskScope` |
| 취소 | 협력적 예외(`Cancelled`, `CancellationException`) · 협력적 플래그 / 강제 unwind / 없음 | Trio · Kotlin · Swift(`Task.isCancelled`를 직접 보거나 `checkCancellation()`이 `CancellationError`를 던짐) / pthread forced unwind / Go(context는 값) |
| 병렬과 공유 | 공유 메모리 + 정적 검사(`Send`/`Sendable`) / share-nothing 복사 / GIL | Rust · Swift / Erlang · JS worker / CPython |

Cyber에서 이 축들이 특히 서로 얽히는 이유가 둘 있다.

1. 정적 타입이고 값 ownership과 borrow를 검사한다(06장). 그래서 "fiber가 무엇을 borrow할 수 있는가"가 structured concurrency의 lifetime 보장과 직결된다. Rust `std::thread::scope`가 클로저 반환 시 무조건 join해서 borrow를 sound하게 만든 것과 같은 문제를 sema 한 번의 전진 통과로 풀어야 한다.
2. 이 언어는 임베딩된다. LLM 에이전트 호스트(tars-agent)가 도구 호출 결과를 VM 밖에서 기다리고, 그동안 VM은 C 스택 없이 멈춰 있어야 한다. Lua의 `lua_yield`/`lua_resume`과 같은 경계 문제이고, 여기에 timer가 섞이면 "호스트는 언제 다시 깨워야 하는가"라는 reactor 통합 문제가 된다.

이 장이 답하려는 질문은 다섯이다.

- stackless와 stackful 코루틴을 한 언어에 둘 다 둘 때 역할을 어떻게 나누는가.
- `await`에 색을 줄 것인가. 주지 않으면 무엇을 대가로 치르는가.
- 동시 실행 단위의 lifetime을 어휘 범위에 묶는 일과 borrow checking(독립 pass가 아니라 sema 안의 검사)을 어떻게 결합하는가.
- 취소는 예외로 전달할 것인가, 강제로 풀 것인가. 취소 중 소멸자가 다시 멈추면 어떻게 하는가.
- VM 안의 대기와 호스트 이벤트 루프를 잇는 경계는 어떤 프로토콜이어야 하는가.

## 3. 이론적 배경과 계보

### 3.1 coroutine과 그 분류

coroutine(Conway, "Design of a Separable Transition-Diagram Compiler", CACM 6(7), 1963)은 원래 COBOL 컴파일러의 단계들을 서로를 서브루틴으로 부르지 않고 번갈아 넘겨주는 "분리 가능한" 모듈로 짜기 위한 장치를 가리켰다. de Moura와 Ierusalimschy("Revisiting Coroutines", ACM TOPLAS 31(2), 2009)가 이것을 세 축으로 정리했다: symmetric/asymmetric(제어를 임의의 코루틴에 넘기는가, resume한 쪽에만 돌려주는가), first-class 여부, stackful 여부. 그 논문의 결과 둘이 이 장의 설계 공간을 정한다. symmetric과 asymmetric은 서로를 구현할 수 있어 표현력이 같고, first-class이면서 stackful인 것(논문의 full asymmetric coroutine)은 one-shot continuation, one-shot partial(delimited) continuation과 표현력이 같다. stackless는 그 등급에 들지 못한다: 중첩 호출 안에서 멈출 수 없으므로 generator 이상의 제어 구조를 직접 표현하지 못한다. Cyber의 fiber는 정확히 이 꼴(first-class 값 `Fiber`, `resume`한 쪽에만 돌아가는 asymmetric, stackful)이고 generator는 stackless asymmetric이다.

- stackful / stackless coroutine: 자기 스택을 갖고 호출 깊이 어디서든 멈출 수 있는가(stackful), 프레임 하나만 저장해 그 함수 본문에서만 멈출 수 있는가(stackless). stackful이라는 말은 위 논문의 분류에서 왔다.
- fiber / green thread: fiber는 Win32의 fiber API와 Ruby 1.9 `Fiber`에서 굳은 이름으로, 사용자 코드가 명시적으로 전환하는 stackful coroutine을 가리킨다. green thread는 초기 JVM의 사용자 수준 스레드 구현 이름(Sun의 Green 프로젝트)에서 왔고, 전환을 사용자 코드가 아니라 런타임 스케줄러가 정한다. Cyber의 것은 앞쪽이다(3.9).
- continuation(Strachey & Wadsworth 1974의 "나머지 계산"의 표현)과 one-shot continuation(Bruggeman · Waddell · Dybvig, "Representing Control in the Presence of One-Shot Continuations", PLDI 1996): 한 번만 재개할 수 있는 continuation은 스택 세그먼트 복사 없이 구현할 수 있다는 결과. stackful 코루틴은 사실상 one-shot continuation의 구체적인 구현이다.

### 3.2 generator와 stackless 변환

generator는 CLU의 iterator(Liskov · Snyder · Atkinson · Schaffert, "Abstraction Mechanisms in CLU", CACM 20(8), 1977)와 Icon의 generator에서 시작했고, Python PEP 255(2001)가 대중화했다. Python은 그 위에 값을 받는 coroutine(PEP 342, 2005), 위임(PEP 380 `yield from`), 그리고 분리된 `async def`(PEP 492, 2015)를 쌓았다. 산업적으로 중요한 분기는 C# 2.0 iterator(2005)다: 컴파일러가 본문을 상태 기계(지역을 필드로 올린 클래스 + `switch` on state)로 바꾼다. Rust의 `async fn`(지역을 variant에 담은 enum꼴 state machine으로 낮춤)과 Kotlin `suspend fun`(CPS 변환으로 continuation 매개변수를 더하고, 그 continuation 객체가 label과 지역을 가진 state machine)도 같은 계열이다. Cyber의 generator는 stackless이지만 이 변환을 하지 않는다. 지역을 필드로 올리지 않고 바이트코드 프레임 전체를 바이트 덩어리로 저장했다가 되붓는다(4.2). 이 차이가 비용 모델(`yield`마다 프레임 크기 비례 복사)과 borrow 규칙(프레임 안 주소가 `yield`마다 바뀜)을 모두 정한다.

### 3.3 async/await와 function coloring

async/await는 F# asynchronous workflows(Syme · Petricek · Lomov, "The F# Asynchronous Programming Model", PADL 2011. 언어 기능은 2007 F# 1.9에서)에서 시작해 C# 5(2012), JS(ES2017), Rust(1.39, 2019), Swift 5.5(2021)로 퍼졌다. 구현은 한 가지가 아니다. F#의 원형은 computation expression을 `async` builder의 `Bind` 호출로 풀어 쓰는 monadic desugaring(continuation 전달)이고, 컴파일러가 메서드 본문을 `MoveNext` state machine으로 바꾸는 형태는 C# 5부터다. 어느 쪽이든 stackless라 "어디서 멈출 수 있는가"를 타입에 적어야 하고, 그 표시가 호출자에게 전염된다. Nystrom("What Color is Your Function?", 2015 블로그)이 이것을 function coloring이라 불렀다: 빨간 함수(async)는 빨간 함수에서만 부를 수 있고, 라이브러리가 두 벌로 갈라진다. 색을 없애는 계보는 stackful 쪽이다. Lua coroutine(5.0, 2003), Go goroutine, Ruby 1.9 Fiber, Java virtual thread(JEP 444, JDK 21, 2023)는 "블로킹처럼 보이는 호출이 실행 단위만 멈춘다"로 색을 없앤다. Zig는 한때 컴파일러 변환이면서도 색 없는 async(호출 측이 `async` 키워드로 frame을 받고, 함수가 async인지는 컴파일러가 추론하는 방식)를 시도했다. 그 기능은 self-hosted 컴파일러에 구현되지 못한 채 0.11.0(2023)이 나왔다. 언어에서 지웠다고 공지한 것이 아니라 "복원될 때까지" 빠진 것이다(ziglang.org 공지 "The Upcoming Release Postponed Two More Weeks and Lacks Async Functions", 2023-07-19). 0.16.0에서 돌아온 것은 그 언어 기능이 아니라 라이브러리 설계다: I/O를 하는 함수가 allocator처럼 `std.Io` 인스턴스를 인자로 받고, `io.async(f, args)`와 `future.await(io)`는 키워드가 아니라 그 인터페이스의 함수이며, 실행 모델(스레드 풀, 이벤트 루프)은 호출자가 고른 구현이 정한다(Andrew Kelley, "Zig's New Async I/O (Text Version)", 2025-10-29. 0.16.0 release notes의 "I/O as an Interface"). 그 글이 완성된 것으로 든 구현은 `std.Io.Threaded`이고, io_uring · kqueue에 stackful coroutine을 얹은 구현은 proof-of-concept, stackless coroutine은 설계 중이라고 적었다. 색이 `async` 표시에서 `io` 매개변수로 옮겨 갔다고 볼지는 논쟁거리다. 언어 차원의 async 함수가 그 뒤 복원됐는지는 확인하지 못했다. effect handler로 통합하는 길은 OCaml 5다(Sivaramakrishnan 외, "Retrofitting Effect Handlers onto OCaml", PLDI 2021): one-shot continuation을 effect의 handler에 넘겨 generator · async · 스케줄러를 같은 메커니즘으로 쓴다. 대신 OCaml 5는 effect를 타입에 드러내지 않는다.

Cyber는 이 지도에서 "stackful로 색을 없애되, 값을 싣는 일은 stackless generator에 맡긴다"를 골랐다. fiber의 `suspend`에 값을 싣지 않는 이유는 타입 이론적이다. stackful yield는 호출 깊이 어디서든 일어나므로 yield하는 값의 타입이 호출 체인 위쪽 함수의 시그니처에 나타나지 않는다. 그것을 정적으로 검사하려면 effect system(Koka의 row-typed effect)이 필요하고, 0.3의 `coresume`이 `dyn`을 돌려준 이유도 그것이다(`docs/specs/2026-11-03-generator-and-fiber-coexistence.md` 3.2).

### 3.4 future와 promise

future(Baker & Hewitt, "The Incremental Garbage Collection of Processes", 1977)와 promise(Friedman & Wise, 1976)는 아직 끝나지 않은 계산의 결과 자리표시자다. Halstead의 Multilisp(ACM TOPLAS 7(4), 1985)가 `future`를 병렬 평가 원시로 썼고, Liskov & Shrira(PLDI 1988)가 비동기 RPC의 결과 값으로 정식화했다. JS의 Promise는 여기에 `then` continuation 체인을 붙인 계열이다. Cyber의 `Future[T]`는 `then`이 없다. 대기하는 쪽이 `await`에서 멈추고, 완료하는 쪽(spawn 스레드, `FutureResolver`, 호스트 C API, timer)이 대기 표를 통해 깨운다(4.7). 그래서 continuation 체인으로 설명하면 틀린다.

### 3.5 structured concurrency

원형은 Dijkstra의 `parbegin`/`parend`(Cooperating Sequential Processes, 1965)와 Cilk의 fully strict `spawn`/`sync`(Blumofe 외, "Cilk: An Efficient Multithreaded Runtime System", PPoPP 1995)다. 이름과 현대적 정식화는 Sústrik("Structured Concurrency", 250bpm.com blog:71, 2016-02-07, C 라이브러리 libdill. 지금 열리는 사본 250bpm.com/p/structured-concurrency는 재게시일 2024-06-29로 표시된다)과 Smith("Notes on structured concurrency, or: Go statement considered harmful", 2018-04-25 블로그, Python Trio의 nursery)다. Smith의 글은 Sústrik의 글과 libdill을 각주에서 관련 작업으로 든다. 핵심 명제는 "동시 실행 단위의 lifetime은 그것을 시작한 어휘 범위 안에 중첩된다"이고, Smith는 이것을 `goto` 제거와 같은 구조화로 논증했다. 이어 같은 구조가 여러 언어에 들어왔다(아래 제안서들이 Trio를 계승한다고 스스로 밝혔다는 뜻은 아니다. 예컨대 SE-0304 본문에는 Trio · Smith · Sústrik 인용이 없다): Kotlin `coroutineScope`(Elizarov, "Structured concurrency", 2018), Swift SE-0304(Swift 5.5, 2021, `withTaskGroup`), Python `asyncio.TaskGroup`(3.11, PEP 654 exception group과 함께), Java `StructuredTaskScope`(JEP 428 incubator, JDK 19 → JEP 505 fifth preview, JDK 25. Java 25 API 문서 기준으로 아직 preview API다), Rust `std::thread::scope`(RFC 3151, Rust 1.63).

- nursery / task group / scope: 자식 작업을 소유하고 범위를 떠날 때 합류시키는 범위 객체. Trio의 nursery, Swift의 task group, Kotlin의 `CoroutineScope`. Cyber는 블록 이름으로 묶이는 `Scope`다.

structured concurrency가 borrow checking과 만나는 지점의 역사적 사례가 Rust의 "leakpocalypse"(2015)다. 1.0 전의 `thread::scoped`는 반환된 `JoinGuard`의 소멸자에서 join했다. 그런데 safe 코드만으로 `Rc` 순환을 만들어 guard를 누수시키면 소멸자가 돌지 않아, join 없이 borrow한 스택 프레임이 사라질 수 있었다(rust-lang/rust#24292, 2015-04-10). 인과의 방향에 주의한다: `mem::forget`이 원인이 아니다. "소멸자가 반드시 돈다"는 safe Rust가 원래 보장하지 못하던 성질임이 드러났고, 그 결과로 `mem::forget`에서 `unsafe`를 떼자는 RFC 1066이 나왔으며 `thread::scoped`는 제거됐다. 해법은 join을 소멸자가 아니라 클로저 반환이라는 제어 흐름에 묶는 것이었다(crossbeam의 scoped thread가 먼저, 표준 라이브러리는 RFC 3151의 `thread::scope(|s| ...)`). 교훈은 "범위 안의 작업이 범위 밖 값을 borrow한다"가 sound하려면 범위를 떠나는 모든 경로에서 합류가 반드시 일어나야 한다는 것이다. Cyber가 이 문제를 어떻게 다루는지가 4.5와 8장의 주제다.

### 3.6 cancellation

Trio는 nursery와 cancel scope를 분리했고(Smith, "Timeouts and cancellation for humans", 2018 블로그), 취소는 checkpoint에서 던져지는 `Cancelled` 예외다. Kotlin도 `CancellationException`이다. 둘 다 사용자 코드가 그 예외를 잡아 삼킬 수 있고, "취소 예외를 일반 오류처럼 잡아 재시도해 버리는" 버그가 흔한 실수다. Python은 3.7까지 `asyncio.CancelledError`가 `Exception`의 하위 클래스여서 `except Exception`과 그 위에 선 재시도 라이브러리가 취소를 삼켰고, 3.8이 그것을 `BaseException` 아래로 옮겼다(bpo-32528). Kotlin은 지금도 `catch (e: Exception)`이나 `runCatching`이 `CancellationException`을 잡는다(`project_schedule.md`는 이 실수의 예로 tenacity를 들지만, 현행 tenacity 기본 설정이 `CancelledError`를 재시도하는지는 확인하지 못했다). Swift는 예외를 주입하지 않는다: 취소는 task의 플래그이고 코드가 `Task.checkCancellation()`으로 직접 `CancellationError`를 던진다. 반대쪽 극은 pthread의 forced unwind다: 취소 지점에서 스택을 풀면서 cleanup handler만 돌린다(glibc NPTL은 이것을 C++ 예외와 같은 unwinder로 구현해 소멸자도 돌고, `catch (...)`가 다시 던지지 않으면 프로세스를 abort한다). Cyber는 forced unwind 쪽이다. 취소는 타입에 나타나지 않고(`await`의 타입이 `!T`가 되지 않는다), 사용자 코드가 잡을 수 없으며, 소멸자(`@deinit`)만 돈다(4.6).

### 3.7 대기 구조와 timer

Cyber의 대기 표는 futex(Franke · Russell · Kirkwood, "Fuss, Futexes and Furwocks: Fast Userlevel Locking in Linux", OLS 2002)의 설계를 명시적으로 참고했다: 대기자가 있을 때만 주소(여기서는 `FutureValue*`)를 키로 하는 표에 항목이 있고, 깨움은 그 키의 대기자만 깨운다(`project_coroutines.md` "fiber의 소유 링크"). timer는 이진 heap(`std.PriorityQueue`)이고, 대안인 timing wheel(Varghese & Lauck, "Hashed and Hierarchical Timing Wheels", SOSP 1987)은 쓰지 않았다.

### 3.8 스레드 격리

Erlang의 share-nothing process와 메시지 복사(Armstrong의 2003년 박사 논문), JS worker의 structured clone이 "스레드 경계에서 값을 복사한다"는 계보다. 반대쪽은 공유 메모리 + 정적 표지인 Rust `Send`/`Sync`와 Swift `Sendable`(SE-0302)이다.

- Sendable / Send: 스레드 경계를 넘길 수 있는 타입의 표지. Cyber는 이름은 문서에 남겼지만 실제로는 "`@send`로 복사할 수 있는가"를 compile time에 확인하는 `@check_sendable`이다(4.9).

### 3.9 Cyber가 고른 것과 버린 것

| 결정 | Cyber의 선택 | 버린 것 | 근거 |
| --- | --- | --- | --- |
| 공존 방식 | 역할 분리 병존: generator는 값, fiber는 대기 | Ruby식 계층화(generator를 fiber 위에. generator의 작은 크기를 잃음), 컴파일러 자동 선택(의미 · 성능 절벽) | spec 3.1 |
| 위임 | `for inner() \|v\|: yield v` 이디엄 | `yield*` · `yield from` | `project_coroutines.md` 2026-11-07 결정 5 |
| 전환 | VM 명령(`FIBER_RESUME` · `SUSPEND` · `FIBER_END`), C 스택이 끼지 않음 | 호스트 함수 · ucontext | "Fiber 구현" 절 |
| 대기 | `Future` 하나, `await` colorless | async 표시 | 결정 6 |
| lifetime | `scope \|s\|:` 블록, 출구마다 합류 | detached fiber만 | "구조적 동시성" 절 |
| 취소 | cancel pad를 통한 강제 unwind | 취소를 오류 값으로 전달(모든 `await`가 `!T`가 된다) | 같은 절 |
| 병렬 | 격리 힙의 `spawn f(args)`, 인자 · 결과는 복사 | 공유 힙 + `Send`, `spawn:` 블록(Sendable 캡처 검사 필요) | `project_spawn_result_ownership.md`, 2026-11-20 결정 |
| 루트 `suspend` | no-op | `CL_YIELD`(호스트로 양보) | 2026-11-20 결정 |

이 장에서 쓰지 않는 틀도 분명히 해 둔다. fiber는 green thread도 M:N 스레드도 아니다. 한 OS 스레드 안의 협력 코루틴이고, 선점이 없으며, 스케줄러는 런타임의 전역 큐가 아니라 스크립트의 `resume` 루프나 `Scope.run`과 대기 표다. Go의 goroutine은 M:N(runtime이 goroutine M개를 OS 스레드 N개에 다중화하고 함수 진입부의 스택 검사 지점에서, 그리고 1.14부터는 신호 기반 비동기 선점으로 전환)이라 데이터 경쟁이 가능하지만, Cyber의 fiber끼리는 같은 스레드에서 번갈아 돌 뿐이므로 경쟁이 없다. 병렬성은 격리된 `spawn` 스레드에서만 나온다. 또 Cyber는 algebraic effect를 구현하지 않았다.

## 4. Cyber의 메커니즘

### 4.1 전체 지도

| | Generator | Fiber | Thread(`spawn`) |
| --- | --- | --- | --- |
| 생성 | `generator fn f(..) -> T:` 선언, 호출하면 `^Generator[fn(..) -> T]` | `fiber f(args)` · `fiber:` 블록, 결과 `Fiber`(`NoCopy`) | `spawn f(args)`, 결과 `Future[T]` |
| 멈춤 | `yield v`(본문에서만) | `suspend`, `await`, `time.sleep`(어느 깊이든) | 멈추지 않는다(OS 스레드에서 끝까지) |
| 재개 | `g.next() -> ?T`, `for g \|v\|` | `f.resume() -> FiberStatus` | 없음. `await`가 결과를 받는다 |
| 메모리 | 객체 48 B + 프레임 버퍼(레지스터 수 × 8 B), 같은 힙 | `vmc.Fiber` + 64칸(512 B) 스택에서 시작해 성장, 같은 힙 | 자기 힙과 4 KiB 스택(511칸)에서 시작 |
| 전환 비용 | 프레임 memcpy 두 번(`GEN_NEXT` 힙→스택, `RET_Y` 스택→힙) | 포인터 다섯 개 교체 | OS 스레드 |
| borrow | borrow 매개변수 금지, 지역 borrow가 `yield`를 건너면 오류 | 진입 인자의 borrow 금지, `scope` 블록의 `s.start`만 허용 | 금지(값은 복사) |
| 취소 | 없음(`end()`로 정리 블록만 돈다) | `cancel()`, 소멸, scope 실패 · 시한 | 없음. 버린 future의 작업도 끝까지 돈다 |

2장의 다섯 질문은 다음 절들에 대응한다: 역할 분리는 4.2 · 4.3, 색은 4.4, lifetime과 borrow는 4.5, 취소는 4.6, 호스트 경계는 4.7 · 4.8이다. 4.9의 `spawn`은 이 다섯과 직교하는 병렬 축이고, 4.10은 그 위에 선 라이브러리가 색 없는 대기와 타입 밖의 취소에서 무엇을 얻는지 보인다.

선언 근거: `Generator` `src/builtins/core.cy:6249`, `Fiber` `core.cy:6346`, `Scope` `core.cy:6459`, `Future` `core.cy:5984`, `@spawn` `core.cy:6668`.

### 4.2 generator: 프레임 하나를 힙에 두고 매번 되붓는 stackless 코루틴

#### 컴파일 경로

`generator fn`은 키워드가 아니라 "`generator` 바로 뒤에 `fn`"을 보는 수식어다(파서의 `isGeneratorFn`. `generator`는 다른 자리에서 식별자로 쓸 수 있다). sema의 `resolveGeneratorSig`(`src/sema_resolve.zig:873`)가 시그니처의 `-> T`를 `next()`의 결과 타입으로 옮기고 함수의 실제 반환 타입을 `^Generator[fn(..) -> T]`로 바꾼다. 같은 자리에서 borrow 타입 매개변수(`&T` · `[&]T` · `?&T` · borrow 필드를 가진 구조체, `&self` 수신자 포함)를 거부한다. 함수 · 메서드 · 템플릿 인스턴스가 모두 이 경로를 탄다(0.4.7에 메서드 제너레이터의 segfault와 템플릿 제너레이터 미변환을 이 경로로 모았다). `semaGeneratorPrologue`(`src/sema_local.zig:97`)가 본문 IR의 맨 앞에 `ret_gen` 문장 하나를 넣는다.

bc_gen의 `gen_ret_gen`(`src/bc_gen.zig:3233`)은 `RET_GEN type_id, ret_size, reg_end, resume_off`를 내보내되 `reg_end`를 자리표시자로 둔다. 본문 생성이 끝난 뒤 `chk_stk`의 프레임 크기를 되채우는 바로 그 자리에서 `ret_gen`의 끝도 최대 레지스터 수로 되채운다.

```zig
// src/bc_gen.zig:733~737
// The generator's heap frame must cover every register the body uses, not just the params that were
// reserved when `ret_gen` was emitted. Locals, loop state and temps live across `yield`.
if (c.cur_proc.ret_gen_pc) |ret_gen_pc| {
    c.buf.ops.items[ret_gen_pc + 3].val = stack_size;
}
```

이 세 줄이 옛 F-01의 수정이다(4.2 끝). 실제 덤프(실험 6.1의 `g4_bytecode.cy`, `cyber compile`):

```text
--0 `fn count`
0:287 .chk_stk: ret=2, frame=10
0:290 .ret_gen: ret gen(type=155, %6..%10, resume_off=5, ret_size=2)
0:295 .const_16s: %7 = 0                         <- i := 0 (지역 %7은 스냅샷 [%6, %10) 안)
0:298 .lt: %8 = %7 < %6
0:302 .jump_f: if (!%8) jmp @322
0:305 .const_16s: %0 = 1                         <- ?int의 태그(some)
0:308 .mov: %1 = %7                              <- ?int의 값
0:311 .ret_y: yield ret=2, resume_off=4, done=false
0:315 .add_i16_ovf: %7 = %7 + 1 i64
0:320 .jump: jmp @298
0:322 .addr: %8 = &%0
0:325 .const_16s: %9 = 0
0:328 .store_64: [%8 + 0] = %9                   <- none
0:332 .ret_y: yield ret=2, resume_off=4, done=true
```

`ret_size=2`는 `next()`의 결과 `?int`가 태그와 값 두 슬롯이기 때문이다. `%0..%1`이 반환 슬롯, `%2..%5`가 호출 정보 네 칸(`CALL_ARG_START`), `%6`부터가 매개변수와 지역이다. 스냅샷은 `[%6, %10)`, 곧 `chk_stk frame=10`과 같은 끝까지를 덮는다. 0.4.2에서는 같은 자리가 `%6..%6`(빈 범위)이었다.

#### 런타임: 저장과 복원

`RET_GEN`(`src/vm.c:1461`)은 `z_ret_generator` → `thread.ret_generator`(`src/thread.zig:17`)로 `frame[ret_size + 4 ..]`를 `heap.new_byte_buffer`에 복사하고 `Generator` 객체를 만들어 반환 슬롯에 넣은 뒤 호출자로 돌아간다. 본문은 아직 한 줄도 돌지 않았다. 버퍼를 일반 할당이 아니라 힙에 등록된 바이트 버퍼로 잡는 이유는 panic sweep과 `single_run` sweep이 `Generator.@deinit`을 건너뛰기 때문이다(`project_coroutines.md` "제너레이터 프레임 보존 수정" 8번).

`GEN_NEXT`(`src/vm.c:1501`)는 소비자 프레임의 `base` 위에 가짜 호출 프레임을 세우고 힙 프레임을 그 위로 memcpy한다.

```c
// src/vm.c:1515~1530 (발췌)
if (base_ptr + CALL_ARG_START + gen->frame_len >= t->c.stack_end) {
    RETURN(RES_STACK_OVERFLOW);                  // 재개는 CHK_STK를 건너뛰므로 여기서 자리를 본다
}
base_ptr[0] = buildGenCallInfo(true, 4, 128);
base_ptr[1] = (u64)(pc + 4);                     // 돌아올 pc
base_ptr[2] = (u64)gen;                          // 보통 prev fp 자리에 Generator*
gen->prev_fp = stack;                            // prev fp는 Generator에
gen->running = true;
memcpy(base_ptr + CALL_ARG_START, gen->frame_ptr, gen->frame_len * sizeof(Value));
pc = gen->resume_pc;
stack = stack + ret;
```

`RET_Y`(`src/vm.c:1479`)는 반대 방향 복사를 한다. 0.4.2에는 이 memcpy가 없었다.

```c
// src/vm.c:1486~1488
// The frame runs on the consumer's stack and the next resume can be from another call site,
// so save it back to the heap. `GEN_NEXT` and `GEN_END` restore it from there.
memcpy(gen->frame_ptr, stack + ret_size + CALL_ARG_START, gen->frame_len * sizeof(Value));
```

이 설계를 C#/Rust의 상태 기계 변환과 비교하면 차이가 분명하다.

| | C# iterator · Rust `async fn` | Cyber generator |
| --- | --- | --- |
| 지역의 자리 | 생성된 구조체의 필드. 재개해도 주소가 그대로 | 힙 버퍼에 보관, 재개마다 소비자 스택의 다른 위치로 복사 |
| 재개 비용 | 상태 `switch` 한 번 | 프레임 크기에 비례하는 memcpy 두 번 |
| 자기 참조 | Rust는 `Pin`으로 move를 금지해 프레임 안 borrow를 허용 | 프레임이 매번 움직이므로 `yield`를 건너는 지역 borrow를 sema가 금지 |
| 컴파일러 비용 | CFG 변환, liveness로 필드 수를 줄임 | 없음. 바이트코드를 그대로 쓰고 `ret_gen` 끝만 되채움 |
| 저장 크기 | `yield`를 건너 살아 있는 값만 | 함수가 쓰는 레지스터 전부(liveness 무시) |

실험 6.11에서 지역 하나짜리 generator의 `next()` 100만 번이 약 25 ms, 32칸 지역 배열을 가진 generator가 약 56~62 ms였다(배열 인덱싱 비용도 섞여 있어 순수한 memcpy 비용은 아니다). 같은 조건의 fiber `resume`+`suspend` 왕복은 프레임 크기와 무관하게 약 20 ms다.

#### `yield`를 건너는 borrow와 borrow 매개변수

프레임이 재개마다 옮겨지므로 두 가지가 금지된다(`project_generator_borrow_params.md`).

- borrow 매개변수: generator는 호출보다 오래 산다. `resolveGeneratorSig`가 'A `generator fn` can not take the borrow type `&int` as a parameter. ...'로 막는다(0.4.4, `a7418c29`, F-14).
- 지역 borrow가 `yield`를 건넘: `checkNoBorrowAcrossYield`(`src/sema_stmt.zig:59`)가 `yield` 문장에서 활성 borrow가 남은 지역을 찾아 '`x` is borrowed across a `yield`. A generator moves its variables while it waits, ...'로 거부한다(0.5.3). `yield p.*`가 그 borrow의 마지막 사용이면 last-use로 그 문장에서 끝나므로 허용된다(06장의 비어휘적 borrow 종료와 같은 규칙). `^T`를 거친 borrow(`r := &acc.sum`, `acc`가 `^Acc`)는 가리키는 곳이 힙이라 허용된다.

이것은 Rust가 `Pin`으로 "움직이지 않게" 해서 자기 참조를 허용한 것과 정반대의 선택이다. Cyber는 "항상 움직인다"를 받아들이고 그 결과를 sema 검사로 막는다.

#### `take` · `collect` · `for`

`Generator`에는 `iterator() -> int`(항상 0)와 `next(idx &int)` overload가 있어 `for g() |v|:`가 된다(0.4.3). 0.5.0에 `take(n)`(`core.cy:6298`, 지연 평가, 원본을 공유해 Python `islice`처럼 이어서 돈다)이, 그 뒤 `collect()`(`core.cy:6308`)가 들어왔다. `map` · `filter` · `reduce`는 넣지 않았다(`project_generator_take.md`).

#### 옛 발견의 현재 상태

| 발견 | 0.4.2 증상 | 지금 | 근거 |
| --- | --- | --- | --- |
| F-01 | 본문 지역이 `yield`를 넘어 보존되지 않음(10, 11, 11) | 0.4.3에서 수정(`a2236c78`, 2026-11-04). 실험 6.1에서 10 11 12와 합 33 | 위 두 memcpy와 `ret_gen` 되채움 |
| F-02 | `yield`를 건넌 관리 지역이 버려질 때 segfault | 0.4.3에서 수정(`a2236c78` + `3422e526`). 실험 6.1의 `use_it()`이 정상 종료 | `yield` 값의 `semaOwn` |
| F-03 | `?int` generator 안 panic의 unwind가 호스트를 abort | 0.4.3에서 수정(`c8d85d6f`). 실험 6.2에서 `panic: boom`과 프레임 셋 | `FrameInfo.prev_context()`가 `Generator.prev_fp`를 따름 |
| F-14 | borrow 매개변수 generator가 사라진 프레임을 읽음 | 0.4.4에서 컴파일 오류(`a7418c29`). 실험 6.1 | `resolveGeneratorSig` |

### 4.3 fiber: VM 명령 세 개로 바꾸는 stackful 코루틴

#### 상태와 스택

`vmc.Fiber`(`src/vm.h:529`)는 자기 스택(`stack_ptr` · `stack_len`), 재개 지점(`pc` · `fp`), resume한 쪽의 맥락(`prev_stack_ptr` · `prev_stack_len` · `prev_fp` · `prev_pc` · `prev_fiber`), 그리고 대기 · 스케줄링 필드(`await_*`, `owner` · `owned_*`, `scope_*` · `ready_*`, `wait_registered`, `parked`)를 가진다. 스크립트 쪽 `Fiber`는 이 상태의 포인터 하나를 가진 `NoCopy` 구조체다.

`Thread.newFiber`(`src/thread.zig:568`)는 `InitFiberStackLen = 64`칸(512 B, `thread.zig:42`)짜리 스택을 잡고 진입 프레임을 오프셋 0에 둔다. 진입 프레임의 반환 주소는 정적 명령 하나 `fiber_end_code = { CodeFIBER_END }`(`src/vm.c:367`)다. 오프셋 0에 두는 것이 요령이다: 프레임 걷기(`getFrame`)가 오프셋 0을 main 프레임처럼 보고 멈추므로, 스택 성장의 포인터 패치 · 스택 트레이스 · unwind가 fiber 스택을 특별 취급하지 않아도 된다.

#### 전환

```c
// src/vm.c:1569~1608 FIBER_RESUME (발췌)
f->prev_stack_ptr = t->c.stack_ptr;  f->prev_stack_len = t->c.stack_len;
f->prev_fp = stack;  f->prev_pc = pc + 3;  f->prev_dst = pc[1];
f->prev_fiber = t->c.cur_fiber;
f->host_depth = t->c.host_depth;
f->state = FIBER_RUNNING;
...
t->c.cur_fiber = f;
t->c.stack_ptr = f->stack_ptr;  t->c.stack_len = f->stack_len;
t->c.stack_end = f->stack_ptr + f->stack_len;
pc = f->pc;  stack = f->fp;
```

`SUSPEND`(`vm.c:1610`)와 `FIBER_END`(`vm.c:1627`)는 매크로 `FIBER_SWITCH_OUT`(`vm.c:370`)으로 거꾸로 돌린다. 복사도 힙 할당도 없다. 호스트 함수가 아니라 디스패치 루프 안의 명령이므로 C 스택 프레임이 끼지 않고, 그래서 호출 깊이 어디서든 멈출 수 있다. 0.3의 `coresume`/`coyield`는 `zPushFiber`/`zPopFiber`라는 Zig 함수를 거쳤는데, 지금은 그것도 없다.

`host_depth`는 이 설계가 막아야 하는 유일한 구멍을 지킨다. `Thread.host_depth`는 호스트 함수가 VM으로 다시 들어올 때(`callFunc2`, `thread.zig:818~820`) 1 늘어난다. resume 때와 다른 깊이에서 `suspend`하면 그 사이에 C 프레임이 있다는 뜻이므로 'Cannot suspend across a host call.' panic이다. Lua의 'attempt to yield across a C-call boundary'와 같은 문제이고, Lua 5.2가 `lua_yieldk`/`lua_callk`의 continuation 함수로 푼 것과 달리 Cyber는 금지한다. 지금 스크립트에서 이 경로에 닿는 길은 없다(호스트가 VM을 되부르는 곳이 spawn 스레드 진입뿐이고 C API에 스크립트 함수 호출이 없다). 앞으로 그런 API가 생길 때를 위한 가드다.

루트 맥락(어느 fiber도 아님)의 `suspend`는 no-op이다(`vm.c:1612~1616`). Lua는 오류, Squirrel은 VM을 호스트로 돌려준다. Cyber는 `CL_YIELD`를 넣지 않기로 했다(2026-11-20).

#### 스택 성장과 borrow 패치

fiber 스택이 512 B에서 시작하므로 자주 옮겨진다. 옮겨질 때 그 스택 안을 가리키는 borrow를 고치는 일이 06장의 포인터 레이아웃 표(`get_ptr_layout`, `thread.zig:282`)다. fiber가 추가한 어려움은 "다른 스택의 프레임이 이 스택을 borrow하고 있을 수 있다"는 것이다. `scope` 블록의 fiber가 블록 밖 값을 borrow하기 때문이다. `growStackPrecise`는 자기 프레임을 고친 뒤 `Thread.patchFiberPtrs`(`thread.zig:1425`)로 스레드의 모든 멈춘 fiber의 프레임을 걸어 옮겨진 범위를 가리키는 레지스터를 고친다. 실행 중인 사슬은 걷지 않는다. borrow를 가진 fiber는 borrow를 내준 프레임의 `Scope`를 통해서만 resume되므로, borrow를 내준 스택이 실행 중일 때 borrow한 fiber는 멈춰 있다는 논증이다(`project_coroutines.md` "범위 안 borrow 구현"). 이 영역의 결함(F-156 ~ F-159)이 0.4.13에 고쳐졌다.

### 4.4 `Future`와 colorless `await`

`Future[T]`는 `^FutureValue[T]` 하나를 가진 구조체이고(`core.cy:5984`), `FutureValue`는 `shared_state`(spawn 스레드의 동기 상태, 없으면 null), `completed`, 호스트가 붙이는 `tag`, `data ?T`를 가진다(`core.cy:6007`). `await()`(`core.cy:5987`)는 컴파일 시간 builtin `@await_`로 VM 명령 `AWAIT` 하나를 낸다. 이 명령이 맥락에 따라 세 가지로 갈린다.

```text
                         AWAIT  (src/vm.c:1634)
                            │
     ┌──────────────────────┼──────────────────────────────────┐
     ▼                      ▼                                  ▼
 cur_fiber != NULL     루트, shared_state 있음            루트, shared_state 없음
 미완료 Future          (spawn 스레드의 Future)            (FutureResolver · 호스트 · timer)
     │                      │                                  │
 await_single 기록      zAwait: 상태 2/5까지              timer면 그 시각까지 잔다
 대기 표 등록           큐의 스레드 작업을 직접 돌리며     그 밖에는 메인 스레드 · host_depth 0일 때
 FIBER_SWITCH_OUT       progress epoch로 futex 대기       RES_AWAIT → eval이 CL_AWAIT로 나감
 (resume은 같은 AWAIT   (src/vm.zig:1290)                  아니면 panic
  명령을 다시 실행)
```

colorless의 근거는 이 그림의 왼쪽 가지다. `await`는 함수 시그니처를 바꾸지 않는다. 보통 함수 `fn ask(fut Future[int]) -> int`가 fiber 안 깊이 50에서 불리면 그 fiber만 멈추고, 루트에서 이미 완료된 Future로 불리면 그대로 통과한다(실험 6.4). fiber 안의 멈춤에 힙 할당이 없다: `f->await_single`에 Future를 적고 `await_ptr`가 그 필드를 가리킨다. 멈춘 fiber의 `resume`은 같은 `AWAIT` 명령을 다시 실행하므로, "대기 중인 fiber를 resume하면 본문에 들어가지 않고 바로 `.suspended`"에 따로 코드가 없다.

fiber 안의 `await`는 큐에 쌓인 spawn 작업을 직접 돌리지 않는다는 점이 루트와 다르다(`vm.zig:1262` 주석). 처음 구현은 돌렸는데, 그 작업이 fiber 안에서 끝까지 돌아 형제 fiber가 시작도 못 했다(Release 빌드 테스트가 순서로 잡았다). 그래서 큐의 작업은 루트의 `Fiber.wait_ready` · `@scope_wait`이 돌린다.

`Future.wait_any(futures [&]Future[%T]) -> int`(`core.cy:6057`)는 builtin `@await_any`가 `CALL_HOST`에 `RET_AWAIT`(2) 또는 `RET_FIBER_AWAIT`(3)를 돌려주는 방식이다(`vm.c:1031`, `1036`). 새 opcode 없이 호스트 함수 호출의 pc를 그대로 두고 나가, 재개 때 같은 호출을 다시 실행한다. fiber에서는 borrow한 목록을 그대로 쥐면 멈춘 동안 다른 맥락이 목록을 바꿀 수 있으므로 Future마다 참조를 하나씩 잡은 사본(`await_owned`)을 둔다.

### 4.5 `scope |s|:`: structured concurrency와 borrow

#### 낮추기

파서는 문장 머리의 `scope` 뒤가 `|`일 때만 블록으로 본다(다른 자리의 `scope`는 06장의 lifetime 수식어). sema의 `sema_scope_stmt`(`src/sema_stmt.zig:1799`)는 `try` 블록과 같은 방식으로 본문의 `!`를 가로채(`Proc.try_ctx`) 다음 꼴로 낮춘다.

```text
s := @scope_new()
<body>                         -- 본문의 `!` 실패: @scope_abort(&s); 오류를 semaPropagateError로 내보냄
@scope_join(&s)!               -- 끝에 닿으면 합류, 그 결과를 `!`처럼 처리
```

본문이 끝난 뒤에야 fiber가 돈다. `s.start`는 fiber를 만들어 큐에 넣을 뿐이다(`core.cy:6496`). 출구는 셋으로 나뉜다.

- 끝에 닿음: `@scope_join`.
- 본문의 `!` 실패: 취소(`abort`) 후 오류 전파.
- `return` · `break` · `continue`: 취소가 아니라 합류. `semaScopeExitJoin`(`sema_stmt.zig:2111`)이 그 문장 앞에 `s.join()!`을 넣는다. `return expr`의 식은 합류 뒤에 분석 · 실행되고, 합류 중 fiber의 오류는 문장 대신 블록을 떠난다. LSP는 그 문장에 Information 진단과 inlay hint `waits for fibers`를 낸다(0.4.15).

마지막 규칙을 비교할 때는 범위가 문법 블록인지 클로저인지를 먼저 가른다. 바깥 함수의 `return` · `break`가 범위를 직접 가로지를 수 있는 것은 블록꼴뿐이다. Trio의 `async with` nursery와 asyncio `TaskGroup`은 그때 자식을 기다린다(취소하지 않는다). Java `StructuredTaskScope`(try-with-resources)는 `join()` 없이 닫히면 `close()`가 scope를 취소하고 스레드가 끝나기를 기다린 뒤 `IllegalStateException`을 던진다. 자식이 범위보다 오래 살지 않는다는 불변식은 같지만 조기 탈출을 프로그래밍 오류로 본다. 클로저꼴(Kotlin `coroutineScope { }`, Swift `withTaskGroup`, Rust `thread::scope`)에서는 `return`이 클로저만 끝내므로 같은 질문이 "본문이 자식보다 먼저 끝나면"으로 바뀌고, 답은 셋 다 기다림이다: Kotlin은 블록과 그 안에서 시작한 coroutine이 모두 끝나야 반환하고, Swift는 정상 반환이면 남은 child task를 암묵적으로 await하고 throw면 취소한 뒤 await하며(SE-0304), Rust는 join하지 않은 스레드를 함수 반환 전에 join한다. Cyber는 블록꼴이면서 기다림 쪽이고, 본문의 오류는 Swift의 throw처럼 취소 후 합류다(`project_coroutines.md` "다른 언어의 블록 안 조기 탈출". 그 문서가 "기억, 미확인"이라 적은 Kotlin · Rust · asyncio 칸은 이 장에서 각 공식 문서로 확인했다). flake8-async ASYNC121('return, continue, and break inside a TaskGroup / Nursery can lead to counterintuitive behaviour.')이 같은 지점을 lint로 경고한다는 선례를 따라 LSP 알림을 둔 것이다.

함수 안의 `scope` 블록은 `!T` · `error` 반환이나 바깥 `try`가 필요하다. 오류가 나갈 길이 있어야 해서다. `void` fiber만 쓰는 블록에도 요구한다(규칙을 하나로). 0.5.7부터 블록의 오류 타입은 `s.start`로 시작한 fiber들의 오류 집합의 합이다(`void`는 기여 없음, 열린 `!void`가 하나라도 있으면 열린 `error`). `s.timeout(...)`은 `noteScopeTimeout`(`sema_stmt.zig:2022`)이 `TimeoutError`(`core.cy:792`)를 합친다. 블록 이름을 `s.start` · `s.active` · `s.timeout` · `s.cancel_after` 밖으로 쓰면(다른 함수에 `&&s`를 넘기는 등) 아무 fiber나 시작될 수 있으므로 열린 `error`로 본다.

#### borrow 규칙

`Scope.start`(`core.cy:6496`)는 일반적으로 borrow 인자를 받지 않는다(`sema_hint.checkScopeStartCall`, `src/sema_hint.zig:404`). 예외는 수신자가 `scope` 블록의 이름이고 둘째 인자가 리터럴 `{...}`인 호출뿐이다. 그때 `semaScopeStart`(`sema_stmt.zig:2160`)가 리터럴의 borrow 원소마다 소유 지역을 찾아 세 가지를 본다.

1. 임시 값의 borrow면 오류.
2. 소유 지역이 `scope` 지역보다 뒤에 선언됐으면 오류: 'A fiber of the `scope` block can not borrow `inner`: it is declared inside the block and is gone before the fibers are done. Declare it before the block.'
3. 그 밖에는 `checkSharedBorrow` · `checkExclusiveBorrow`를 거쳐 소유 지역의 활성 borrow 수를 올리고 블록이 끝날 때 내린다. 그동안 본문은 그 값을 resize하거나 옮기지 못하고, `&&a`는 fiber 하나에만 줄 수 있다.

"블록보다 먼저 선언"이 기준인 이유는 소멸 순서다. 본문의 지역은 본문이 끝날 때 해제되고 합류는 그 뒤다. `s`보다 먼저 선언된 지역은 어느 출구에서든 `s`보다 늦게 해제된다. 그러므로 soundness 논증은 "`s`가 소멸하기 전에 모든 fiber가 끝난다"로 줄어든다. 이 명제가 성립하는 경로는 셋이다: 정상 끝의 `@scope_join`, 조기 출구의 `s.join()!`, 그리고 그 밖의 모든 경로(오류 전파 포함)에서 `Scope.@deinit`(`core.cy:6479`)이 `run()`을 부르는 것. Rust leakpocalypse의 구멍(guard를 `Rc` 순환이나 `mem::forget`으로 누수시켜 소멸자를 건너뜀)은 여기서 블록의 `Scope`가 `NoCopy`이고 `move`할 수 없어 힙 객체나 다른 owner로 옮겨 누수시킬 길이 없다는 규칙('Cannot move `s`: it is the scope of a `scope` block, ...', 0.4.17)으로 막힌다. 남은 경로가 panic인데, 그것은 4.6 끝에서 다룬다.

일반 `fiber f(&n)`은 'Cannot borrow a stack value across fibers. The parameter type is `&int`. Use `^T`.'다(`semaFiberExpr`, `src/sema_call.zig:980`). `fiber:` 블록은 람다의 캡처 규칙(값 복사, `^T`는 공유)을 따른다.

#### `Scope.run`

블록과 `Scope.join`의 실제 스케줄러는 Cyber로 쓰인 `Scope.run`(`core.cy:6572`)이다. 런타임에 전역 스케줄러가 없다는 결정(2026-11-12 단계 3 결정 1)의 결과다.

```cy
-- src/builtins/core.cy:6572~ (요약)
while:
    if !cancelled and self.state.err != none:   -- 오류를 처음 본 바퀴에 나머지를 모두 취소
        cancelled = true
        self.cancel_all()
    if self.state.deadline and @scope_count(self.queue) > 0:
        mode := @scope_deadline_due(self.queue)  -- 1: timeout, 2: cancel_after
        ...
    child := @scope_pop(self.queue)               -- 준비 큐에서 하나
    if child == none:
        if @scope_count(self.queue) == 0: break
        if !@scope_wait(self.queue): @scope_wake_all(self.queue)
        continue
    if @bitCast(FiberStatus, @fiber_resume(child)) == .done:
        @fiber_deinit(child)
    else:
        @scope_park(self.queue, child)            -- await면 park, suspend면 큐 끝
```

fiber 진입은 `@scope_entry[Sig]`(`core.cy:6633`)다. 반환 타입이 `!void`이면 `try`로 받아 `ScopeState.err`에 첫 오류만 둔다. 실패한 fiber가 있으면 같은 바퀴의 뒤쪽 형제도 그 바퀴 안에서 취소된다(F-110 수정 뒤 확정 규칙 4).

### 4.6 취소: cancel pad를 통한 강제 unwind

#### 메커니즘

04장의 landing pad(Itanium C++ ABI에서 unwind 중 정리 코드가 실행되는 진입점)와 같은 아이디어를 바이트코드에 옮긴 것이다. 차이는 unwinder가 없다는 점이다. 멈춘 fiber의 스택에 있는 각 프레임의 반환 주소를 패드로 바꿔 놓고 fiber를 한 번 resume하면, 프레임들이 위에서부터 자기 패드를 실행하고 `return`해 결국 `FIBER_END`에 닿는다. 정상 실행 경로에는 명령이 하나도 늘지 않는다(ReleaseFast `fib(32)`와 문자열 연결 30만 회가 변경 전과 같은 0.08 s였다는 기록, `project_coroutines.md` "취소 구현").

1. sema `semaCancelPad`(`src/sema_call.zig:741`): fiber가 멈출 수 있는 IR 지점(호출 `.call` · `.call_ptr` · `.call_union` · `.call_trait` · `@call`, `suspend`, `await`)마다 정리 블록을 만든다. 내용은 `return`과 같은 `semaDestructBlock2(procBlock)` + `.ret`이라 사용자 `@deinit`이 불린다. 살아 있는 지역의 해시가 같은 연속 지점은 블록을 공유한다. 직전에 `semaCancelHoist`(`sema_call.zig:724`)가 식 중간의 소유 값(`foo(a(), b())`에서 `b()` 안에서 멈출 때 `a()`의 결과)을 지역으로 올린다.
2. bc_gen `push_cancel_site`(`src/bc_gen.zig:4039`)가 지점의 지역 맵 · `reg_end` · 인라인 사슬을 적어 두고, 함수 본문 뒤 `gen_cancel_pads`(`bc_gen.zig:4101`)가 패드를 생성한다. 표는 `cancel_table`(지점 pc → 패드 pc).
3. 런타임 `Thread.unwindFiber`(`src/thread.zig:635`): 첫 패스에서 모든 프레임에 패드가 있는지 확인하고(없으면 아무것도 바꾸지 않고 false), 둘째 패스에서 `Fiber.pc`와 각 프레임의 `base[1]`(반환 주소)을 패드로 바꾼다. `get_unwind_target`(`thread.zig:266`)이 지점을 `.pad` · `.keep` · `.unwound` 셋으로 분류한다.
4. `fiber_cancel`(`core.cy:6363`): unwind 후 resume, `.done`이 아니면(패드가 부른 `@deinit`이 다시 멈춤) 다시 unwind하고 resume한다.

`.keep`은 소멸 루틴(`@destruct` · `@partial_destruct` · builtin `@deinit` 등, `isCancelKeepFunc` `sema_call.zig:619`) 안의 지점이다. 그 프레임은 반환 주소를 바꾸지 않고 소멸을 끝까지 한 뒤 자기 호출자의 패드로 돌아간다. 사용자 `@deinit` 프레임은 보통 패드(곧 반환)이므로 사용자 코드는 더 돌지 않고, 그 아래 `@destruct`가 필드를 마저 해제한다. `.unwound`는 이미 패드 시작으로 바뀐 반환 주소다. 다시 unwind할 때 거기서 멈추므로 멈춘 횟수와 무관하게 프레임을 한 번만 걷는다(깊이 4000에서 0.51 s → 0.01 s 미만, 0.4.13).

generator 본문도 패드를 받는다. generator proc의 패드는 `.ret` 대신 `.yield{end=true}`로 끝나 `RET_Y`의 end 경로로 `gen->done`을 세우고 소비자 프레임으로 돌아간다. 실험 6.6의 (4)가 이것이다.

#### 의미론

- 취소는 타입에 나타나지 않는다. `await`는 `T`를 돌려주고 `!T`가 아니다. 사용자 코드가 취소를 잡아 삼킬 방법이 없으므로, 3.6에서 본 "취소 예외를 잡아 재시도"하는 실수가 `retry`에서 구조적으로 불가능하다(`project_schedule.md` "설계 검토와 후속").
- 취소 도중 `@deinit`이 다시 `suspend` · `await`하면 그 `@deinit`도 그 자리에서 끝난다(0.4.13. 그 전에는 'A fiber was suspended while it was cancelled.' panic). Kotlin(`finally` 안의 suspend가 곧바로 `CancellationException`)과 Trio(취소된 범위의 checkpoint가 곧바로 `Cancelled`)와 같은 선택이고, asyncio(`finally` 안 await를 끝까지 돌림)와 반대다. 근거: 취소가 Future를 기다리며 막힐 수 있고, "멈춘 함수는 더 돌지 않는다"는 규칙이 둘로 갈린다. 실험 6.6 (1)에서 `@deinit`의 `suspend` 뒤 줄이 출력되지 않는다. 같은 `@deinit`이 정상 경로에서는 `suspend` 뒤까지 돈다(6.6 (2)).
- 한 번도 resume하지 않은 fiber는 `@fiber_cancel`이 `cancelled` 플래그를 켜고 한 번 resume한다. `@fiber_entry`(`core.cy:6438`)가 `@fiber_cancelled()`를 보고 호출 없이 반환하면 진입 프레임의 매개변수(인자)가 해제된다. `Sig`를 아는 해제 함수를 따로 둘 필요가 없는 대신 fiber 시작마다 호스트 함수 호출이 한 번 든다.
- 취소할 수 없는 fiber(실행 중, 패드 없는 지점)를 소멸하면 'Fiber is still in progress.' panic이다. 'A fiber that was cancelled stopped where it can not be cancelled.'은 스크립트로 닿는 경로가 알려지지 않은 불변식 보호다.

#### panic sweep과의 비대칭

panic은 이 경로를 타지 않는다. panic은 05장에서 본 대로 스레드의 힙 페이지를 통째로 해제한다(`freeHeapPages`, `freeAllFibers`, `freeAllQueues`). 사용자 `@deinit`은 돌지 않는다. 실험 6.7: `scope` 안에서 형제 fiber가 panic하면 다른 fiber가 쥔 `Res`의 `@deinit`이 출력하지 않는다. 오류(취소)였다면 실험 6.5처럼 'closed 1', 'closed 2'가 찍혔을 것이다.

| 종료 경로 | 프레임별 정리 | 사용자 `@deinit` | 이후 VM |
| --- | --- | --- | --- |
| `return` · 정상 끝 | 블록 끝 소멸 | 돈다 | 계속 |
| fiber 오류 → 형제 취소 | cancel pad | 돈다(멈추면 거기서 끝) | 계속 |
| `Scope.timeout` · `cancel_after` | cancel pad | 돈다 | 계속 |
| panic | 없음(힙 sweep) | 돌지 않는다 | eval 종료, VM 재사용 가능 |
| `cl_vm_abandon` · interrupt | 없음(`exitFibers` 후 sweep) | 돌지 않는다 | eval 종료 |

이 비대칭이 borrow soundness에 주는 의미는 8장의 질문 1이다.

### 4.7 스케줄링: pull에서 push로

0.4.9의 `Scope.run`은 바퀴마다 모든 자식에게 `waiting()`을 물었다(pull). 기다리는 fiber N개 중 바퀴마다 하나만 깨면 N². 0.4.13은 fiber 사이의 소유 링크(`owner` · `owned_head`, `thread.setFiberOwner` `thread.zig:200`)로 "내가 돌리는 fiber의 Future만" 보게 해 헛깨움을 없앴고, 0.4.22가 futex식 대기 표와 준비 큐를 넣어 push로 바꿨다(`src/fiber_wait.zig`).

- 등록: `AWAIT`와 `RET_FIBER_AWAIT`에서 멈출 때 `zFiberRegisterWait` → `fiber_wait.register`(`fiber_wait.zig:329`)가 `Thread.waits`(키 `*FutureValue` → 대기 fiber 목록)에 넣는다. resume · 깨움 · unwind · 해제 때 뺀다. 빼기는 fiber 자신의 목록만 읽는다(스레드 해제 때 Future가 먼저 풀릴 수 있어서). 옛 `FutureValue.cont_head`(upstream의 continuation 큐 흔적)를 쓰지 않은 이유도 그것이다.
- 깨움: 같은 스레드의 완료(`FutureResolver.complete`, `cl_future_complete`, timer)가 `wakeFuture`(`fiber_wait.zig:383`)로 대기자를 꺼내 `wakeFiber`(`fiber_wait.zig:396`)한다. scope의 fiber면 그 준비 큐에 넣고, 그 큐를 기다리는 fiber(`@scope_wait`에서 멈춘 waiter)로 올라가 같은 일을 한다.
- spawn 스레드의 Future: worker는 주인 스레드의 표를 건드릴 수 없다(힙과 표는 스레드 소유, 잠금 없음). 그런 Future는 `Thread.shared_waits`에 따로 두고, 주인이 worker pool의 progress epoch가 바뀌었을 때만 확인한다(`pollShared`, `fiber_wait.zig:416`). futex의 "기대 값이 같을 때만 잔다"는 패턴이 `progressEpoch()` → 상태 확인 → `waitProgress(seen)`에 그대로 있다(`worker.zig:109`).
- park(`fiber_wait.zig:433`): resume 뒤 다시 멈춘 fiber가 이미 끝난 Future를 들고 있거나 등록되지 않았으면 바로 큐에, 아니면 `parked`로 둔다. `suspend`만 한 fiber는 큐 끝이다.

0.4.22 릴리스의 측정(ReleaseFast)은 fiber 8000개가 각자 Future를 기다리고 드라이버가 한 바퀴에 하나를 완료하는 경우 1767 ms → 6 ms다. 같은 시나리오를 ReleaseSafe로 재면 macOS 3~4 ms, Linux 4~17 ms였다(실험 6.9). 같은 기계에서 `scope` 없이 손으로 짠 pull 루프는 N=1000/2000/4000에서 37/150/601 ms로 정확히 N²였다. `Fiber.waiting` · `Fiber.wait_ready`의 계약은 그대로 pull이라, scope를 쓰지 않는 스케줄러는 여전히 이 비용을 진다.

### 4.8 timer와 시한 (0.5.10)

0.5.9까지 "시간으로 깨어나는 대기"가 없었다. `time.sleep`은 스레드 전체를 100 ms 조각으로 막아, `scope` 안 fiber 5개가 각자 100 ms를 자면 약 520 ms였다(`project_schedule.md` 측정).

1층: 스레드별 timer. `Thread.timers`는 `(at, id, target, kind)`의 이진 heap(`fiber_wait.zig:28` `Timer`, `TimerQueue = std.PriorityQueue`)이고 `Thread.timer_ids`가 target → id 표다. timer는 Future를 retain하지 않는다. 완료되지 않은 Future가 해제되면 `FutureValue.@deinit`(`core.cy:6023`)이 `@timer_forget`으로 `timer_ids`에서만 빼고, heap의 항목은 맨 앞에 올 때 버린다(같은 주소에 새로 생긴 Future와는 `id`로 가른다). 버린 항목이 산 것의 두 배를 넘으면 heap을 줄인다(`forgetTimer`, `fiber_wait.zig:75`). 처음 구현(정렬된 배열 + 선형 `isTimer`)은 마감이 흩어진 fiber 5000개에서 CPU 0.46 s, 지금은 0.17 s라는 기록이 있다.

- 발화: `fireTimers`(`fiber_wait.zig:109`)가 만료된 timer의 Future를 완료하고 `wakeFuture`한다. 대기 루프 네 곳(`zAwait`의 루트 경로, `await_any`, `fibers_wait`, `scope_wait`)과 `scope_pop`, 그리고 대기하던 fiber의 `FIBER_RESUME`(`zFireTimers`)이 먼저 부른다. 마지막 것은 `wait_ready` 없이 `resume`만 하는 손 루프가 끝나지 않던 문제(Fable 리뷰)의 수정이다.
- 잠: 기다릴 것 중 spawn 스레드 것이 아닌 것이 모두 timer면(`onlyTimers`, `fiber_wait.zig:166`) 다음 timer까지, 길어야 100 ms 잔다(`waitTimer`, `fiber_wait.zig:213`). 100 ms 상한은 `cl_vm_interrupt`를 보기 위해서다.
- `time.sleep`(`src/std/time.cy:556`): `in_fiber_()`(`time.zig:76`, 현재 fiber가 있고 `host_depth`가 같음)이면 `after(d).await()`, 아니면 예전처럼 블로킹. `time.after(d) -> Future[void]`(`time.cy:576`). 둘 다 색이 없다: `retry`가 `time.sleep`을 부르므로 fiber 안의 재시도가 모듈 수정 없이 동시성을 얻었다(실험 6.13).

2층: scope 시한. `Scope.timeout(d)`(Trio `fail_after`, Kotlin `withTimeout`)와 `Scope.cancel_after(d)`(Trio `move_on_after`)는 같은 heap에 `kind = .scope` 항목을 넣는다(`setDeadline`, `fiber_wait.zig:158`). 만료되면 `deadlineDue`(`fiber_wait.zig:139`)가 `ScopeQueue.deadline_due`를 켜고 waiter를 깨우며, `Scope.run`이 `@scope_deadline_due`로 그것을 보고 `timeout`이면 `err = TimeoutError.TimedOut`, `cancel_after`면 `cancel_all`한다. core는 `time` 모듈을 볼 수 없어서 `d %D`를 받고 `type.name(D) == 'Duration'`을 compile time에 확인한다(`set_deadline`, `core.cy:6544`). 이름만 보는 검사라는 것이 남은 한계로 기록돼 있다.

취소는 fiber가 멈춘 자리에서만 일어난다. `suspend` 없이 계산만 하는 fiber, fiber 밖에서 스레드를 막는 블로킹 I/O, spawn한 스레드의 일은 시한에 끊기지 않는다. 비동기 I/O 리액터(poll · kqueue · epoll · IOCP)가 없기 때문이고, `project_schedule.md`는 "가장 이른 마감까지 대기"가 리액터의 대기 자리이므로 나중에 fd 준비 대기를 같은 루프에 더할 수 있다고 적는다.

#### 호스트 대기 프로토콜

호스트 경계는 Lua의 `lua_resume`/`lua_yield`에 대응한다.

```text
eval ──► 루트가 호스트 Future를 기다림 ──► CL_AWAIT로 반환(스택 · 지역 · fiber · 연료 그대로)
           host: cl_vm_pending_future(s)로 무엇을 기다리는지 본다(태그로 요청 식별)
                 cl_future_complete(_error)로 완료
                 cl_vm_next_timer(vm) >= 0 이면 그 시각까지는 resume해야 자는 fiber가 이어 감
           host: cl_vm_resume ──► 같은 AWAIT(또는 CALL_HOST) 명령을 다시 실행
```

`cl_vm_resume`(`src/lib.zig:337`)은 `prepEval`을 부르지 않는다(fiber와 연료를 초기화하므로). 멈춘 동안 들어온 interrupt 요청은 지운다. 완료하지 않고 resume하면 다시 `CL_AWAIT`다. `cl_vm_next_timer`(`lib.zig:449`)는 깨울 수 있는 timer만 센다(`nextWakeNs`, `fiber_wait.zig:191`): fiber가 기다리는 Future의 timer와 fiber가 남은 scope의 시한. 변수에만 쥔 `time.after(1h)`가 아무도 완료하지 않는 대기를 한 시간 붙잡던 문제를 막은 규칙이다. 루트의 plain `await`에서 멈춘 eval에는 -1이다(그 대기는 fiber를 돌리지 않으므로 timer가 깨울 수 없다). 기다릴 것이 timer뿐인 eval은 `CL_AWAIT`로 나오지 않고 VM 안에서 잔다.

CLI도 이 프로토콜의 호스트다. `main.resumeAtTimers`(`src/main.zig:316`)는 `CL_AWAIT`인 동안 `cl_vm_next_timer`가 0 이상이면 그만큼 자고 resume하고, -1이면 'Abandoned while awaiting a future.'로 끝낸다. 실험 6.8의 첫 블록은 아무도 완료하지 않는 Future를 기다리는 fiber가 시한으로 `error.TimedOut`을 내는 경로이고, 이것이 CLI에서 `CL_AWAIT` → `cl_vm_next_timer` → `cl_vm_resume` 루프를 실제로 돈 결과다. C 호스트(`examples/libcyber/host_await.c`)는 이 작업에서 빌드하지 않았다(코드 판독).

spawn한 스레드나 호스트 함수 안(`host_depth != 0`)처럼 eval이 VM을 떠날 수 없는 곳에서 호스트만 완료할 수 있는 Future를 기다리면 panic이다: 'Cannot wait in a spawned thread for a future that the host or another context completes.'(`canSuspendEval`, `src/vm.zig:1241`, 실험 6.10), 'Cannot await across a host call.'. 다만 timer가 있으면 잔다(`sleepsForTimers`, `fiber_wait.zig:180`): 자던 fiber가 그 Future를 완료할 수 있기 때문이다.

### 4.9 `spawn f(args)`: 격리된 힙과 복사

`spawn`은 0.4.16부터 키워드다. `spawn f(a, b)`는 `@spawn(f, {a, b})`(`core.cy:6668`)로 풀린다. 첫 호출까지만 받으므로 `spawn fib(40).await()`는 `(spawn fib(40)).await()`다. 진입은 함수 이름이고, 클로저는 'A closure can not be the entry of `spawn`: what it captures stays with this thread. ...'(0.5.0), 메서드는 `spawn T.m(obj)`다.

- 인자: `@spawn`이 부르는 쪽 스레드에서 `@send(thread, ...)`로 새 스레드의 힙에 복사한다. 새 스레드는 작업이 큐에 들어간 뒤에야 돌기 시작하므로 안전하다.
- 결과(0.4.18, `project_spawn_result_ownership.md`): worker는 부모 힙을 건드리지 않는다. `@thread_entry`(`core.cy:6712`)의 결과는 spawn된 스레드의 힙에 남고, `Future.await`가 `@receive`(`core.cy:5998`)로 자기 스레드에서 `@send`해 가져온다(pull). 처음 구현은 worker가 부모 힙에 잠금 없이 할당해 Debug에서 10번 중 4번 hash map 잠금 단언으로 abort했다.
- 보낼 수 있는 값: `@check_sendable`이 compile time에 거른다. 참조 없는 값, `str`, 그리고 0.5.9부터 슬라이스 `[]T`와 레코드(`@send` · `@deinit` 없고 `NoCopy` 아님, 필드가 모두 보낼 수 있음), option · 구조체. `^T`는 아직 'Expected sendable: `^Node`. ...'다(실험 6.10). Rust의 `Send` 같은 marker trait이 아니라 "복사 루틴이 존재하는가"의 구조적 판정이다. 공유가 없으므로 `Sync`에 대응하는 것도 없다.
- 동기 상태(`FutureSyncState`, `src/sync.zig:30`): 0(진행) → 2(완료) / 3(panic) / 4(interrupt)는 worker의, 0 → 6(버림)은 owner의 `cmpxchg`다. 경쟁하는 전이는 이 둘뿐이라 `cmpxchg` 하나로 "spawn된 스레드를 누가 해제하는가"가 정확히 한 쪽에 간다(2면 owner, 6이면 worker). 5(받음)는 owner만 만든다. 상태 구조체 자체의 lifetime은 별도 `refs`(처음 2)로 "나중에 끝나는 쪽"이 해제한다.
- panic 전달(0.4.4): 실패한 스레드의 메시지를 공유 상태에 복사해 두고 기다리는 쪽이 'Spawned thread panicked: <메시지>'를 만든다. 중첩이면 접두가 겹친다(실험 6.10).
- worker pool: `CPU 수 - 1`, 최소 2(`vm.zig:170`). 0.5.9부터 `net` · `http` · `time.sleep`과 `c.blocking_begin()`/`blocking_end()`로 감싼 FFI에서 기다리는 worker는 CPU 몫에서 빠지고, 큐에 작업이 남으면 worker를 더 띄운다(`enterBlocking`, `worker.zig:445`; 상한 `MaxBlockedWorkers = 256`, `worker.zig:60`). Go가 시스템 콜 중인 goroutine의 P를 다른 M에 넘기는 것과 같은 동기다. 10코어 기계에서 100 ms씩 자는 spawn 스레드 8/64/256개가 모두 약 110 ms, 600개가 약 320 ms였다(실험 6.12). 9 + 256 = 265개씩 세 묶음이라는 계산과 맞는다.
- 기다리는 루트는 큐의 작업을 직접 돌린다(`Pool.run_queued_task`, `worker.zig:239`). pool이 꽉 찬 상태에서 각 worker가 자식을 기다리는 교착을 막고, worker가 0개인 환경에서도 진행하게 한다(0.4.4).
- 스레드는 취소되지 않는다. 버린 Future의 작업도 끝까지 돈다(타이밍에 따라 fire-and-forget이 돌기도 하고 안 돌기도 하는 것이 더 나쁘다는 결정).

### 4.10 `retry` 모듈

`retry`(`src/std/retry.cy`, 0.5.10)는 정책을 합성 대수(effect.ts `Schedule`의 `union` · `intersect` · `andThen`) 대신 값 필드를 가진 struct `Policy`와 체이닝 메서드(`spaced` · `exponential` · `fixed`, `times` · `up_to` · `cap` · `jitter`)로 둔다. 지터는 Brooker("Exponential Backoff And Jitter", AWS Architecture Blog, 2015)가 정리한 "실패한 클라이언트가 함께 재시도하지 않게"의 대칭 ±f 판이다. 언어 설계에서 흥미로운 점은 시그니처다.

```cy
-- src/std/retry.cy:185, 199, 216
fn run(policy Policy, op &OpaqueFunc[fn() -> %E!%T]) -> E!T
fn run_if(policy Policy, op &OpaqueFunc[fn() -> %E!%T], when &OpaqueFunc[fn(E) -> bool]) -> E!T
fn repeat(policy Policy, op &OpaqueFunc[fn() -> %E!void]) -> E!void
```

처음 구현은 `fn() -> !%T`를 받아 닫힌 오류 집합을 열린 `!T`로 넓혔고, `run_if`의 `err == error.TimedOt` 오타를 잡지 못했다. 이것을 라이브러리에서 우회하지 않고 언어에 `%E!%T`(오류 집합의 infer 파라미터)를 열어 고쳤다(02장 · `project_error_sets.md`). `when`이 `op` 뒤에 오는 것도 lambda 매개변수 타입을 앞 인자에서 정하기 때문이다. 실험 6.13에서 `.TimedOt`가 '`.TimedOt` is not in the error set `NetError`. Did you mean `.TimedOut`?'으로 잡힌다. 대기는 `time.sleep`이므로 fiber 안에서는 그 fiber만 자고, 취소가 오류 값이 아니라 프레임 unwind이므로 `!else`가 취소를 삼킬 수 없다.

## 5. 소스 읽기 지도

| 주제 | 위치 (c2e4dbd0) |
| --- | --- |
| generator 시그니처 변환 · borrow 매개변수 거부 | `src/sema_resolve.zig:873` `resolveGeneratorSig` |
| generator 프롤로그(`ret_gen`) | `src/sema_local.zig:97` `semaGeneratorPrologue` |
| `yield`를 건너는 borrow checking | `src/sema_stmt.zig:59` `checkNoBorrowAcrossYield` |
| `ret_gen` 생성과 프레임 끝 되채움 | `src/bc_gen.zig:3233` `gen_ret_gen`, `bc_gen.zig:733~737` |
| generator 명령 | `src/vm.c:1461` `RET_GEN`, `1479` `RET_Y`, `1501` `GEN_NEXT`, `1533` `GEN_END` |
| generator 힙 프레임 | `src/thread.zig:17` `ret_generator` |
| `Generator` · `take` · `collect` | `src/builtins/core.cy:6249`, `6298`, `6308` |
| fiber 상태 구조체 | `src/vm.h:529` `Fiber` |
| fiber 명령 | `src/vm.c:370` `FIBER_SWITCH_OUT`, `1569` `FIBER_RESUME`, `1610` `SUSPEND`, `1627` `FIBER_END`, `367` `fiber_end_code` |
| fiber 생성 · 스택 크기 | `src/thread.zig:42` `InitFiberStackLen`, `568` `newFiber` |
| fiber 진입식 검사 | `src/sema_call.zig:980` `semaFiberExpr`, `1059` `semaSpawnExpr` |
| `Fiber` API | `src/builtins/core.cy:6346~6450` |
| `AWAIT` · `wait_any`의 탈출 | `src/vm.c:1634` `AWAIT`, `1008` `CALL_HOST`(`1031` `RET_AWAIT`, `1036` `RET_FIBER_AWAIT`) |
| 루트 대기 | `src/vm.zig:1290` `zAwait`, `1235` `evalCanLeave`, `1241` `canSuspendEval` |
| scope 블록 낮추기 | `src/sema_stmt.zig:1799` `sema_scope_stmt`, `2111` `semaScopeExitJoin`, `2160` `semaScopeStart`, `2022` `noteScopeTimeout` |
| `Scope.start`의 borrow 거부 | `src/sema_hint.zig:404` `checkScopeStartCall` |
| `Scope` 런타임 | `src/builtins/core.cy:6459~6645`(`run` `6572`, `@scope_entry` `6633`) |
| cancel pad(sema) | `src/sema_call.zig:619` `isCancelKeepFunc`, `724` `semaCancelHoist`, `741` `semaCancelPad` |
| cancel pad(bc_gen) | `src/bc_gen.zig:4039` `push_cancel_site`, `4101` `gen_cancel_pads` |
| 취소 unwind | `src/thread.zig:266` `get_unwind_target`, `635` `unwindFiber`; `core.cy:6363` `fiber_cancel` |
| 대기 표 · 준비 큐 · timer | `src/fiber_wait.zig`(`register` `329`, `wakeFuture` `383`, `wakeFiber` `396`, `pollShared` `416`, `park` `433`, `fireTimers` `109`, `nextWakeNs` `191`, `waitTimer` `213`) |
| 대기 builtin | `src/builtins/core.zig:1786` `await_any`, `2458` `fibers_wait`, `2723` `scope_wait`, `2661` `scope_park` |
| `time.sleep` · `time.after` | `src/std/time.cy:556`, `576`; `src/std/time.zig:56` `sleepNs`, `76` `inFiber` |
| `retry` | `src/std/retry.cy:185~224` |
| spawn | `src/builtins/core.cy:6668` `@spawn`, `5987` `Future.await`, `5998` `@receive`; `src/sync.zig:30`; `src/worker.zig:60`, `239`, `445` |
| 호스트 대기 C API | `src/lib.zig:337` `cl_vm_resume`, `449` `cl_vm_next_timer`; `src/include/cyber.h:470~564`; `src/main.zig:316` `resumeAtTimers` |
| 결정 문서 | `docs/specs/2026-11-03-generator-and-fiber-coexistence.md`, `docs/decisions/project_coroutines.md` · `project_schedule.md` · `project_spawn_nested_await.md` · `project_spawn_result_ownership.md` · `project_generator_take.md` · `project_generator_borrow_params.md` |

## 6. 실험

모든 예제는 같은 소스를 macOS와 Linux 바이너리로 실행했다. 기능 예제 20개는 경로 표기를 빼면 두 플랫폼의 출력이 바이트 단위로 같았다(diff로 확인). 아래에는 macOS 출력을 싣고 다른 점만 따로 적는다. 시간 측정은 10코어 Apple Silicon 한 대에서 macOS는 직접, Linux는 같은 기계의 Docker(aarch64 Linux VM) 안에서 쟀다. ReleaseSafe 빌드라 릴리스 노트의 ReleaseFast 수치와 직접 비교할 수 없다.

### 6.1 generator 지역 보존(F-01 · F-02 · F-14 회귀)

```cy
-- g1_locals.cy
generator fn b() -> int:
    i := 10
    yield i
    i += 1
    yield i
    i += 1
    yield i

fn deep(n int) -> int:
    xs := [8]int{n, n, n, n, n, n, n, n}
    if n == 0:
        return xs[0]
    return deep(n - 1) + xs[7]

-- 소비자 쪽에서 호출이 끼는 경우 (옛 d2)
total := 0
for b() |v|:
    total += v + deep(30) - deep(30)
print('sum=%{total}')

-- 호출 지점이 셋 (옛 c1)
g := b()
x := g.next().?
y := g.next().?
z := g.next().?
print('%{x} %{y} %{z}')

-- 관리 타입 지역이 yield를 건넌 채 버려짐 (옛 e5)
generator fn s(n int) -> int:
    msg := 'item-%{n}-padding-padding-padding'
    yield 1
    print(msg)
    yield 2

fn use_it():
    gen := s(5)
    _ = gen.next()
    print('dropping')

use_it()

-- take / collect
generator fn nat() -> int:
    i := 0
    while:
        yield i
        i += 1

n := nat()
print(n.take(3).collect())
print(n.take(2).collect())
print(g.status())
```

```text
sum=33
10 11 12
dropping
{0, 1, 2}
{3, 4}
GeneratorStatus.suspended
```

0.4.2에서 같은 세 시나리오는 합 882, `10 <쓰레기> <쓰레기>`, segfault였다(옛 07장 2.4). 지금은 셋 다 맞다. `take`가 원본을 공유하므로 두 번째 `take(2)`는 3부터 이어 간다. 마지막 줄: 세 번째 `yield` 뒤의 generator는 아직 `.suspended`다. `.done`이 되는 것은 본문 끝에 닿는 다음 `next()`다.

borrow 규칙 두 개(실패가 요점):

```cy
-- g2_borrow_yield.cy
generator fn g() -> int:
    x := 1
    p := &x
    yield p.*
    x = 100
    yield p.*
```

```text
CompileError: `x` is borrowed across a `yield`. A generator moves its variables while it waits, so a borrow of one can not be used after `yield`. Borrow it again after the `yield`, or keep the value in a `^T`.

<ex>/g2_borrow_yield.cy:4:5:
    yield p.*
    ^~~~~~~~~
```

```cy
-- g3_borrow_param.cy
generator fn watch(p &int) -> int:
    yield p.*
    yield p.*
```

```text
CompileError: A `generator fn` can not take the borrow type `&int` as a parameter. The generator outlives the call, so pass an owned value or a `^T` pointer instead.

<ex>/g3_borrow_param.cy:1:20:
generator fn watch(p &int) -> int:
                   ^~~~~~
```

두 파일 모두 exit 1. 바이트코드(`cyber compile g4_bytecode.cy`)는 4.2에 실었다. 두 플랫폼의 덤프가 같았다.

### 6.2 generator 안의 panic(F-03 회귀)

```cy
-- g5_panic_in_gen.cy: `?int`(2슬롯) 제너레이터 본문의 panic
generator fn g() -> int:
    yield 1
    panic('boom')

for g() |v|:
    print(v)
```

```text
1
panic: boom

<ex>/g5_panic_in_gen.cy:4:5 g:
    panic('boom')
    ^
core:6285:12 Generator.next:
    return @gen_next(self.*)
           ^
<ex>/g5_panic_in_gen.cy:6:5 main:
for g() |v|:
    ^
```

0.4.2에서는 `unwindStack`의 `.gen` 분기가 반환 슬롯 1개를 가정해 이 경우 호스트가 abort했다.

### 6.3 fiber: 깊이 200에서 `suspend`, 512 B 스택의 성장

```cy
-- f1_stackful.cy
fn down(n int, log ^ArrayStore[str]) -> int:
    pad := [16]int{n, n, n, n, n, n, n, n, n, n, n, n, n, n, n, n}
    if n == 0:
        log << 'bottom: suspend'
        suspend
        log << 'bottom: resumed'
        return pad[15]
    return down(n - 1, log) + pad[0]

fn entry(depth int, log ^ArrayStore[str]):
    log << 'sum=%{down(depth, log)}'

log := ^ArrayStore[str]{}
f := fiber entry(200, log)
print(f.resume())
print(f.status())
print(f.resume())
print(f.resume())      -- done fiber: .done again, no panic
for log |l|:
    print(l)

suspend                -- root context: no-op
print('root suspend is a no-op')
```

```text
FiberStatus.suspended
FiberStatus.suspended
FiberStatus.done
FiberStatus.done
bottom: suspend
bottom: resumed
sum=20100
root suspend is a no-op
```

프레임마다 16칸 배열을 쥔 200단 재귀는 64칸 스택을 여러 번 키운다. 그 스택 위에서 멈췄다 재개해도 값(0부터 200까지의 합)이 맞다. 함수 `down`의 시그니처에는 멈춤에 대한 표시가 없다.

### 6.4 colorless `await`

```cy
-- f2_colorless.cy
fn ask(fut Future[int]) -> int:
    return fut.await() * 10          -- 보통 함수, 보통 반환 타입

fn deep(n int, fut Future[int]) -> int:
    if n == 0:
        return ask(fut)
    return deep(n - 1, fut)

fn worker(name str, fut Future[int], log ^ArrayStore[str]):
    log << '%{name}: start'
    v := deep(50, fut)               -- 깊이 50에서 await
    log << '%{name}: got %{v}'

log := ^ArrayStore[str]{}
ra := FutureResolver.new(int)
rb := FutureResolver.new(int)
a := fiber worker('a', ra.future(), log)
b := fiber worker('b', rb.future(), log)
print(a.resume())
print(b.resume())
print('waiting: %{a.waiting()} %{b.waiting()}')
print(a.resume())                    -- 대기 중이면 본문에 들어가지 않고 바로 .suspended
rb.complete(2)
print(b.resume())
ra.complete(1)
print(a.resume())
for log |l|:
    print(l)

-- 루트에서 같은 함수: 이미 완료된 Future는 그대로 통과
print(ask(Future.complete(7)))
```

```text
FiberStatus.suspended
FiberStatus.suspended
waiting: true true
FiberStatus.suspended
FiberStatus.done
FiberStatus.done
a: start
b: start
b: got 20
a: got 10
70
```

같은 `ask`가 루트에서 미완료 Future를 받으면 어떻게 되는가. CLI는 Future를 완료하는 호스트가 아니다.

```cy
-- f3_root_abandon.cy
r := FutureResolver.new(int)
f := r.future()
print('before')
print(f.await())
```

```text
before
panic: Abandoned while awaiting a future.

core:5988:5 Future.await:
    @await_(as[&FutureValue[T]] self.inner)
    ^
<ex>/f3_root_abandon.cy:4:7 main:
print(f.await())
      ^
```

eval은 `CL_AWAIT`로 나왔고, CLI의 `resumeAtTimers`는 `cl_vm_next_timer`가 -1이라 재개하지 않고 `reportAbandonedAwait`(`src/main.zig:327`)로 버렸다.

### 6.5 `scope`: borrow, 오류 취소, 조기 `return`

```cy
-- s1_scope.cy
type Conn:
    id int

fn (&Conn) @deinit():
    print('  closed %{self.id}')

fn add(out &int, n int):
    suspend
    out.* += n

fn session(id int, rounds int) -> !void:
    c := Conn{id = id}
    for 0..rounds:
        suspend
    print('  session %{id} done')

fn fail_after(n int) -> !void:
    for 0..n:
        suspend
    return error.Boom

-- (1) 블록 밖 값을 빌린다. 블록을 나갈 때 합류가 끝나 있다.
fn sum() -> !int:
    total := 0
    scope |s|:
        s.start(add, {&total, 1})
        s.start(add, {&total, 2})
    return total

-- (2) 한 fiber의 오류가 나머지를 취소한다.
fn group() -> !void:
    scope |s|:
        s.start(session, {1, 10})
        s.start(session, {2, 10})
        s.start(fail_after, {2})

-- (3) return은 취소가 아니라 합류. return 식은 fiber가 끝난 뒤에 계산된다.
fn early(out &int) -> !int:
    scope |s|:
        s.start(add, {out, 5})
        return out.*
    return -1

print('sum=%{sum()!}')
print('group:')
try:
    group()!
else |err|:
    print('  err=%{err}')
x := 0
print('early=%{early(&x)!}')
```

```text
sum=3
group:
  closed 1
  closed 2
  err=error.Boom
early=5
```

(2)에서 'session N done'은 찍히지 않고 'closed N'만 찍힌다: 사용자 코드는 멈춘 자리 뒤로 더 돌지 않고 `Conn.@deinit`만 돈다. (3)에서 `return out.*`는 5다. 식이 합류 전에 계산됐다면 0이었다. (3)은 `out`이 매개변수(블록보다 먼저 선언된 값)라 `s.start`가 borrow를 받는다.

borrow 규칙의 두 실패:

```cy
-- s3_scope_inner_borrow.cy
fn add(out &int, n int):
    out.* += n

fn f() -> !void:
    scope |s|:
        inner := 0
        s.start(add, {&inner, 1})
```

```text
CompileError: A fiber of the `scope` block can not borrow `inner`: it is declared inside the block and is gone before the fibers are done. Declare it before the block.

<ex>/s3_scope_inner_borrow.cy:7:23:
        s.start(add, {&inner, 1})
                      ^~~~~~
```

```cy
-- s4_fiber_borrow.cy
fn bump(n &int):
    n.* += 1
n := 1
f := fiber bump(&n)
```

```text
CompileError: Cannot borrow a stack value across fibers. The parameter type is `&int`. Use `^T`.

<ex>/s4_fiber_borrow.cy:4:6:
f := fiber bump(&n)
     ^~~~~~~~~~~~~~
```

### 6.6 취소의 세부

```cy
-- c1_cancel.cy
type Res:
    id int

fn (&Res) @deinit():
    print('  deinit %{self.id}: begin')
    suspend
    print('  deinit %{self.id}: after suspend')

fn inner(n int):
    r := Res{id = n}
    if n == 0:
        suspend
        print('never')
        return
    inner(n - 1)

-- (1) 깊이 3에서 멈춘 fiber를 cancel: 안쪽부터 바깥으로 @deinit
f := fiber inner(3)
_ = f.resume()
print('cancel(1):')
print(f.cancel())
print(f.status())

-- (2) 정상 경로: @deinit 안의 suspend는 그대로 멈춘다
fn normal():
    r := Res{id = 9}

g := fiber normal()
print('normal:')
print(g.resume())
print(g.resume())

-- (3) 한 번도 resume하지 않은 fiber의 cancel
h := fiber inner(1)
print('cancel(never resumed): %{h.cancel()}')

-- (4) 제너레이터 본문 안에서 멈춘 fiber의 취소
generator fn gen() -> int:
    r := Res{id = 42}
    suspend
    yield 1

fn consume():
    for gen() |v|:
        print('got %{v}')

k := fiber consume()
_ = k.resume()
print('cancel(generator body):')
print(k.cancel())
```

```text
cancel(1):
  deinit 0: begin
  deinit 1: begin
  deinit 2: begin
  deinit 3: begin
true
FiberStatus.done
normal:
  deinit 9: begin
FiberStatus.suspended
  deinit 9: after suspend
FiberStatus.done
cancel(never resumed): true
cancel(generator body):
  deinit 42: begin
true
```

(1)은 0.4.13의 규칙을 그대로 보여 준다. 각 `@deinit`은 `suspend`에서 다시 멈추고, `fiber_cancel`이 그 자리를 다시 unwind해 'after suspend' 없이 다음 프레임으로 간다. 네 프레임에 네 번의 재unwind가 일어났지만 `.unwound` 표지 덕분에 프레임 걷기는 매번 새로 멈춘 프레임까지만 간다. (2)는 같은 `@deinit`이 취소가 아닐 때는 끝까지 돈다는 대조군이다. (4)는 generator proc의 패드(`.yield{end=true}`)가 generator를 끝내고 소비자 `consume`의 패드로 돌아가는 경로다.

### 6.7 panic은 `@deinit`을 부르지 않는다

```cy
-- s2_panic_sweep.cy
type Res:
    id int

fn (&Res) @deinit():
    print('deinit %{self.id}')

fn hold(id int) -> !void:
    r := Res{id = id}
    for 0..5:
        suspend

fn boom() -> !void:
    suspend
    panic('boom')

fn run() -> !void:
    scope |s|:
        s.start(hold, {1})
        s.start(boom, {})

print('start')
run()!
print('not reached')
```

```text
start
panic: boom

<ex>/s2_panic_sweep.cy:15:5 boom:
    panic('boom')
    ^
core:6640:13 @scope_entry[<FuncSig>]:
            @call(func, &args)!
            ^
core:6607:34 Scope.run:
        if @bitCast(FiberStatus, @fiber_resume(child)) == .done:
                                 ^
core:6519:5 Scope.join:
    self.run()
    ^
core:6570:12 @scope_join:
    return s.join()
           ^
<ex>/s2_panic_sweep.cy:18:5 run:
    scope |s|:
    ^
<ex>/s2_panic_sweep.cy:23:1 main:
run()!
^
```

'deinit 1'이 없다. 트레이스는 fiber 스택에서 `Fiber.prev_*`로 resume 지점의 스택으로 넘어가 이어 붙는다(`allocContextTrace`).

### 6.8 시한과 호스트 대기 루프

```cy
-- s5_timeout_hostwait.cy
use time
-- 아무도 완료하지 않는 Future를 기다리는 fiber.
fn stuck(f Future[int]) -> !void:
    _ = f.await()

r := FutureResolver.new(int)
t0 := time.monotonic()
try:
    scope |s|:
        s.timeout(time.millis(50))
        s.start(stuck, {r.future()})
else |err|:
    print('%{err} after ~%{if ((time.monotonic() - t0).millis() >= 50) '>= 50 ms' else '< 50 ms'}')

scope |s|:
    s.start(stuck, {r.future()})
```

```text
error.TimedOut after ~>= 50 ms
panic: Abandoned while awaiting a future.

core:6599:17 Scope.run:
            if !@scope_wait(self.queue):
                ^
core:6519:5 Scope.join:
    self.run()
    ^
core:6570:12 @scope_join:
    return s.join()
           ^
<ex>/s5_timeout_hostwait.cy:15:1 main:
scope |s|:
^
```

첫 블록: `@scope_wait`이 기다릴 것이 호스트만 완료할 수 있는 Future와 scope 시한이라 eval은 `CL_AWAIT`로 나오고, CLI는 `cl_vm_next_timer`(약 50 ms)만큼 자고 resume한다. 시한이 발화해 `error.TimedOut`. 둘째 블록은 시한이 없어 `cl_vm_next_timer`가 -1이고 CLI가 버린다. 0.5.9까지는 첫 블록도 바로 '버려진 await'였다(`project_schedule.md` "2층 구현").

측정 주의: Docker로 실행할 때 처음에는 stdout과 stderr를 컨테이너 밖에서 따로 받아 줄 순서가 섞였다(`... >= 50 mspanic: ...`). 컨테이너 안에서 `2>&1`로 합치면 위와 같다. 바이너리의 차이가 아니라 측정 방법의 산물이다.

### 6.9 timer와 준비 큐 시간

```cy
-- t1_sleep.cy
use time

fn nap(ms int, log ^ArrayStore[str]) -> !void:
    time.sleep(time.millis(ms))
    log << '%{ms}'

fn ms_since(t0 time.Duration) -> int:
    d := time.monotonic() - t0
    return d.millis()

-- (1) fiber 5개가 각자 60~100 ms: fiber만 잔다
log := ^ArrayStore[str]{}
t0 := time.monotonic()
scope |s|:
    for 0..5 |i|:
        s.start(nap, {100 - i * 10, log})
el := ms_since(t0)
print('scope of 5 x ~100ms: %{if (el < 150) 'under 150 ms' else 'over 150 ms'}')
out := ''
for log |l|:
    out += l + ' '
print('wake order: %{out}')

-- (2) 루트의 time.sleep은 스레드를 막는다
t1 := time.monotonic()
time.sleep(time.millis(30))
time.sleep(time.millis(30))
el2 := ms_since(t1)
print('root 2 x 30ms: %{if (el2 >= 60) '>= 60 ms' else '< 60 ms'}')

-- (3) time.after와 wait_any: 먼저 오는 timer
futs := []Future[void]{time.after(time.millis(80)), time.after(time.millis(20)), time.after(time.millis(50))}
print('first due: %{Future.wait_any(futs)}')

-- (4) Scope.timeout: error.TimedOut
fn fetch(name str, ms int, log ^ArrayStore[str]) -> !void:
    time.sleep(time.millis(ms))
    log << name

log2 := ^ArrayStore[str]{}
try:
    scope |s|:
        s.timeout(time.millis(100))
        s.start(fetch, {'a', 20, log2})
        s.start(fetch, {'b', 5000, log2})
else |err|:
    print('timeout: %{err}, finished=%{log2.len()}')

-- (5) Scope.cancel_after: 오류 없이 끝
fn tick(log ^ArrayStore[str]) -> !void:
    while:
        time.sleep(time.millis(10))
        log << 't'

log3 := ^ArrayStore[str]{}
scope |s|:
    s.cancel_after(time.millis(55))
    s.start(tick, {log3})
print('cancel_after: ticks=%{log3.len()}, no error')
```

```text
scope of 5 x ~100ms: under 150 ms
wake order: 60 70 80 90 100 
root 2 x 30ms: >= 60 ms
first due: 1
timeout: error.TimedOut, finished=1
cancel_after: ticks=4, no error
```

깨는 순서가 시작 순서(100, 90, ...)가 아니라 마감 순서다. (5)의 tick 수는 sleep 10 ms에 루프 비용이 더해져 4였다(두 플랫폼 같음).

실제 ms(`t2_timing.cy`, 세 번씩. 코드는 `t1`과 같은 `nap`, 그리고 fiber N개가 각자 `FutureResolver`의 Future를 기다리고 드라이버 fiber가 한 바퀴에 하나씩 완료하는 시나리오):

| 시나리오 | macOS(직접) | Linux(Docker) |
| --- | --- | --- |
| fiber 5개 × `time.sleep(100 ms)` | 101~102 ms | 103~110 ms |
| fiber 2000개 × `time.sleep(50 ms)` | 52 ms | 54~63 ms |
| 준비 큐, N=8000 | 3~4 ms | 4~17 ms |

0.5.9의 같은 첫 시나리오는 약 520 ms(`project_schedule.md`, ReleaseFast)였다. 그 빌드로 직접 재지는 않았다.

pull 루프와의 대조(`t3_pull_vs_push.cy`): `scope` 없이 바퀴마다 모든 fiber에 `status()` · `waiting()`을 묻고 하나씩 완료하는 손 스케줄러.

```cy
-- t3_pull_vs_push.cy (핵심)
while sum.* < n:
    if next < n:
        rs[next].complete(1)
        next += 1
    for 0..n |i|:
        if fs[i].status() != .done and !fs[i].waiting():
            _ = fs[i].resume()
```

| N | macOS | Linux |
| --- | --- | --- |
| 1000 | 37 ms | 38 ms |
| 2000 | 150 ms | 151 ms |
| 4000 | 601 ms | 606 ms |

N을 두 배로 하면 네 배: 0.4.22 전의 `Scope.run`이 지던 N²이 손 루프에는 그대로 남아 있다.

### 6.10 spawn

```cy
-- p1_spawn.cy
use time

type Point:
    x int
    y int

-- 0.5.9: 슬라이스와 레코드가 스레드를 건넌다 (복사)
fn centroid(ps []Point) -> Point:
    sx := 0
    sy := 0
    for ps |p|:
        sx += p.x
        sy += p.y
    return {x = sx / ps.len(), y = sy / ps.len()}

ps := []Point{{x=0, y=0}, {x=4, y=2}, {x=8, y=4}}
c := spawn centroid(ps).await()
print('centroid %{c.x} %{c.y}')

fn label(n int) -> []str:
    return {'n=%{n}', 'twice=%{n * 2}'}
print(spawn label(21).await())

-- 중첩 spawn과 panic 메시지 전달 (0.4.4)
fn leaf(n int) -> int:
    if n < 0:
        panic('negative %{n}')
    return n + 1
fn mid(n int) -> int:
    return spawn leaf(n).await()
print(spawn mid(40).await())

-- 0.5.9: 잠자는 작업은 CPU 몫에서 빠진다. 64개 x 100 ms
fn nap(ms int) -> int:
    time.sleep(time.millis(ms))
    return ms
t0 := time.monotonic()
futs := ^ArrayStore[Future[int]]{}
for 0..64:
    futs << spawn nap(100)
total := 0
for 0..futs.len() |i|:
    total += futs[i].await()
el := (time.monotonic() - t0).millis()
print('64 threads x 100 ms sleep: total=%{total}, %{if (el < 400) 'under 400 ms' else 'over 400 ms'}')

print(spawn mid(-1).await())
```

```text
centroid 4 2
{'n=21', 'twice=42'}
41
64 threads x 100 ms sleep: total=6400, under 400 ms
panic: Spawned thread panicked: Spawned thread panicked: negative -1

core:5988:5 Future.await:
    @await_(as[&FutureValue[T]] self.inner)
    ^
<ex>/p1_spawn.cy:47:7 main:
print(spawn mid(-1).await())
      ^
```

중첩 `spawn ... .await()`는 0.4.2에서 Zig `@panic("TODO")`로 호스트를 abort시키던 경로다(F-07, 0.4.4 `56af553f`).

```cy
-- p3_sendable.cy
type Node:
    v int
fn get(n ^Node) -> int:
    return n.v
print(spawn get(^Node{v=1}).await())
```

```text
CompileError: Expected sendable: `^Node`. `spawn` copies its arguments and its result to the other thread, which takes values without references, `str`, and slices, options and structs of those. A `NoCopy` struct or one with `@deinit` needs a method `@send(dst Thread) -> Self`; a box `^T` cannot be sent yet.

core:6692:9:
        meta.error('Expected sendable: `' + type.name(T) + '`. `spawn` copies its arguments and its result to the ' +
        ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
While specializing `@check_sendable[^Node]` here:
core:6677:9:
        @check_sendable(param.type)
        ^~~~~~~~~~~~~~~~~~~~~~~~~~~
While specializing `@spawn[<FuncSig>]` here:
<ex>/p3_sendable.cy:5:7:
print(spawn get(^Node{v=1}).await())
      ^~~~~~~~~~~~~~~~~~~~~
```

오류 위치가 사용자 코드가 아니라 `core`의 템플릿 본문이고, 사용자 위치는 "While specializing" 사슬 끝에 있다. 검사가 sema의 진입식이 아니라 `@spawn` 템플릿 안의 `meta.error`이기 때문이다. C++ 템플릿 오류와 같은 구조다.

```cy
-- p4_spawn_local_future.cy
fn wait_local() -> int:
    r := FutureResolver.new(int)
    return r.future().await()
print(spawn wait_local().await())
```

```text
panic: Spawned thread panicked: Cannot wait in a spawned thread for a future that the host or another context completes.

core:5988:5 Future.await:
    @await_(as[&FutureValue[T]] self.inner)
    ^
<ex>/p4_spawn_local_future.cy:4:7 main:
print(spawn wait_local().await())
      ^
```

### 6.11 전환 비용

```cy
-- b1_switch_cost.cy (핵심)
const N = 1000000
generator fn small() -> int:
    i := 0
    while:
        yield i
        i += 1

generator fn wide() -> int:
    a := [32]int(0)
    i := 0
    while:
        a[i % 32] = i
        yield a[i % 32]
        i += 1

fn spin(n int):
    for 0..n:
        suspend
-- 각 generator에서 next() N번, fiber spin(N)을 끝까지 resume,
-- generator · fiber 10만 개를 만들고 한 번씩 재개
```

| 측정(두 번 실행) | macOS | Linux |
| --- | --- | --- |
| generator `next()` 100만 번, 지역 하나 | 25 ms | 25~29 ms |
| generator `next()` 100만 번, 32칸 배열 지역 | 56 ms | 62 ms |
| fiber `resume` + `suspend` 100만 번 | 20 ms | 20 ms |
| generator 10만 개 생성 + 한 번 재개 | 13~14 ms | 16 ms |
| fiber 10만 개 생성 + 한 번 재개 | 19~20 ms | 33~34 ms |

generator 재개 비용은 프레임 크기에 따라 늘고(`wide`는 인덱싱 비용이 섞여 있으므로 증가분 전부가 memcpy는 아니다), fiber는 일정하다. fiber 생성의 플랫폼 차이(약 1.7배)는 이 실험의 유일하게 큰 차이다. fiber마다 `Thread.alloc`으로 상태와 스택 두 번을 할당하므로 musl의 할당기가 원인이라고 추정하지만 확인하지 않았다.

이 실험을 만들다가 이 장과 무관한 결함 하나를 찾았다. `[32]int{}`는 길이 32가 아니라 `[0]int`가 되고 인덱싱이 'Out of bounds index: 0' panic이다(9장 끝 "발견" 참고). 그래서 `[32]int(0)`을 썼다.

### 6.12 blocking worker

```cy
-- p2_blocking_ms.cy
use time
fn nap(ms int) -> int:
    time.sleep(time.millis(ms))
    return ms
for {8, 64, 256, 600} |n|:
    t0 := time.monotonic()
    futs := ^ArrayStore[Future[int]]{}
    for 0..n:
        futs << spawn nap(100)
    for 0..futs.len() |i|:
        _ = futs[i].await()
    print('%{n} threads x 100 ms sleep: %{(time.monotonic() - t0).millis()} ms')
```

| n | macOS | Linux |
| --- | --- | --- |
| 8 | 106~111 ms | 104~110 ms |
| 64 | 110~113 ms | 108~111 ms |
| 256 | 115~126 ms | 111~114 ms |
| 600 | 319 ms | 323 ms |

두 플랫폼 모두 `nproc` 10, 곧 CPU worker 9개 + blocking 상한 256개다. 600개는 세 묶음.

### 6.13 `retry`

```cy
-- r1_retry.cy
use retry
use time

type NetError error:
    case TimedOut
    case Refused

fn flaky(count ^int) -> NetError!int:
    count.* += 1
    if count.* < 3:
        return error.TimedOut
    return 42

-- 정책은 값: 지연 수열을 직접 볼 수 있다
p := retry.exponential(time.millis(100)).cap(time.millis(500)).times(5)
out := ''
for 1..7 |i|:
    out += '%{p.delay(i).millis()} '
print('delays(ms): %{out}')

n := ^0
v := retry.run(retry.spaced(time.millis(5)).times(5), |_| flaky(n))!
print('value=%{v} attempts=%{n.*}')

-- run_if: when은 op의 오류 집합 NetError를 받는다
m := ^0
w := retry.run_if(retry.spaced(time.millis(5)).times(5), |_| flaky(m), |err| err == .TimedOut)!
print('value=%{w} attempts=%{m.*}')

-- 포기하면 마지막 오류. 결과 타입은 NetError!int 그대로
fn always(count ^int) -> NetError!int:
    count.* += 1
    return error.Refused
k := ^0
try:
    print(retry.run(retry.spaced(time.millis(1)).times(2), |_| always(k))!)
else |err|:
    print('gave up: %{err} after %{k.*}')
```

```text
delays(ms): 100 200 400 500 500 500 
value=42 attempts=3
value=42 attempts=3
gave up: error.Refused after 3
```

`p.delay(0)`은 'Expected a retry of 1 or more, found 0.' panic이다(재시도 번호는 1부터). 처음 쓴 예제가 0부터 돌다가 이것을 만났다.

```cy
-- r2_retry_typo.cy
use retry
use time

type NetError error:
    case TimedOut

fn flaky() -> NetError!int:
    return error.TimedOut

w := retry.run_if(retry.spaced(time.millis(5)).times(2), |_| flaky(), |err| err == .TimedOt)!
```

```text
CompileError: `.TimedOt` is not in the error set `NetError`. Did you mean `.TimedOut`? Its name is `TimedOut`.

<ex>/r2_retry_typo.cy:10:84:
w := retry.run_if(retry.spaced(time.millis(5)).times(2), |_| flaky(), |err| err == .TimedOt)!
                                                                                   ^~~~~~~~
```

fiber 안의 재시도는 겹친다.

```cy
-- r3_retry_fibers.cy
use retry
use time

fn job(name str, fails int, log ^ArrayStore[str]) -> !void:
    n := ^0
    v := retry.run(retry.spaced(time.millis(50)).times(5), |_|)!:
        n.* += 1
        if n.* <= fails:
            return error.NotYet
        return n.*
    log << '%{name} ok after %{v}'

log := ^ArrayStore[str]{}
t0 := time.monotonic()
scope |s|:
    s.start(job, {'a', 2, log})    -- 2번 실패, 대기 2 x 50 ms
    s.start(job, {'b', 3, log})    -- 3번 실패, 대기 3 x 50 ms
el := (time.monotonic() - t0).millis()
for log |l|:
    print(l)
print('elapsed %{if (el < 200) 'under 200 ms (overlapped)' else '200 ms or more (serial)'}')
```

```text
a ok after 3
b ok after 4
elapsed under 200 ms (overlapped)
```

차례로 잤다면 250 ms다. 블록 lambda의 결과 타입(`!int`)은 `return` 값에서 추론됐다(0.5.10의 `semaLambdaMultiInferRet`).

## 7. 0.4.2 → 0.5.10: 무엇이 왜 바뀌었나

0.4.2의 상태: 코루틴은 `#[generator]` 하나였고 본문 지역을 보존하지 못했다(F-01). `src/fiber.zig`와 `vm.h`의 `Fiber`는 어디서도 쓰지 않는 잔재였다. `spawn(fn, {args})`와 `Future.await()`는 있었지만 비-main 스레드의 `await`는 `@panic("TODO")`였고, 취소 · 구조적 동시성 · 호스트 대기 · timer는 없었다.

| 릴리스 | 변화 | 근거 |
| --- | --- | --- |
| 0.4.3 | generator 프레임 보존(F-01 · F-02), generator 프레임을 지나는 unwind · 트레이스(F-03), generator 밖 `yield`의 컴파일러 segfault → 오류, generator의 `for` | `a2236c78` · `3422e526` · `c8d85d6f`, `project_coroutines.md` |
| 0.4.4 | spawn 스레드 안 `await`가 블록(abort 대신), 큐 작업을 기다리는 쪽이 직접 실행, panic 메시지 전달(F-07). generator borrow 매개변수 거부, `?&T`가 borrow 컨테이너(F-14) | `56af553f` · `a7418c29` |
| 0.4.5 | `Generator`가 `NoCopy`(F-94), spawn이 `bool` · `float` · enum 등을 보냄(F-65) | 0.4.5 노트 |
| 0.4.7 | `generator fn` 선언(속성 제거), `fiber` · `suspend` · `Fiber`, `.paused` → `.suspended` | spec 결정, "Fiber 구현" |
| 0.4.8 | `CL_AWAIT` · `cl_vm_resume` · 호스트 Future C API · 태그, `Future.wait_any`, 피연산자 평가 순서 좌→우, `yield` 식 임시 값 누수(F-97) | "단계 1 구현" |
| 0.4.9 | fiber 안 `await`가 fiber만 멈춤(단계 3), `Fiber.wait_ready` · `waiting`, `scope \|s\|:` 블록, 취소(cancel pad), 진행 중인 fiber의 소멸이 panic 대신 취소, 블록 밖 값 borrow | "단계 3 구현", "구조적 동시성" |
| 0.4.11 | `release` · `Generator.end`가 부른 `@deinit` 안의 fiber 취소, spawn을 기다리는 spin 제거(futex epoch), `deny_spawn` | "`@deinit` 안의 취소" |
| 0.4.13 | 취소 중 다시 멈춘 `@deinit`을 그 자리에서 끝냄, 소유 링크로 중첩 scope 대기 2.7 s → 0.23 s, 스택 이동 보정 F-156 ~ F-159 | "취소 도중 다시 멈춘 `@deinit`", "fiber의 소유 링크" |
| 0.4.15 | LSP: scope 출구 Information 진단과 inlay hint | "우리 쪽 안" |
| 0.4.16 | `spawn f(args)` 키워드(깨지는 변경), `fiber`와 `spawn`은 첫 호출까지만 받음 | 2026-11-20 결정 |
| 0.4.17 | `scope` 블록 본문이 바깥 변수를 move 가능, 블록 이름은 move 불가 | `project_last_use.md` |
| 0.4.18 | spawn 결과를 기다리는 쪽이 pull, 버린 future의 스레드 해제(상태 6), 공유 상태 `refs` | `project_spawn_result_ownership.md` |
| 0.4.22 | `Scope.run`의 준비 큐와 futex식 대기 표(N² → N, 8000개 1.8 s → 6 ms) | "Scope 준비 큐" |
| 0.5.0 | 람다 값 복사 캡처(`fiber:` 포함), 클로저 spawn 진입 오류 문구, `Generator.take`, `time.sleep(Duration)` | `project_closure_copy_capture.md`, `project_generator_take.md` |
| 0.5.3 | generator 지역 borrow가 `yield`를 건너면 오류 | `project_generator_borrow_params.md` 4 |
| 0.5.7 | `scope` 블록의 오류 = fiber 오류 집합의 합, `Scope.start`가 `E!void` 받음 | 0.5.7 노트 |
| 0.5.9 | spawn이 슬라이스 · 레코드를 주고받음, blocking worker가 CPU 몫에서 빠짐(+256), `spawn f(move x)` | 0.5.9 노트 |
| 0.5.10 | 스레드별 timer heap, fiber 안 `time.sleep`이 그 fiber만 멈춤, `time.after`, `Scope.timeout` · `cancel_after`, `cl_vm_next_timer`, `retry` 모듈과 `%E!%T` | `project_schedule.md` |

흐름을 한 문장으로 줄이면: 0.4.3 ~ 0.4.8은 "upstream이 남긴 잔재를 동작하는 코드로 바꾸고 호스트 경계를 연 구간", 0.4.9 ~ 0.4.13은 "구조적 동시성과 취소를 넣고 그 의미론의 모서리(소멸자 안의 멈춤, 스택 이동)를 닫은 구간", 0.4.22 ~ 0.5.10은 "스케줄러를 pull에서 push로, 시간을 일급 대기 원천으로 바꾼 구간"이다. 각 단계의 계기는 대개 tars-agent의 요청(0.4.8 `CL_AWAIT`)이나 예제가 드러낸 마찰(0.5.10 `retry`의 블록 lambda 추론, `%T type` 우회의 결함, 함수 값 borrow 호출)이었다.

## 8. 열린 문제 · 건전성 구멍 · 미완 지점

연구 과제로 적는다. 각 항목에 지금 확인된 사실과 남은 질문을 나눈다.

1. scope borrow의 soundness 논증. 확인된 것: 정상 끝 · 조기 출구 · 오류 전파 · `Scope.@deinit` 경로에서 합류가 일어나고, `s`를 move할 수 없어 소멸자 건너뛰기(Rust leakpocalypse)가 막힌다. 남은 것: panic은 합류 없이 힙을 sweep한다(실험 6.7). "메모리를 통째로 버리므로 dangling을 관찰할 코드가 없다"는 주장은 panic 뒤에 그 스레드의 어떤 스크립트 코드도 돌지 않는다는 전제에 기댄다. 임베딩 호스트가 panic 뒤 같은 VM으로 다시 eval하는 것은 새 힙에서 시작하므로 맞아 보이지만, 호스트가 쥔 `CLFuture` 포인터(retain 규칙의 "panic 뒤에는 잊는다")처럼 VM 밖으로 나간 참조가 있으면 경계가 흐려진다. 이 논증을 형식화할 수 있는가.
2. 취소 중 다시 멈춘 `@deinit`의 의미론. 지금 규칙은 "그 `@deinit`도 멈춘 자리에서 끝나고 나머지 필드는 keep 프레임이 해제한다"이다. 이것은 Kotlin `NonCancellable`이나 Trio shielded cancel scope가 제공하는 "정리 중에는 취소를 막고 끝까지 기다린다"를 표현할 수 없다는 뜻이다. 비동기 정리(소켓 graceful close, 원격 롤백)를 `@deinit`에 둘 수 없다면 어디에 두는가. shield 개념을 넣으면 "멈춘 함수는 더 돌지 않는다"는 단일 규칙과 어떻게 공존하는가.
3. cancel pad가 덮지 못하는 임시 값. `seq_pending`이 덮지 않는 식 모양의 임시 값은 취소 때 누수된다고 기록돼 있고, 2026-11-14 탐침(식 모양 35가지)에서 `move x`만 새어 고쳤다. 탐침 기반이므로 완전성 증명은 없다. sema의 소유 추적과 bc_gen 임시 레지스터 사이의 불일치를 체계적으로 찾는 방법(예: 모든 호출 지점에서 Debug 누수 검사를 켠 differential 실행)이 있는가.
4. 취소의 범위. fiber는 멈춘 자리에서만 취소되고, 계산만 하는 fiber · 블로킹 I/O · spawn 스레드는 시한에 끊기지 않는다. Go의 비동기 선점(신호 기반)이나 Loom의 블로킹 시스템 콜 감싸기 없이 이것을 줄이는 길은 (a) 컴파일러가 루프 백엣지에 취소 checkpoint를 넣는 것(이미 fuel · interrupt 검사점이 백엣지와 호출에 있다, 05장), (b) I/O 리액터다. (a)는 사용자 코드 사이 임의 지점에서 취소가 일어나게 하므로 cancel pad를 모든 백엣지로 넓혀야 한다. 비용은?
5. `CL_AWAIT`과 reactor 통합. `cl_vm_next_timer`는 "다음 시각에 resume하라"는 단일 정수다. 호스트가 epoll/kqueue 루프를 이미 가진 경우에는 충분하지만, VM 쪽에 fd 대기가 생기면 호스트는 fd 목록도 받아야 한다(libuv의 backend fd 노출 같은 설계). 또 Windows에서는 호스트 sleep이 VM 시계보다 일찍 끝나 다시 `CL_AWAIT`가 될 수 있다고 적혀 있다. 시계 원천을 호스트와 공유하는 API가 필요한가.
6. 손 스케줄러의 N². `Fiber.waiting` · `wait_ready`의 계약은 pull로 남았다(실험 6.9). 준비 큐를 스크립트에 노출해(`Fiber.wait_ready`가 깬 fiber를 돌려주는 식) 손 루프도 O(깨어난 수)로 만들 수 있는가. 아니면 `scope`만 권하는 것으로 충분한가.
7. spawn 경계의 복사 비용. 유일 소유 값은 복사 없이 스레드를 넘을 수 있다(`spawn f(move x)`가 0.5.9에 들어왔지만 `@send`가 있는 `NoCopy` 값의 move다). 06장의 last-use 분석으로 "마지막 사용인 인자"를 자동으로 move-send하면 Swift의 `sending` 매개변수(SE-0430)와 비슷한 효과가 난다. 다만 Cyber의 스레드는 힙이 다르므로 move가 곧 힙 간 이전이고, 힙이 스레드 소유라는 불변식을 어떻게 유지하는가가 핵심이다.
8. `Sendable`의 이름과 실제. 문서는 `Sendable`을 말하지만 구현은 `@check_sendable`의 구조적 판정이다. `^T`는 보낼 수 없다. Erlang식 깊은 복사로 `^T`를 보낼 것인가, Swift식 actor 격리를 넣을 것인가는 열려 있다.
9. generator 저장 크기. 지금은 함수가 쓰는 레지스터 전부를 `yield`마다 두 번 복사한다. `yield` 지점의 liveness로 복사 범위를 줄이면(C#/Rust 변환이 필드 수를 줄이는 것과 같은 정보) 비용이 줄지만, 패드와 포인터 레이아웃이 그 범위를 알아야 한다. 이득이 생기는 프레임 크기의 문턱은 어디인가(실험 6.11의 25 → 56 ms가 출발점).
10. `CL_YIELD`의 부재와 루트 `suspend` no-op. 어느 언어의 선례와도 다른 선택이다(Lua 오류, Squirrel 호스트 양보, Ruby · Python · Kotlin 오류). 모델이 쓰는 스크립트 관점(설계 원칙 6)에서 조용한 no-op이 실수를 숨기는지, 오류가 나은지는 측정할 수 있는 질문이다.

## 9. 이해도 확인 Q&A

### Q1. generator를 fiber 위의 라이브러리(Ruby `Enumerator`, Lua `coroutine.wrap`)로 만들지 않은 이유를 비용 모델로 설명하라. 그 선택이 만든 borrow 규칙은 무엇인가.

fiber는 최소 64칸(512 B) 스택과 `vmc.Fiber` 상태를 할당하고, generator는 48 B 객체와 레지스터 수 × 8 B 버퍼다. 시퀀스를 대량으로 만드는 용도(spec이 든 "generator 100만 개")에서 계층화는 그 차이를 잃는다(실험 6.11에서 10만 개 생성은 generator 13~16 ms, fiber 19~34 ms). 대신 stackless는 재개마다 프레임을 소비자 스택의 다른 자리로 복사하므로(`GEN_NEXT`의 memcpy) 프레임 안 주소가 `yield`마다 바뀐다. 그래서 지역 borrow가 `yield`를 건너는 것을 금지하고(`checkNoBorrowAcrossYield`), generator가 호출보다 오래 살므로 borrow 매개변수를 금지한다(`resolveGeneratorSig`). Rust는 같은 문제를 `Pin`으로 프레임을 고정해 허용했다.

### Q2. `RET_Y`에서 프레임을 힙으로 되돌려 쓰는 memcpy만 넣었다면 F-01이 고쳐졌을까?

아니다. 0.4.2의 `ret_gen`은 내보낼 때의 `reg_end`(매개변수 끝)까지만 스냅샷 범위로 잡았으므로 본문 지역은 처음부터 범위 밖이었다. `RET_Y`가 되저장해도 그 범위만 저장한다. 수정은 셋이 함께 필요했다: `genFuncBlock`이 본문 생성 뒤 `ret_gen`의 끝을 최대 레지스터 수로 되채움(`bc_gen.zig:733~737`), `RET_Y`의 되저장, 그리고 재개가 `CHK_STK`를 건너뛰므로 `GEN_NEXT` · `GEN_END`가 자리를 직접 확인하는 것(`RES_STACK_OVERFLOW`, `vm.c:1515~1518`). 마지막 것이 없으면 넓어진 프레임이 소비자 스택 끝 너머에 쓰인다.

### Q3. "`await`는 colorless다"를 구현 수준에서 증명하라. 어떤 조건에서 그 성질이 깨지는가.

`await`는 VM 명령 `AWAIT`(`vm.c:1634`) 하나이고 함수의 타입이나 호출 규약을 바꾸지 않는다. fiber 안에서는 `FIBER_SWITCH_OUT`으로 그 fiber의 스택 포인터 · pc · fp만 바꿔 resume한 쪽으로 돌아가므로, 호출 체인의 어느 함수도 멈춤을 알 필요가 없다(실험 6.4의 `deep(50)` → `ask`). 깨지는 조건은 C 프레임이 끼는 경우다: 호스트 함수가 VM을 되부른 안쪽(`host_depth`가 resume 때와 다름)에서 `await`하면 'Cannot await across a host call.'이다. 또 루트에서 호스트만 완료할 수 있는 Future는 eval 전체를 `CL_AWAIT`로 탈출시키는데, spawn 스레드에서는 탈출할 곳이 없어 panic이다(실험 6.10). 즉 색은 없지만 "어느 실행 맥락이 멈추는가"는 런타임 맥락에 달려 있고, 그 차이가 타입에 보이지 않는다는 것이 대가다.

### Q4. Trio는 nursery와 cancel scope를 분리했다. Cyber의 `Scope`가 둘을 겸하는 것의 장단점은?

장점: 개념이 하나이고, 시한(`timeout` · `cancel_after`)과 오류 취소가 같은 `cancel_all` 경로를 탄다. sema가 블록 이름의 쓰임(`s.start` · `s.timeout`)을 보고 오류 집합을 정확히 합칠 수 있다(`noteScopeTimeout`). 단점: fiber를 시작하지 않는 순수 시한 범위(Trio의 `with move_on_after(5):` 안의 순차 코드)를 쓰려면 fiber 하나짜리 scope를 만들어야 하고, 결과를 borrow로 받아야 한다(fiber 진입 함수는 `void`). `time.timeout(d, op)`를 두지 않은 이유도 값을 돌려주는 모양을 결과 타입 추론과 함께 정하려고 미뤘기 때문이다(`project_schedule.md` 2층).

### Q5. 취소를 오류 값(`await` → `!T`)으로 전달하지 않은 결정의 비용과 이득을 `retry`를 예로 설명하라.

이득: 사용자 코드가 취소를 잡아 삼킬 수 없다. `retry.run`의 `!else`는 오류 값만 보므로, 시한으로 취소된 fiber 안의 재시도는 패드를 따라 프레임이 풀리며 끝난다. Kotlin `CancellationException`이나 3.8 이전 Python `CancelledError`를 일반 오류처럼 잡아 재시도해 버리는 실수(3.6)가 구조적으로 없다. 또 모든 `await`의 타입이 `!T`로 부풀지 않는다. 비용: 취소 중에 할 일(정리 중 비동기 작업)을 표현할 수 없다(8장 2번). 취소가 일어났는지를 함수 안에서 알 방법이 없어 로그나 계측도 `@deinit`에서만 할 수 있다. 그리고 패드를 만드는 컴파일 비용과 표 크기가 모든 호출 지점에 든다(실행 경로 비용은 0).

### Q6. 실험 6.7에서 'deinit 1'이 찍히지 않은 이유를 설명하고, 그것이 scope borrow의 soundness에 위협이 되는지 논하라.

panic은 cancel pad를 타지 않고 스레드의 힙 페이지 · fiber 스택 · scope 큐를 통째로 해제한다. 사용자 `@deinit`은 소멸 루틴을 부르지 않는 sweep이라 돌지 않는다. soundness 관점에서 borrow가 위험해지는 것은 "borrow를 내준 값이 해제된 뒤 borrow한 쪽 코드가 실행되는" 경우인데, panic 뒤에는 그 스레드의 어떤 스크립트 코드도 실행되지 않으므로(eval이 끝남) 관찰자가 없다는 논증이 성립한다. 위협은 자원 의미론 쪽이다: `@deinit`에 의존하는 외부 자원(파일 잠금, 소켓)이 정리되지 않는다. 소멸자가 돌지 않는다는 점에서는 Rust의 `panic = abort`와 같은 계약이지만 단위가 다르다. Rust는 프로세스를 끝내고, Cyber는 그 스레드의 힙만 버린 채 VM과 호스트가 살아남는다. 힙을 통째로 버리고 바깥이 계속 돈다는 점에서는 Erlang process의 비정상 종료에 더 가깝다(다만 Erlang에는 link · monitor로 종료를 통지받는 장치가 있고, Cyber에서는 eval의 결과 코드가 그 역할의 전부다). panic을 복구 대상이 아닌 오류로 두는 05장의 정의와 일관된다.

### Q7. 0.4.22 전 `Scope.run`이 N²였던 정확한 이유와, 준비 큐가 그것을 O(N)으로 만드는 데 필요했던 동기화 문제를 설명하라.

전에는 바퀴마다 모든 자식에게 `waiting()`(각 fiber의 Future 확인)을 물었다. 기다리는 fiber N개 중 바퀴마다 하나만 깨면 N바퀴 × N번. 준비 큐는 완료하는 쪽이 대기 표(키: `FutureValue*`)에서 대기자를 찾아 큐에 넣는 push라, 바퀴 비용이 깨어난 수에 비례한다. 동기화 문제는 완료자가 세 종류라는 것이다. 같은 스레드의 `FutureResolver` · `cl_future_complete` · timer는 표를 직접 고칠 수 있지만, spawn 스레드의 worker는 주인 스레드의 표를 고칠 수 없다(힙과 표는 잠금 없이 스레드 소유). 그래서 spawn Future는 `shared_waits`에 따로 두고 주인이 worker pool의 progress epoch가 바뀌었을 때만 `pollShared`로 확인한다. futex의 "값을 읽고, 확인하고, 그 값이 그대로일 때만 잔다"는 패턴이다.

### Q8. 임베딩 호스트가 `CL_AWAIT`를 받았다. 무엇을 확인하고 언제 `cl_vm_resume`해야 하는가. `cl_vm_next_timer`가 -1인 경우와 0 이상인 경우를 나눠라.

`cl_vm_pending_futures`로 기다리는 호스트 Future 목록을 받고(태그로 요청을 식별), 그중 하나 이상을 완료하면 resume한다. `cl_vm_next_timer`가 0 이상이면 자는 fiber(또는 scope 시한)가 있다는 뜻이므로, 호스트 Future가 완료되지 않았어도 그 시각까지는 resume해야 한다. resume 뒤 다시 `CL_AWAIT`이면 `cl_vm_next_timer`를 다시 읽는 루프로 쓴다(CLI의 `resumeAtTimers`가 그 꼴). -1이면 시간으로 깨어날 것이 없으므로 호스트 Future를 완료하지 않는 한 resume해도 진행이 없다. 호스트가 모르는 Future(태그 0, 스크립트의 `FutureResolver`)만 남았고 -1이면 `cl_vm_abandon`한다. 또 기다릴 것이 timer뿐인 eval은 애초에 `CL_AWAIT`로 나오지 않고 VM 안에서 잔다.

### Q9. 이 언어의 fiber를 "green thread"라고 부르면 무엇이 틀리는가.

green thread는 런타임 스케줄러가 사용자 수준 스레드를 (보통 선점 또는 I/O 지점에서) 전환하는 모델이고, Go처럼 M:N으로 여러 OS 스레드에 분산하기도 한다. Cyber의 fiber는 (1) 전역 런타임 스케줄러가 없다: 누가 다음에 도는지는 스크립트의 `resume` 루프나 `Scope.run`(Cyber 코드)이 정한다. (2) 선점이 없다: `suspend` · `await` · `time.sleep`에서만 멈춘다. (3) 한 OS 스레드에 묶인다: 다른 스레드로 옮겨 가지 않고, 그래서 fiber 간 데이터 경쟁이 없다. 병렬성은 격리 힙의 `spawn`에서만 나온다. 정확한 이름은 first-class stackful asymmetric coroutine이다.

### Q10. `spawn`의 결과 해제 책임을 정하는 상태 기계를 설명하고, 왜 refcount가 아니라 상태 하나의 `cmpxchg`로 충분한지 논하라.

상태 0(진행)에서 생산자(worker)는 0 → 2(완료) · 3(panic) · 4(interrupt)를, owner(future)는 `@deinit`에서 0 → 6(버림)을 `cmpxchg`로 시도한다. 경쟁하는 전이는 이 둘뿐이므로, 진 쪽이 이긴 쪽의 상태를 보고 해제 책임을 안다: 2를 본 owner가 자기 스레드에서 스레드와 결과를 해제하고(2 → 5), 6을 본 생산자가 자기 OS 스레드에서 `dropThreadResult`로 해제한다. 2 → 5는 owner만 하므로 경쟁이 없다(`Future`는 `@send`가 없어 다른 스레드로 가지 않는다). 상태 구조체 자체의 lifetime은 질문이 다르다(5 · 3 · 4 뒤에도 owner는 상태와 panic 메시지를 읽는다). 그래서 별도의 `refs`(처음 2)로 "나중에 끝나는 쪽"이 구조체를 해제한다. 두 질문을 한 카운터에 섞지 않은 것이 설계의 요점이다.

## 10. 참고

논문 · 블로그(권 · 호를 적지 않은 것은 확인하지 않았다. 웹 원문으로 확인한 것: Nystrom, Smith 두 편, Kelley, Zig 공지, Rust RFC 3151 · 1066과 이슈 24292, SE-0304 · SE-0430, Lua 5.1 · 5.2 manual, Java 25 `StructuredTaskScope` API 문서, Kotlin 문서, flake8-async, CPython 문서, Go 1.14 release notes, future/promise의 명명(Wikipedia "Futures and promises"). ACM DL · dblp · openjdk.org · Medium은 자동 접근이 막혀 Conway, de Moura & Ierusalimschy, Liskov & Shrira, Sivaramakrishnan 외의 권 · 호와 JEP 번호, Elizarov 글의 날짜는 원문으로 대조하지 못했다)

- M. E. Conway, "Design of a Separable Transition-Diagram Compiler", CACM 6(7), 1963.
- A. L. de Moura, R. Ierusalimschy, "Revisiting Coroutines", ACM TOPLAS 31(2), 2009.
- B. Liskov, A. Snyder, R. Atkinson, C. Schaffert, "Abstraction Mechanisms in CLU", CACM 20(8), 1977.
- C. Bruggeman, O. Waddell, R. K. Dybvig, "Representing Control in the Presence of One-Shot Continuations", PLDI 1996.
- D. Syme, T. Petricek, D. Lomov, "The F# Asynchronous Programming Model", PADL 2011.
- B. Nystrom, "What Color is Your Function?", 2015(블로그).
- K. C. Sivaramakrishnan, S. Dolan, L. White, T. Kelly, S. Jaffer, A. Madhavapeddy, "Retrofitting Effect Handlers onto OCaml", PLDI 2021.
- H. C. Baker, C. Hewitt, "The Incremental Garbage Collection of Processes", Symposium on Artificial Intelligence and Programming Languages, 1977.
- D. P. Friedman, D. S. Wise, "The Impact of Applicative Programming on Multiprocessing", 1976.
- R. H. Halstead, "Multilisp: A Language for Concurrent Symbolic Computation", ACM TOPLAS 7(4), 1985.
- B. Liskov, L. Shrira, "Promises: Linguistic Support for Efficient Asynchronous Procedure Calls in Distributed Systems", PLDI 1988.
- R. D. Blumofe, C. F. Joerg, B. C. Kuszmaul, C. E. Leiserson, K. H. Randall, Y. Zhou, "Cilk: An Efficient Multithreaded Runtime System", PPoPP 1995.
- M. Sústrik, "Structured Concurrency", 250bpm.com blog:71, 2016-02-07(원 게시일. 옛 주소 http://250bpm.com/blog:71 은 지금 404이고, 현재 사본 https://250bpm.com/p/structured-concurrency 는 2024-06-29로 표시된다. 원 게시일은 그 페이지에서 직접 확인하지 못했다). libdill(https://sustrik.github.io/libdill/).
- N. J. Smith, "Notes on structured concurrency, or: Go statement considered harmful", 2018-04-25(https://vorpus.org/blog/notes-on-structured-concurrency-or-go-statement-considered-harmful/); "Timeouts and cancellation for humans", 2018-01-11(https://vorpus.org/blog/timeouts-and-cancellation-for-humans/).
- R. Elizarov, "Structured concurrency", 2018(블로그).
- H. Franke, R. Russell, M. Kirkwood, "Fuss, Futexes and Furwocks: Fast Userlevel Locking in Linux", Ottawa Linux Symposium, 2002.
- G. Varghese, T. Lauck, "Hashed and Hierarchical Timing Wheels", SOSP 1987.
- M. Brooker, "Exponential Backoff And Jitter", AWS Architecture Blog, 2015.
- A. Kelley, "Zig's New Async I/O", 2025-10-29(https://andrewkelley.me/post/zig-new-async-io-text-version.html); ziglang.org 공지 "The Upcoming Release Postponed Two More Weeks and Lacks Async Functions"(2023-07-19, https://ziglang.org/news/0.11.0-postponed-again/); Zig 0.16.0 release notes "I/O as an Interface"(https://ziglang.org/download/0.16.0/release-notes.html).

언어 제안 · 문서

- Python PEP 255, 342, 380, 492, 654; asyncio 문서의 `CancelledError`(3.8에서 `BaseException`, bpo-32528 "Change base class for futures.CancelledError"). Swift Evolution SE-0302 "Sendable and @Sendable closures", SE-0304 "Structured concurrency"(Swift 5.5), SE-0430 "`sending` parameter and result values"(Swift 6.0). Java JEP 428, JEP 444, JEP 505; Java 25 API `java.util.concurrent.StructuredTaskScope`(`close`의 계약). Kotlin 문서 "Coroutines basics"(`coroutineScope`).
- Rust RFC 3151 "Scoped threads", RFC 1066 "Safe `mem::forget`"(2015-04-15), rust-lang/rust#24292 "std::thread::JoinGuard (and scoped) are unsound because of reference cycles"(2015-04-10), `std::thread::scope` 문서(1.63.0).
- Lua 5.2 Reference Manual 4.7 "Handling Yields in C"(`lua_yieldk` · `lua_callk` · `lua_pcallk`). Go 1.14 release notes("Goroutines are now asynchronously preemptible.").
- flake8-async ASYNC121(https://flake8-async.readthedocs.io/en/latest/rules.html).

저장소

- `docs/specs/2026-11-03-generator-and-fiber-coexistence.md`
- `docs/decisions/project_coroutines.md`, `project_schedule.md`, `project_spawn_nested_await.md`, `project_spawn_result_ownership.md`, `project_generator_take.md`, `project_generator_borrow_params.md`, `project_for_fallible_iter.md`, `project_error_sets.md`, `project_last_use.md`, `project_stack_ptr_patch.md`
- `docs/history/coroutines_concurrency.md`, `docs/history/concurrency_model_fit.md`
- `docs/releases/0.4.3.md` ~ `0.5.10.md`(특히 0.4.4, 0.4.7 ~ 0.4.9, 0.4.13, 0.4.16, 0.4.18, 0.4.22, 0.5.9, 0.5.10)
- `docs/docs.md` Concurrency 장, Retrying and repeating 절; `src/include/cyber.h` "Suspended evals and host futures"
- 발견 표: [10-findings-register.md](10-findings-register.md)의 F-01 · F-02 · F-03 · F-07 · F-14 · F-61 · F-94 · F-97 · F-104 ~ F-111 · F-156 ~ F-159

### 이 장의 작업에서 발견한 것

- `[N]T{}`(원소 수가 N보다 적은 초기화)가 조용히 `[k]T`가 된다. `a := [4]int{}`는 `type.name(type.of(a))`가 `[0]int`, `a.len()`이 0이고 `a[0] = 1`이 'Out of bounds index: 0' panic이다. `[4]int{1}`은 길이 1이다. 매뉴얼 Vectors 절은 `[N]T`를 "크기가 N"이라 적고 이 경우를 말하지 않는다. 컴파일 오류이거나 나머지를 0으로 채워야 할 자리로 보인다(실행 확인, macOS · Linux 같음. 원인은 코드로 확인하지 않음).
