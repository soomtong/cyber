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

# 07. 코루틴과 동시성: stackless generator, stackful fiber, `scope`와 `s.spawn`, timer, 격리된 스레드

> 기준: 커밋 `adade453`(Release 0.5.13, 2026-12-22). 줄 번호는 모두 이 커밋 기준이다. 0.5.10(`c2e4dbd0`) 판을 이
> 커밋으로 다시 검증해 고쳐 썼다.
> 대상 소스: `src/vm.c`(fiber · generator · await 명령), `src/thread.zig`(fiber 스택 · 취소 unwind),
> `src/fiber_wait.zig`(대기 표 · 준비 큐 · timer · 소켓 poll · scope 스레드), `src/vm.zig`(`zAwait`), `src/worker.zig` ·
> `src/sync.zig`(spawn 스레드), `src/builtins/core.cy` · `core.zig`(`Generator` · `Fiber` · `Scope` · `Future`),
> `src/sema_stmt.zig` · `sema_call.zig`(scope 블록 · cancel pad), `src/mir_lower.zig` · `mir_bc.zig` ·
> `bc_emit.zig`(cancel pad와 `ret_gen`의 코드 생성. 0.5.10의 `bc_gen.zig`는 없어졌다), `src/std/time.*` ·
> `src/std/retry.cy` · `src/std/net.cy`, `src/lib.zig` · `src/include/cyber.h`(호스트 대기 C API)
> 선행: [04-bytecode-gen.md](04-bytecode-gen.md)(호출 규약, landing pad), [05-vm-runtime.md](05-vm-runtime.md)(프레임,
> 스택 성장, panic), [06-memory-ownership.md](06-memory-ownership.md)(borrow, last-use, `@deinit`)
> 다음: [08-embedding-builtins-tests.md](08-embedding-builtins-tests.md)
> 실험 파일: 작업용 scratchpad의 `ex/07/`(저장소 밖, 본문의 코드 블록이 원본). 출력은 `adade453`에서 빌드한 macOS
> aarch64 ReleaseSafe 바이너리(`Cyber 0.5.13-DEV build-0-local`)의 실제 출력이다. 기능 예제는 같은 커밋의 Linux
> aarch64(musl 정적, Docker `alpine`) 바이너리로도 다시 돌렸고, 0.5.10과의 비교는 `c2e4dbd0`의 ReleaseSafe 바이너리로
> 했다. 경로는 `<ex>/`로 줄였다.

## 1. 한줄 요약

Cyber 0.5.13은 코루틴을 역할로 나눈다. 값을 내는 쪽은 stackless generator다. 프레임 하나를 힙에 두고 `next()`마다 소비자
스택으로 memcpy한다. 기다리는 쪽은 stackful fiber다. 64칸짜리 자기 스택을 두고 VM 명령 세 개로 전환한다. 이 둘과 격리
힙의 `spawn` 스레드, 그리고 호스트를 `Future.await()` 하나가 잇는다. `await`에는 색이 없다(colorless).

`scope |s|:` 블록은 fiber의 lifetime을 어휘 범위에 묶는다(structured concurrency). 취소는 예외가 아니라 cancel pad를
통한 강제 unwind다. 스케줄러는 0.4.22부터 futex식 대기 표와 준비 큐(push)를 쓴다. 여기에 0.5.10부터 스레드별 timer
heap이, 0.5.11부터 fiber의 소켓을 함께 기다리는 `poll`이 더해졌다. 0.5.13의 `s.spawn`은 스레드도 `scope` 블록에 묶고,
스레드가 기다리는 자리에서 협력 취소한다. 힙 값을 담은 전역 변수는 0.5.11부터 main 스레드의 것이고, spawn 스레드가
접근하면 panic이다.

## 2. 이 장이 다루는 설계 문제

동시성 설계는 다섯 개의 독립된 축에서 하나씩 고르는 일이다. 주류 언어의 답을 같이 놓는다.

| 축 | 선택지 | 대표 |
| --- | --- | --- |
| 중단 단위 | stackless(프레임 하나, 컴파일러 변환) / stackful(자기 스택) / one-shot continuation · effect handler | Rust · C# · Kotlin · JS / Lua · Go · Java Loom / OCaml 5 |
| 중단 표시 | 색 있음(`async fn`, `suspend fun`) / 색 없음 | C# · JS · Rust · Swift · Kotlin / Go · Lua · Loom · Zig(옛 async) |
| lifetime | 비구조(`go f()`, detached task) / 구조(nursery, task group) | Go / Trio · Kotlin `coroutineScope` · Swift `withTaskGroup` · Java `StructuredTaskScope` |
| 취소 | 협력적 예외(`Cancelled`, `CancellationException`) · 협력적 플래그 / 강제 unwind / 없음 | Trio · Kotlin · Swift(`Task.isCancelled`를 직접 보거나 `checkCancellation()`이 `CancellationError`를 던짐) / pthread forced unwind / Go(context는 값) |
| 병렬과 공유 | 공유 메모리 + 정적 검사(`Send`/`Sendable`) / share-nothing 복사 / GIL | Rust · Swift / Erlang · JS worker / CPython |

Cyber에서 이 축들이 특히 서로 얽히는 이유는 둘이다.

1. 정적 타입 언어이고 값 ownership과 borrow를 검사한다(06장). 그래서 "fiber가 무엇을 borrow할 수 있는가"가 structured
   concurrency의 lifetime 보장과 직결된다. Rust의 `std::thread::scope`는 클로저가 반환할 때 무조건 join해서 borrow를
   sound하게 만들었다. Cyber는 같은 문제를 sema의 전진 통과 한 번으로 풀어야 한다.
2. 이 언어는 임베딩된다. LLM 에이전트 호스트(tars-agent)는 도구 호출의 결과를 VM 밖에서 기다리고, 그동안 VM은 C 스택
   없이 멈춰 있어야 한다. Lua의 `lua_yield`/`lua_resume`과 같은 경계 문제다. 여기에 timer가 섞이면 "호스트는 언제 다시
   깨워야 하는가"라는 reactor 통합 문제가 된다.

이 장이 답하려는 질문은 다섯이다.

- stackless와 stackful 코루틴을 한 언어에 둘 다 둘 때 역할을 어떻게 나누는가.
- `await`에 색을 줄 것인가. 주지 않으면 무엇을 대가로 치르는가.
- 동시 실행 단위의 lifetime을 어휘 범위에 묶는 일과 borrow checking을 어떻게 결합하는가. 여기서 borrow checking은 독립
  pass가 아니라 sema 안의 검사다.
- 취소는 예외로 전달할 것인가, 강제로 풀 것인가. 취소 중 소멸자가 다시 멈추면 어떻게 하는가.
- VM 안의 대기와 호스트 이벤트 루프를 잇는 경계는 어떤 프로토콜이어야 하는가.

## 3. 이론적 배경과 계보

### 3.1 coroutine과 그 분류

coroutine(Conway, "Design of a Separable Transition-Diagram Compiler", CACM 6(7), 1963)은 원래 COBOL 컴파일러를 짜기
위한 장치를 가리켰다. 컴파일러의 단계들이 서로를 서브루틴으로 부르지 않고 번갈아 넘겨주게 해서 "분리 가능한" 모듈로 짜는
장치다. de Moura와 Ierusalimschy("Revisiting Coroutines", ACM TOPLAS 31(2), 2009)가 이것을 세 축으로 정리했다.

- symmetric / asymmetric: 제어를 임의의 코루틴에 넘기는가, resume한 쪽에만 돌려주는가.
- first-class인가.
- stackful인가.

그 논문의 결과 둘이 이 장의 설계 공간을 정한다. 첫째, symmetric과 asymmetric은 서로를 구현할 수 있어 표현력이 같다.
둘째, first-class이면서 stackful인 것(논문의 full asymmetric coroutine)은 one-shot continuation, one-shot
partial(delimited) continuation과 표현력이 같다. stackless는 그 등급에 들지 못한다. 중첩 호출 안에서 멈출 수 없으므로
generator 이상의 제어 구조를 직접 표현하지 못한다.

Cyber의 fiber는 정확히 full asymmetric coroutine의 꼴이다. `Fiber`는 first-class 값이고, 제어는 `resume`한 쪽에만
돌아가며(asymmetric), 자기 스택이 있다(stackful). generator는 stackless asymmetric이다.

이 장에서 쓰는 이름은 다음과 같다.

- stackful / stackless coroutine: stackful은 자기 스택을 갖고 호출 깊이 어디서든 멈출 수 있다. stackless는 프레임 하나만
  저장하므로 그 함수 본문에서만 멈출 수 있다. stackful이라는 말은 위 논문의 분류에서 왔다.
- fiber / green thread: fiber는 Win32의 fiber API와 Ruby 1.9 `Fiber`에서 굳은 이름으로, 사용자 코드가 명시적으로
  전환하는 stackful coroutine을 가리킨다. green thread는 초기 JVM의 사용자 수준 스레드 구현 이름(Sun의 Green
  프로젝트)에서 왔다. 전환을 사용자 코드가 아니라 런타임 스케줄러가 정한다. Cyber의 것은 앞쪽인 fiber다(3.9).
- continuation / one-shot continuation: continuation은 "나머지 계산"의 표현이다(Strachey & Wadsworth 1974). one-shot
  continuation은 한 번만 재개할 수 있는 continuation이고, 스택 세그먼트 복사 없이 구현할 수 있다는 결과가 나와
  있다(Bruggeman · Waddell · Dybvig, "Representing Control in the Presence of One-Shot Continuations", PLDI 1996).
  stackful 코루틴은 사실상 one-shot continuation의 구체적인 구현이다.

### 3.2 generator와 stackless 변환

generator는 CLU의 iterator(Liskov · Snyder · Atkinson · Schaffert, "Abstraction Mechanisms in CLU", CACM 20(8), 1977)와
Icon의 generator에서 시작했고, Python PEP 255(2001)가 대중화했다. Python은 그 위에 값을 받는 coroutine(PEP 342, 2005),
위임(PEP 380 `yield from`), 그리고 분리된 `async def`(PEP 492, 2015)를 쌓았다.

산업적으로 중요한 분기점은 C# 2.0 iterator(2005)다. 컴파일러가 본문을 상태 기계로 바꾼다. 지역 변수는 클래스의 필드로
올리고, 본문은 state에 대한 `switch`가 된다. 다음 둘도 같은 계열이다.

- Rust의 `async fn`: 지역 변수를 variant에 담은 enum꼴 state machine으로 낮춘다.
- Kotlin의 `suspend fun`: CPS 변환으로 continuation 매개변수를 더한다. 그 continuation 객체가 label과 지역 변수를 담은
  state machine이다.

Cyber의 generator는 stackless이지만 이 변환을 하지 않는다. 지역 변수를 필드로 올리지 않고, 바이트코드 프레임 전체를
바이트 덩어리로 저장했다가 되붓는다(4.2). 이 차이가 비용 모델과 borrow 규칙을 모두 정한다. 비용은 `yield`마다 프레임
크기에 비례하는 복사다. borrow 규칙은 프레임 안 주소가 `yield`마다 바뀐다는 데서 나온다.

### 3.3 async/await와 function coloring

async/await는 F# asynchronous workflows(Syme · Petricek · Lomov, "The F# Asynchronous Programming Model", PADL 2011.
언어 기능은 2007 F# 1.9에서)에서 시작해 C# 5(2012), JS(ES2017), Rust(1.39, 2019), Swift 5.5(2021)로 퍼졌다. 구현은 한
가지가 아니다. F#의 원형은 computation expression을 `async` builder의 `Bind` 호출로 풀어 쓰는 monadic
desugaring(continuation 전달)이다. 컴파일러가 메서드 본문을 `MoveNext` state machine으로 바꾸는 형태는 C# 5부터다.

어느 쪽이든 stackless라 "어디서 멈출 수 있는가"를 타입에 적어야 하고, 그 표시가 호출자에게 전염된다. Nystrom("What Color
is Your Function?", 2015 블로그)이 이것을 function coloring이라 불렀다. 빨간 함수(async)는 빨간 함수에서만 부를 수 있고,
라이브러리가 두 벌로 갈라진다.

색을 없애는 계보는 stackful 쪽이다. Lua coroutine(5.0, 2003), Go goroutine, Ruby 1.9 Fiber, Java virtual thread(JEP 444,
JDK 21, 2023)는 "블로킹처럼 보이는 호출이 실행 단위만 멈춘다"로 색을 없앤다.

Zig는 한때 컴파일러 변환이면서도 색 없는 async를 시도했다. 호출 측이 `async` 키워드로 frame을 받고, 함수가 async인지는
컴파일러가 추론하는 방식이다. 그 기능은 self-hosted 컴파일러에 구현되지 못한 채 0.11.0(2023)이 나왔다. 언어에서 지웠다고
공지한 것이 아니라 "복원될 때까지" 빠진 것이다(ziglang.org 공지 "The Upcoming Release Postponed Two More Weeks and Lacks
Async Functions", 2023-07-19).

0.16.0에서 돌아온 것은 그 언어 기능이 아니라 라이브러리 설계다(Andrew Kelley, "Zig's New Async I/O (Text Version)",
2025-10-29. 0.16.0 release notes의 "I/O as an Interface").

- I/O를 하는 함수가 allocator처럼 `std.Io` 인스턴스를 인자로 받는다.
- `io.async(f, args)`와 `future.await(io)`는 키워드가 아니라 그 인터페이스의 함수다.
- 실행 모델(스레드 풀, 이벤트 루프)은 호출자가 고른 구현이 정한다.

Kelley의 글이 완성된 것으로 든 구현은 `std.Io.Threaded`다. io_uring · kqueue에 stackful coroutine을 얹은 구현은
proof-of-concept, stackless coroutine은 설계 중이라고 적었다. 색이 `async` 표시에서 `io` 매개변수로 옮겨 갔다고 볼지는
논쟁거리다. 언어 차원의 async 함수가 그 뒤 복원됐는지는 확인하지 못했다.

effect handler로 통합하는 길은 OCaml 5다(Sivaramakrishnan 외, "Retrofitting Effect Handlers onto OCaml", PLDI 2021).
one-shot continuation을 effect의 handler에 넘겨 generator, async, 스케줄러를 같은 메커니즘으로 쓴다. 대신 OCaml 5는
effect를 타입에 드러내지 않는다.

Cyber는 이 지도에서 "stackful로 색을 없애되, 값을 싣는 일은 stackless generator에 맡긴다"를 골랐다. fiber의 `suspend`에
값을 싣지 않는 이유는 타입 이론에 있다. stackful yield는 호출 깊이 어디서든 일어나므로, yield하는 값의 타입이 호출 체인
위쪽 함수의 시그니처에 나타나지 않는다. 그것을 정적으로 검사하려면 effect system(Koka의 row-typed effect)이 필요하다.
0.3의 `coresume`이 `dyn`을 돌려준 이유도 그것이다(`docs/specs/2026-11-03-generator-and-fiber-coexistence.md` 3.2).

### 3.4 future와 promise

future(Baker & Hewitt, "The Incremental Garbage Collection of Processes", 1977)와 promise(Friedman & Wise, 1976)는 아직
끝나지 않은 계산의 결과를 대신하는 자리표시자다. Halstead의 Multilisp(ACM TOPLAS 7(4), 1985)가 `future`를 병렬 평가
원시로 썼고, Liskov & Shrira(PLDI 1988)가 비동기 RPC의 결과 값으로 정식화했다. JS의 Promise는 여기에 `then` continuation
체인을 붙인 계열이다.

Cyber의 `Future[T]`에는 `then`이 없다. 대기하는 쪽이 `await`에서 멈추고, 완료하는 쪽(spawn 스레드, `FutureResolver`,
호스트 C API, timer)이 대기 표를 통해 깨운다(4.7). 그래서 Cyber의 future를 continuation 체인으로 설명하면 틀린다.

### 3.5 structured concurrency

원형은 Dijkstra의 `parbegin`/`parend`(Cooperating Sequential Processes, 1965)와 Cilk의 fully strict
`spawn`/`sync`(Blumofe 외, "Cilk: An Efficient Multithreaded Runtime System", PPoPP 1995)다. 이름과 현대적 정식화는 다음
두 글에서 왔다.

- Sústrik, "Structured Concurrency"(250bpm.com blog:71, 2016-02-07). C 라이브러리 libdill의 글이다. 지금 열리는 사본
  250bpm.com/p/structured-concurrency는 재게시일 2024-06-29로 표시된다.
- Smith, "Notes on structured concurrency, or: Go statement considered harmful"(2018-04-25 블로그). Python Trio의
  nursery를 다룬다. Sústrik의 글과 libdill을 각주에서 관련 작업으로 든다.

핵심 명제는 "동시 실행 단위의 lifetime은 그것을 시작한 어휘 범위 안에 중첩된다"이고, Smith는 이것을 `goto` 제거와 같은
구조화로 논증했다.

이어 같은 구조가 여러 언어에 들어왔다. 아래 제안서들이 Trio를 계승한다고 스스로 밝혔다는 뜻은 아니다. 예컨대 SE-0304
본문에는 Trio, Smith, Sústrik의 인용이 없다.

- Kotlin `coroutineScope`(Elizarov, "Structured concurrency", 2018).
- Swift SE-0304(Swift 5.5, 2021, `withTaskGroup`).
- Python `asyncio.TaskGroup`(3.11, PEP 654 exception group과 함께).
- Java `StructuredTaskScope`(JEP 428 incubator, JDK 19 → JEP 505 fifth preview, JDK 25). Java 25 API 문서 기준으로 아직
  preview API다.
- Rust `std::thread::scope`(RFC 3151, Rust 1.63).

nursery, task group, scope는 자식 작업을 소유하고, 범위를 떠날 때 그 작업들을 합류시키는 범위 객체다. Trio의 nursery,
Swift의 task group, Kotlin의 `CoroutineScope`가 그것이고, Cyber에서는 블록 이름으로 묶이는 `Scope`다.

structured concurrency가 borrow checking과 만나는 지점의 역사적 사례가 Rust의 "leakpocalypse"(2015)다. 1.0 전의
`thread::scoped`는 반환된 `JoinGuard`의 소멸자에서 join했다. 그런데 safe 코드만으로 `Rc` 순환을 만들어 guard를 누수시킬
수 있었다. 그러면 소멸자가 돌지 않으므로, 스레드가 빌린 스택 프레임이 join 없이 사라질 수 있었다(rust-lang/rust#24292,
2015-04-10).

인과의 방향에 주의한다. `mem::forget`이 원인이 아니다. "소멸자가 반드시 돈다"는 safe Rust가 원래 보장하지 못하던
성질임이 드러난 것이다. 그 결과로 `mem::forget`에서 `unsafe`를 떼자는 RFC 1066이 나왔고 `thread::scoped`는 제거됐다.
해법은 join을 소멸자가 아니라 클로저 반환이라는 제어 흐름에 묶는 것이었다. crossbeam의 scoped thread가 먼저였고, 표준
라이브러리에는 RFC 3151의 `thread::scope(|s| ...)`로 들어왔다.

교훈은 "범위 안의 작업이 범위 밖 값을 borrow한다"가 sound하려면 범위를 떠나는 모든 경로에서 합류가 반드시 일어나야
한다는 것이다. Cyber가 이 문제를 어떻게 다루는지가 4.5와 8장의 주제다.

### 3.6 cancellation

Trio와 Kotlin에서 취소는 예외다. Trio는 nursery와 cancel scope를 분리했고(Smith, "Timeouts and cancellation for humans",
2018 블로그), 취소는 checkpoint에서 던져지는 `Cancelled` 예외다. Kotlin에서는 `CancellationException`이다. 둘 다 사용자
코드가 그 예외를 잡아 삼킬 수 있고, "취소 예외를 일반 오류처럼 잡아 재시도해 버리는" 버그가 흔한 실수다.

- Python은 3.7까지 `asyncio.CancelledError`가 `Exception`의 하위 클래스였다. 그래서 `except Exception`과 그 위에 선
  재시도 라이브러리가 취소를 삼켰다. 3.8이 그것을 `BaseException` 아래로 옮겼다(bpo-32528).
- Kotlin은 지금도 `catch (e: Exception)`이나 `runCatching`이 `CancellationException`을 잡는다.
- `project_schedule.md`는 이 실수의 예로 tenacity를 든다. 다만 현행 tenacity의 기본 설정이 `CancelledError`를
  재시도하는지는 확인하지 못했다.

Swift는 예외를 주입하지 않는다. 취소는 task의 플래그이고, 코드가 `Task.checkCancellation()`으로 직접
`CancellationError`를 던진다.

반대쪽 극은 pthread의 forced unwind다. 취소 지점에서 스택을 풀면서 cleanup handler만 돌린다. glibc NPTL은 이것을 C++
예외와 같은 unwinder로 구현했다. 그래서 소멸자도 돌고, `catch (...)`가 다시 던지지 않으면 프로세스를 abort한다.

Cyber는 forced unwind 쪽이다. 취소는 타입에 나타나지 않는다. 곧 `await`의 타입이 `!T`가 되지 않는다. 사용자 코드가
취소를 잡을 수 없고, 소멸자(`@deinit`)만 돈다(4.6).

### 3.7 대기 구조와 timer

Cyber의 대기 표는 futex(Franke · Russell · Kirkwood, "Fuss, Futexes and Furwocks: Fast Userlevel Locking in Linux", OLS
2002)의 설계를 명시적으로 참고했다. 표의 키는 주소이고, 여기서는 `FutureValue*`다. 대기자가 있을 때만 표에 항목이 있고,
깨움은 그 키의 대기자만 깨운다(`project_coroutines.md` "fiber의 소유 링크"). timer는 이진 heap(`std.PriorityQueue`)이다.
대안인 timing wheel(Varghese & Lauck, "Hashed and Hierarchical Timing Wheels", SOSP 1987)은 쓰지 않았다.

### 3.8 스레드 격리

Erlang의 share-nothing process와 메시지 복사(Armstrong의 2003년 박사 논문), JS worker의 structured clone이 "스레드
경계에서 값을 복사한다"는 계보다. 반대쪽은 공유 메모리에 정적 표지를 더한 Rust의 `Send`/`Sync`와 Swift의
`Sendable`(SE-0302)이다.

- Sendable / Send: 스레드 경계를 넘길 수 있는 타입의 표지다. Cyber는 이 이름을 문서에 남겼지만, 실제로 있는 것은
  "`@send`로 복사할 수 있는가"를 compile time에 확인하는 `@check_sendable`이다(4.9).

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
| 스레드의 lifetime | `scope` 블록의 `s.spawn(f, {args})`: 엄격 합류, 기다리는 자리에서 협력 취소(0.5.13) | 새 블록 키워드, 떼어 놓기(Trio `abandon_on_cancel`), 부모 스택 borrow(Rust `thread::scope`의 존재 이유) | `project_scope_spawn.md` |
| 전역 | 힙 값을 담은 전역 변수는 main 스레드의 것, spawn 스레드가 접근하면 panic(0.5.11) | 컴파일 오류(호출 그래프 추적), thread-local 전역 변수, 잠금 | `project_spawn_globals.md` |
| 기다리는 I/O | 동기 꼴 함수 하나, fiber 안에서는 그 fiber만 멈춤(소켓은 `poll`, 멈출 수 없는 호출은 worker로. 0.5.11) | `async` 짝 함수, 콜백 API | `project_io_blocking_model.md` |
| 루트 `suspend` | no-op | `CL_YIELD`(호스트로 양보) | 2026-11-20 결정 |

이 장에서 쓰지 않는 틀도 분명히 해 둔다. fiber는 green thread도 M:N 스레드도 아니다. 한 OS 스레드 안의 협력 코루틴이고,
선점이 없다. 스케줄러는 런타임의 전역 큐가 아니라 스크립트의 `resume` 루프나 `Scope.run`과 대기 표다.

Go의 goroutine은 M:N이다. runtime이 goroutine M개를 OS 스레드 N개에 다중화하고, 함수 진입부의 스택 검사 지점에서
전환한다. 1.14부터는 신호 기반 비동기 선점으로도 전환한다. 그래서 goroutine 사이에는 데이터 경쟁이 가능하다. Cyber의
fiber끼리는 같은 스레드에서 번갈아 돌 뿐이므로 경쟁이 없다. 병렬성은 격리된 `spawn` 스레드에서만 나온다. 또 Cyber는
algebraic effect를 구현하지 않았다.

## 4. Cyber의 메커니즘

### 4.1 전체 지도

| | Generator | Fiber | Thread(`spawn`) |
| --- | --- | --- | --- |
| 생성 | `generator fn f(..) -> T:` 선언, 호출하면 `^Generator[fn(..) -> T]` | `fiber f(args)` · `fiber:` 블록, 결과 `Fiber`(`NoCopy`) | `spawn f(args)`, `scope` 블록의 `s.spawn(f, {args})`, 결과 `Future[T]` |
| 멈춤 | `yield v`(본문에서만) | `suspend`, `await`, `time.sleep`, `net`의 소켓 대기(어느 깊이든) | 멈추지 않는다(OS 스레드에서 끝까지). `s.spawn` 스레드는 진입이 그 스레드의 fiber라 기다리는 자리에서 취소될 수 있다 |
| 재개 | `g.next() -> ?T`, `for g \|v\|` | `f.resume() -> FiberStatus` | 없음. `await`가 결과를 받는다 |
| 메모리 | 객체 48 B + 프레임 버퍼(레지스터 수 × 8 B), 같은 힙 | `vmc.Fiber` + 64칸(512 B) 스택에서 시작해 성장, 같은 힙 | 자기 힙과 4 KiB 스택(511칸)에서 시작 |
| 전환 비용 | 프레임 memcpy 두 번(`GEN_NEXT` 힙→스택, `RET_Y` 스택→힙) | 포인터 다섯 개 교체 | OS 스레드 |
| borrow | borrow 매개변수 금지, 지역 변수의 borrow가 `yield`를 건너면 오류 | 진입 인자의 borrow 금지, `scope` 블록의 `s.start`만 허용 | 금지(값은 복사) |
| 취소 | 없음(`end()`로 정리 블록만 돈다) | `cancel()`, 소멸, scope 실패 · 시한 | `spawn`은 없음(버린 future의 작업도 끝까지 돈다). `s.spawn`은 scope 실패 · 시한 · `abort`에 협력 취소 |

2장의 다섯 질문은 다음 절들에 대응한다.

- 역할 분리: 4.2 · 4.3
- 색: 4.4
- lifetime과 borrow: 4.5
- 취소: 4.6
- 호스트 경계: 4.7 · 4.8

4.9의 `spawn`은 이 다섯과 직교하는 병렬 축이다. 4.10은 그 위에 선 라이브러리가 색 없는 대기와 타입 밖의 취소에서 무엇을
얻는지 보인다. 0.5.11 ~ 0.5.13에 더해진 둘은 뒤에 붙였다. 4.11은 스레드를 `scope`에 묶는 `s.spawn`이고, 4.12는 fiber
안의 I/O 대기(소켓 `poll`과 worker 넘김)다.

선언 근거: `Generator` `src/builtins/core.cy:6755`, `Fiber` `core.cy:6852`, `Scope` `core.cy:6972`, `Future`
`core.cy:6469`, `@spawn` `core.cy:7263`, `Scope.spawn` `core.cy:7027`.

### 4.2 generator: 프레임 하나를 힙에 두고 매번 되붓는 stackless 코루틴

#### 컴파일 경로

`generator fn`은 키워드가 아니라 수식어다. 파서의 `isGeneratorFn`이 "`generator` 바로 뒤에 `fn`"인지를 보므로, 다른
자리에서는 `generator`를 식별자로 쓸 수 있다.

sema의 `resolveGeneratorSig`(`src/sema_resolve.zig:928`)는 시그니처의 `-> T`를 `next()`의 결과 타입으로 옮기고, 함수의
실제 반환 타입을 `^Generator[fn(..) -> T]`로 바꾼다. 같은 자리에서 borrow 타입 매개변수를 거부한다. `&T` · `[&]T` ·
`?&T`와 borrow 필드를 가진 구조체가 대상이고, `&self` 수신자도 포함한다. 함수, 메서드, 템플릿 인스턴스가 모두 이 경로를
탄다. 메서드 generator가 segfault로 끝나던 문제와 템플릿 generator가 변환되지 않던 문제는 0.4.7에 이 경로로 모아 고쳤다.
`semaGeneratorPrologue`(`src/sema_local.zig:98`)는 본문 트리 IR의 맨 앞에 `ret_gen` 문장 하나를 넣는다.

코드 생성은 0.5.12부터 트리 IR → MIR → 바이트코드의 순서로 한다(04장). 0.5.10의 `bc_gen.zig` `gen_ret_gen`은 없어졌다.
`mir_lower`는 `ret_gen` 문장을 블록 종결자 `return_gen`(`src/mir_lower.zig:385`, `mir.zig:310`)으로, `yield`를 종결자
`yield` · `yield_end`로 낮춘다. `mir_bc`는 `return_gen`에서 `RET_GEN type_id, ret_size, reg_end, resume_off`를
내보내고(`src/mir_bc.zig:2093`), 그 pc를 `ret_gen_pc`에 적어 둔다. 본문 생성이 끝나면 `bc_emit.endFunc`가 `chk_stk`의
프레임 크기를 되채운다. 바로 그 자리에서 `ret_gen`의 끝도 최대 레지스터 수로 되채운다.

```zig
// src/bc_emit.zig:1132~1136 (endFunc)
// The generator's heap frame must cover every register the body uses, not just the params that were
// reserved when `ret_gen` was emitted. Locals, loop state and temps live across `yield`.
if (c.cur_proc.ret_gen_pc) |ret_gen_pc| {
    c.buf.ops.items[ret_gen_pc + 3].val = stack_size;
}
```

이 세 줄이 지역 변수가 `yield`를 넘어 보존되지 않던 옛 F-01의 수정이고, 코드 생성 경로가 바뀐 뒤에도 그대로 옮겨졌다(4.2
끝). 다음은 실험 6.1의 `g4_bytecode.cy`를 `cyber compile`로 찍은 실제 덤프다.

```text
--0 `fn count`
0:360 .chk_stk: ret=2, frame=10
0:363 .ret_gen: ret gen(type=167, %6..%10, resume_off=5, ret_size=2)
0:368 .const_16s: %7 = 0                         <- i := 0 (지역 %7은 스냅샷 [%6, %10) 안)
0:371 .lt: %8 = %7 < %6
0:375 .jump_f: if (!%8) jmp @395
0:378 .const_16s: %0 = 1                         <- ?int의 태그(some)
0:381 .mov: %1 = %7                              <- ?int의 값
0:384 .ret_y: yield ret=2, resume_off=4, done=false
0:388 .add_i16_ovf: %7 = %7 + 1 i64
0:393 .jump: jmp @371
0:395 .const_16s: %8 = 0
0:398 .addr: %9 = &%0
0:401 .memsetz: [%9+8..16] = 0                   <- none의 나머지 워드를 0으로(0.5.11, 02장 O-21의 수정)
0:405 .store_64: [%9 + 0] = %8                   <- none
0:409 .ret_y: yield ret=2, resume_off=4, done=true
```

0.5.10의 덤프와 비교하면 pc와 타입 id, 끝의 `memsetz` 한 줄만 다르다. 레지스터 배정과 스냅샷 범위는 같다(두 바이너리로
확인).

`ret_size=2`는 `next()`의 결과 `?int`가 태그와 값 두 슬롯이기 때문이다. `%0..%1`은 반환 슬롯, `%2..%5`는 호출 정보 네
칸(`CALL_ARG_START`)이고, `%6`부터가 매개변수와 지역 변수다. 스냅샷은 `[%6, %10)`이다. 곧 `chk_stk frame=10`과 같은
끝까지를 덮는다. 0.4.2에서는 같은 자리가 `%6..%6`(빈 범위)이었다.

#### 런타임: 저장과 복원

`RET_GEN`(`src/vm.c:1460`)은 `z_ret_generator`를 거쳐 `thread.ret_generator`(`src/thread.zig:17`)를 부른다. 이 함수가
`frame[ret_size + 4 ..]`를 `heap.new_byte_buffer`에 복사하고 `Generator` 객체를 만들어 반환 슬롯에 넣는다. 그런 다음
호출자로 돌아간다. 이때 본문은 아직 한 줄도 돌지 않았다.

버퍼는 일반 할당이 아니라 힙에 등록된 바이트 버퍼로 잡는다. panic sweep과 `single_run` sweep이 `Generator.@deinit`을
건너뛰기 때문이다(`project_coroutines.md` "제너레이터 프레임 보존 수정" 8번).

`GEN_NEXT`(`src/vm.c:1500`)는 소비자 프레임의 `base` 위에 가짜 호출 프레임을 세우고 힙 프레임을 그 위로 memcpy한다.

```c
// src/vm.c:1516~1530 (발췌)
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

`RET_Y`(`src/vm.c:1478`)는 반대 방향 복사를 한다. 0.4.2에는 이 memcpy가 없었다.

```c
// src/vm.c:1485~1487
// The frame runs on the consumer's stack and the next resume can be from another call site,
// so save it back to the heap. `GEN_NEXT` and `GEN_END` restore it from there.
memcpy(gen->frame_ptr, stack + ret_size + CALL_ARG_START, gen->frame_len * sizeof(Value));
```

이 설계를 C#/Rust의 상태 기계 변환과 비교하면 차이가 분명하다.

| | C# iterator · Rust `async fn` | Cyber generator |
| --- | --- | --- |
| 지역의 자리 | 생성된 구조체의 필드. 재개해도 주소가 그대로 | 힙 버퍼에 보관, 재개마다 소비자 스택의 다른 위치로 복사 |
| 재개 비용 | 상태 `switch` 한 번 | 프레임 크기에 비례하는 memcpy 두 번 |
| 자기 참조 | Rust는 `Pin`으로 move를 금지해 프레임 안 borrow를 허용 | 프레임이 매번 움직이므로 `yield`를 건너는 지역 변수의 borrow를 sema가 금지 |
| 컴파일러 비용 | CFG 변환, liveness로 필드 수를 줄임 | 변환 없음. 바이트코드를 그대로 쓰고 `ret_gen` 끝만 되채움(MIR은 있지만 generator를 상태 기계로 바꾸는 데 쓰지 않는다) |
| 저장 크기 | `yield`를 건너 살아 있는 값만 | 함수가 쓰는 레지스터 전부(liveness 무시) |

실험 6.11에서 지역 변수 하나짜리 generator의 `next()` 100만 번은 약 44 ms, 32칸 지역 배열을 가진 generator는 약 82
ms였다. 배열 인덱싱 비용도 섞여 있어 순수한 memcpy 비용은 아니다. 0.5.10은 25 ms와 57 ms였다. 늘어난 몫은 `next()`
호출마다 붙는 런타임 exclusivity 기록이다(6.11). 같은 조건의 fiber `resume`+`suspend` 왕복은 프레임 크기와 무관하게 약
20 ms다.

#### 예제로 보기: 프레임 저장과 복원의 추적

본문이 언제 도는지, 그리고 지역 변수가 재개마다 소비자 스택의 다른 자리에 놓이는지를 본다. 두 번째 재개만 다섯 단 깊은
호출에서 한다.

```cy
-- x07_gen_trace.cy
generator fn sums(n int, seen ^ArrayStore[int]) -> int:
    print('  body starts')
    sum := 0
    for 0..n |i|:
        sum += i + 1
        seen << as[int] *sum         -- 이번 재개에서 sum이 놓인 주소
        print('  yield i=%{i}')
        yield sum
    print('  body ends')

fn deep(g ^Generator[fn(int, ^ArrayStore[int]) -> int], d int) -> ?int:
    if d == 0:
        return g.next()
    return deep(g, d - 1)

seen := ^ArrayStore[int]{}
g := sums(3, seen)
print('created, %{g.status()}')
print(deep(g, 0))
print(deep(g, 5))
print(deep(g, 0))
print('%{g.status()}')
print(deep(g, 0))
print('%{g.status()}')
print('address: 2nd == 1st %{seen[1] == seen[0]}, 3rd == 1st %{seen[2] == seen[0]}')
```

```
created, GeneratorStatus.suspended
  body starts
  yield i=0
1
  yield i=1
3
  yield i=2
6
GeneratorStatus.suspended
  body ends
none
GeneratorStatus.done
address: 2nd == 1st false, 3rd == 1st true
exit=0
```

| 단계 | 명령 | 힙 버퍼(`gen->frame_ptr`) | 소비자 스택 |
| --- | --- | --- | --- |
| `sums(3, seen)` | `RET_GEN` | 매개변수 `n` · `seen`이 든 프레임을 처음 복사 | 본문의 자리는 사라진다. 'body starts'는 아직 없다 |
| 1번째 `next` | `GEN_NEXT` → 본문 → `RET_Y` | `sum=1`, 루프 상태가 되저장된다 | `deep(g, 0)` 프레임 위에 복원 |
| 2번째 `next` | 같음 | `sum=3` | `deep(g, 5)`의 다섯 단 위에 복원. `sum`의 주소가 다르다 |
| 3번째 `next` | 같음 | `sum=6` | 첫 번째와 같은 깊이라 주소도 같다 |
| 4번째 `next` | `GEN_NEXT` → 루프 끝 → `RET_Y`(`done=true`) | 더 쓰지 않는다 | `none`을 돌려준다 |

값은 이어지는데 주소는 이어지지 않는다. 주소를 정하는 것은 generator가 아니라 `next()`를 부른 프레임의 `base`이고, 같은
깊이에서 부르면 우연히 같아진다. C#이나 Rust의 상태 기계라면 세 주소가 모두 같은 필드 하나의 주소다.

뒤의 "`yield`를 건너는 borrow와 borrow 매개변수" 절에서 볼 borrow 금지는 '2nd == 1st false' 한 줄에서 나온다. 우연히
같은 주소가 나오는 경우는 흔하다. 보통의 `for` 루프가 그렇다. 그래서 검사 없이 두면 시험을 통과하다가 호출 깊이가 달라진
날 깨지는 결함이 된다.

#### 예제로 보기: 중간에 버린 generator의 정리

끝까지 돌지 않은 generator가 쥔 값은 누가 언제 소멸시키는가. `break`로 떠난 `for`, 직접 부른 `end()`, 한 번도 재개하지
않은 generator를 본다.

```cy
-- x07_gen_drop.cy
type Res:
    name str

fn (&Res) @deinit():
    print('  close %{self.name}')

generator fn rows(n int) -> int:
    conn := Res{name: 'conn'}
    for 0..n |i|:
        row := Res{name: 'row%{i}'}
        yield i
        print('  after yield %{i}')
    print('  body end')

fn first_only():
    for rows(3) |i|:
        print('got %{i}')
        break
    print('left loop')

first_only()
print('--')
g := rows(3)
_ = g.next()
g.end()
print(g.status())
print('--')
h := rows(3)              -- 본문에 한 번도 들어가지 않았다
h.end()
print(h.status())
print('--')
print(g.next())
```

```
got 0
  close row0
  close conn
left loop
--
  close row0
  close conn
GeneratorStatus.done
--
GeneratorStatus.done
--
panic: The generator is already done.

core:6783:12 Generator.next:
    return @gen_next(self.*)
           ^
x07_gen_drop.cy:33:7 main:
print(g.next())
      ^
exit=1
```

`for`를 떠나면 임시 `^Generator`가 해제되고 `Generator.@deinit`(`core.cy:6768`)이 `end()`를 부른다.
`GEN_END`(`src/vm.c:1532`)는 `GEN_NEXT`와 같은 방식으로 프레임을 스택에 되부은 뒤 `resume_pc`가 아니라 `deinit_pc`로
뛴다. `deinit_pc`는 정리 블록의 자리이고, `RET_Y`가 `yield`마다 적어 둔다. 그래서 그 `yield`에서 살아 있던 `row0`과
`conn`만 안쪽부터 소멸하고 'after yield 0'은 찍히지 않는다. 한 번도 재개하지 않은 `h`에는 `conn`이 아직 없으므로 닫을
것도 없다.

Python generator의 `close()`는 멈춘 `yield` 자리에 `GeneratorExit`를 던지고 `finally`가 정리를 맡는다. 본문이 그 예외를
잡고 다시 `yield`할 수 있어 'RuntimeError: generator ignored GeneratorExit'라는 실행 시간 규칙이 따로 필요하다. Cyber의
정리 블록은 사용자 코드가 가로챌 수 없는 별도 경로라 그 규칙이 없다.

끝난 뒤의 `next()`도 다르다. Python은 `StopIteration`을 몇 번이고 다시 내지만, Cyber는 `none`을 한 번 준 뒤에는 'The
generator is already done.' panic이다. `end()`로 끝낸 것은 첫 `next()`부터 panic이다. `for`와 `collect`는 `none`을
보거나 `status()`를 확인하므로 이 panic에 닿지 않는다. `next()`를 직접 부르는 코드만 `status()`를 봐야 한다.

#### `yield`를 건너는 borrow와 borrow 매개변수

프레임이 재개마다 옮겨지므로 두 가지가 금지된다(`project_generator_borrow_params.md`).

- borrow 매개변수: generator는 호출보다 오래 산다. 그래서 `resolveGeneratorSig`가 'A `generator fn` cannot take the
  borrow type `&int` as a parameter. ...'로 막는다(0.4.4, `a7418c29`, F-14).
- `yield`를 건너는 지역 변수의 borrow: `checkNoBorrowAcrossYield`(`src/sema_stmt.zig:59`)가 `yield` 문장에서 활성
  borrow가 남은 지역 변수를 찾아 '`x` is borrowed across a `yield`. A generator moves its variables while it waits,
  ...'로 거부한다(0.5.3). `yield p.*`가 그 borrow의 마지막 사용이면 last-use로 그 문장에서 끝나므로 허용된다. 06장의
  비어휘적 borrow 종료와 같은 규칙이다. `^T`를 거친 borrow도 허용된다. `acc`가 `^Acc`일 때 `r := &acc.sum`이 가리키는
  곳은 힙이기 때문이다.

이것은 Rust가 `Pin`으로 "움직이지 않게" 해서 자기 참조를 허용한 것과 정반대의 선택이다. Cyber는 "항상 움직인다"를
받아들이고, 그 결과를 sema 검사로 막는다.

#### 예제로 보기: `yield` 앞뒤의 borrow, 통과하는 꼴

6.1의 `g2_borrow_yield.cy`가 거부되는 꼴이다. 같은 일을 하는 통과 꼴은 셋이다: 재개 뒤 다시 빌리기, 힙(`^T`)을 빌리기,
인덱스로 돌기.

```cy
-- x07_gen_borrow_ok.cy
type Acc:
    sum int

generator fn again() -> int:
    x := 1
    p := &x
    p.* += 1
    yield p.*            -- p의 마지막 사용: borrow가 여기서 끝난다
    q := &x              -- 재개 뒤 새 자리에서 다시 빌린다
    q.* += 10
    yield q.*

generator fn boxed() -> int:
    acc := ^Acc{sum: 0}
    r := &acc.sum        -- 힙을 가리킨다: 프레임이 옮겨져도 그대로
    for 1..4 |i|:
        r.* += i
        yield r.*

generator fn indexed() -> int:
    xs := []int{5, 6, 7}
    for 0..xs.len() |i|: -- `for xs |x|`는 목록을 빌린 채 돌아 거부된다
        yield xs[i]

print(again().collect())
print(boxed().collect())
print(indexed().collect())
```

```
{2, 12}
{1, 3, 6}
{5, 6, 7}
exit=0
```

`again`의 `p`와 `q`는 같은 `x`를 가리키지만 서로 다른 재개에서 만든 주소다. `p`는 `yield p.*`가 마지막 사용이라 그
문장에서 끝난다. 그래서 `checkNoBorrowAcrossYield`가 볼 활성 borrow가 남지 않는다. `boxed`의 `r`은 `yield`를 세 번
건너지만 가리키는 곳이 상자 안이다. 프레임과 함께 옮겨지는 것은 상자의 포인터이지 상자가 아니다.

셋째 꼴이 필요한 까닭은 `for`가 목록을 빌린 채 돌기 때문이다. 원소를 값으로 받아도 같다.

```cy
-- x07_gen_loop_err.cy
generator fn each() -> int:
    xs := []int{5, 6, 7}
    for xs |x|:
        yield x
print(each().collect())
```

```
CompileError: `xs` is borrowed by the `for` loop across a `yield`. A generator moves its variables while it waits, so the loop could not go on after `yield`. Loop over the indexes instead (`for 0..xs.len() |i|:`, then `yield xs[i]`), or keep the value in a `^T`.

x07_gen_loop_err.cy:5:9:
        yield x
        ^~~~~~~
exit=1
```

사용자가 쓴 `&`가 하나도 없는데 borrow 오류가 난다. 반복 상태가 `xs`의 주소를 쥐고 `yield`를 건너기 때문이다. 진단은
변수가 아니라 "the `for` loop"를 주어로 삼아 고친 꼴까지 적는다. 프레임을 옮기는 설계의 대가가 사용자 코드에 드러나는
자리다. 지역 컬렉션을 훑으며 내보내는 것은 generator의 기본 용도인데, 그 꼴을 인덱스 루프로 써야 한다.

#### `take` · `collect` · `for`

`Generator`에는 `iterator() -> int`(항상 0)와 `next(idx &int)` overload가 있어 `for g() |v|:`로 돌 수 있다(0.4.3).
0.5.0에 `take(n)`(`core.cy:6804`)이, 그 뒤 `collect()`(`core.cy:6814`)가 들어왔다. `take`는 지연 평가하고, 원본을 공유해
Python `islice`처럼 이어서 돈다. 그 결과는 `GeneratorTake`(`core.cy:6821`)다. `map` · `filter` · `reduce`는 넣지
않았다(`project_generator_take.md`).

#### 옛 발견의 현재 상태

| 발견 | 0.4.2 증상 | 지금 | 근거 |
| --- | --- | --- | --- |
| F-01 | 본문의 지역 변수가 `yield`를 넘어 보존되지 않음(10, 11, 11) | 0.4.3에서 수정(`a2236c78`, 2026-11-04). 0.5.13 실행 확인: 실험 6.1에서 10 11 12와 합 33 | 위 두 memcpy와 `ret_gen` 되채움 |
| F-02 | `yield`를 건넌 관리 타입 지역 변수가 버려질 때 segfault | 0.4.3에서 수정(`a2236c78` + `3422e526`). 실험 6.1의 `use_it()`이 정상 종료 | `yield` 값의 `semaOwn` |
| F-03 | `?int` generator 안 panic의 unwind가 호스트를 abort | 0.4.3에서 수정(`c8d85d6f`). 실험 6.2에서 `panic: boom`과 프레임 셋 | `FrameInfo.prev_context()`가 `Generator.prev_fp`를 따름 |
| F-14 | borrow 매개변수 generator가 사라진 프레임을 읽음 | 0.4.4에서 컴파일 오류(`a7418c29`). 실험 6.1 | `resolveGeneratorSig` |

넷 모두 0.5.13에서 다시 돌려 닫힘을 확인했다(실험 6.1 · 6.2). 0.5.12 ~ 0.5.13은 MIR로 옮기며 드러난 generator 결함을 더
닫았다.

- 값과 함께 `return v`로 끝낸 generator의 다음 `next`가 panic하던 것.
- `yield`하는 `?T`가 generator 포인터보다 넓을 때 반환 칸이 어긋나던 것(N-97).
- `Func` 매개변수를 받는 `generator fn`의 이중 해제(N-111).

이 셋은 릴리스 노트의 기록을 인용한 것이고 이 장에서 다시 돌리지 않았다(10장 6절).

### 4.3 fiber: VM 명령 세 개로 바꾸는 stackful 코루틴

#### 상태와 스택

`vmc.Fiber`(`src/vm.h:451`)가 담는 것은 다음과 같다.

- 자기 스택: `stack_ptr` · `stack_len`
- 재개 지점: `pc` · `fp`
- resume한 쪽의 맥락: `prev_stack_ptr` · `prev_stack_len` · `prev_fp` · `prev_pc` · `prev_fiber`
- 대기와 스케줄링 필드: `await_*`, `owner` · `owned_*`, `scope` · `scope_*` · `ready_*`, `wait_registered`, `parked` ·
  `queued`, `waiting_in`

스크립트 쪽 `Fiber`는 이 상태를 가리키는 포인터 하나를 담은 `NoCopy` 구조체다.

`Thread.newFiber`(`src/thread.zig:588`)는 `InitFiberStackLen = 64`칸(512 B, `thread.zig:42`)짜리 스택을 잡고 진입
프레임을 오프셋 0에 둔다. 진입 프레임의 반환 주소는 정적 명령 하나
`fiber_end_code = { CodeFIBER_END }`(`src/vm.c:367`)다.

오프셋 0에 두는 것이 요령이다. 프레임 걷기(`getFrame`)는 오프셋 0을 main 프레임처럼 보고 멈춘다. 그래서 스택 성장의
포인터 패치, 스택 트레이스, unwind가 fiber 스택을 특별 취급하지 않아도 된다.

#### 전환

```c
// src/vm.c:1568~1608 FIBER_RESUME (발췌)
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

`SUSPEND`(`vm.c:1609`)와 `FIBER_END`(`vm.c:1626`)는 매크로 `FIBER_SWITCH_OUT`(`vm.c:370`)으로 이 전환을 거꾸로 돌린다.
복사도 힙 할당도 없다. 호스트 함수가 아니라 디스패치 루프 안의 명령이므로 C 스택 프레임이 끼지 않고, 그래서 호출 깊이
어디서든 멈출 수 있다. 0.3의 `coresume`/`coyield`는 `zPushFiber`/`zPopFiber`라는 Zig 함수를 거쳤는데, 지금은 그것도
없다.

이 설계가 막아야 하는 구멍은 하나이고, `host_depth`가 그것을 지킨다. 호스트 함수가 VM으로 다시 들어올 때(`callFunc2`,
`thread.zig:851~853`) `Thread.host_depth`는 1 늘어난다. resume 때와 다른 깊이에서 `suspend`하면 그 사이에 C 프레임이
있다는 뜻이므로 'Cannot suspend across a host call.' panic이다. Lua의 'attempt to yield across a C-call boundary'와 같은
문제다. Lua 5.2는 이것을 `lua_yieldk`/`lua_callk`의 continuation 함수로 풀었지만 Cyber는 금지한다.

0.5.10에서는 스크립트로 이 경로에 닿는 길이 없었다. 0.5.13에서는 닿는다. C 함수가 되부르는 몸체 있는 `#[extern]` 함수(C
콜백) 안의 `suspend`가 이 panic이고, 같은 자리의 `await`는 'Cannot await across a host call.'이다. 이것은 0.5.13 릴리스
노트의 N-108 항목을 인용한 것이다. FFI 시험 라이브러리가 필요해 이 장에서 돌리지 않았다. `s.spawn` 스레드의 진입도
fiber가 되어 그 안의 C 콜백이 같은 규칙을 따른다(4.11).

루트 맥락(어느 fiber도 아님)의 `suspend`는 no-op이다(`vm.c:1611~1615`). Lua는 오류를 내고, Squirrel은 VM을 호스트로
돌려준다. Cyber는 `CL_YIELD`를 넣지 않기로 했다(2026-11-20).

#### 예제로 보기: 중첩 fiber의 전환 순서

fiber 안에서 다른 fiber를 만들어 재개하고, 바깥 fiber는 보통 함수 `helper` 안에서 멈춘다. 들여쓰기는 어느 스택에서
도는지를 나타낸다.

```cy
-- x07_fiber_order.cy
fn inner():
    print('      inner 1')
    suspend
    print('      inner 2')

fn helper():
    print('    helper: suspend')
    suspend
    print('    helper: back')

fn outer():
    f := fiber inner()
    print('  outer: resume inner')
    print('  outer: inner is %{f.resume()}')
    helper()
    print('  outer: inner is %{f.resume()}')

f := fiber outer()
print('root: created %{f.status()}')
print('root: outer is %{f.resume()}')
print('root: between')
print('root: outer is %{f.resume()}')
```

```
root: created FiberStatus.suspended
  outer: resume inner
      inner 1
  outer: inner is FiberStatus.suspended
    helper: suspend
root: outer is FiberStatus.suspended
root: between
    helper: back
      inner 2
  outer: inner is FiberStatus.done
root: outer is FiberStatus.done
exit=0
```

| 순서 | 명령 | 떠난 스택 → 들어간 스택 | `cur_fiber` | `prev_fiber` 사슬 |
| --- | --- | --- | --- | --- |
| 1 | `outer` resume | 루트 → outer | outer | outer → 없음 |
| 2 | `inner` resume | outer → inner | inner | inner → outer |
| 3 | `inner`의 `suspend` | inner → outer | outer | outer → 없음 |
| 4 | `helper`의 `suspend` | outer(깊이 2) → 루트 | 없음 | 없음 |
| 5 | `outer` resume | 루트 → outer의 `helper` 안 | outer | outer → 없음 |
| 6 | `inner` resume, `FIBER_END` | outer → inner → outer | outer | outer → 없음 |
| 7 | `outer`의 `FIBER_END` | outer → 루트 | 없음 | 없음 |

`suspend`에는 목적지가 없다. 언제나 `prev_*`에 적힌 resume한 쪽으로 돌아가고(asymmetric), 그 값은 resume할 때마다 새로
적힌다. 4에서 루트로 나간 동안 `inner`는 멈춘 채 `outer`의 지역 변수로 남아 있다. 루트가 `inner`를 재개할 길은 없다.
`Fiber`가 `NoCopy`이고 owner가 `outer`의 프레임이기 때문이다.

5에서 실행은 `outer`의 처음이 아니라 `helper`의 `suspend` 다음 줄에서 이어진다. 이것이 stackful의 뜻이다. `helper`의
시그니처에는 멈춤 표시가 없다. stackless인 Python generator로 같은 것을 쓰려면 `helper`도 generator여야 하고 호출은
`yield from helper()`가 된다.

#### 스택 성장과 borrow 패치

fiber 스택은 512 B에서 시작하므로 자주 옮겨진다. 옮겨질 때 그 스택 안을 가리키는 borrow를 고치는 일은 06장의 포인터
레이아웃 표(`get_ptr_layout`, `thread.zig:285`)가 맡는다. fiber가 추가한 어려움은 "다른 스택의 프레임이 이 스택을
borrow하고 있을 수 있다"는 것이다. `scope` 블록의 fiber가 블록 밖 값을 빌리기 때문이다.

그래서 `growStackPrecise`(`thread.zig:1499`)는 자기 프레임을 고친 뒤 `Thread.patchFiberPtrs`(`thread.zig:1475`)를
부른다. 이 함수는 스레드의 모든 멈춘 fiber의 프레임을 걸어, 옮겨진 범위를 가리키는 레지스터를 고친다. 실행 중인 사슬은
걷지 않는다. borrow를 가진 fiber는 borrow를 내준 프레임의 `Scope`를 통해서만 resume되므로, borrow를 내준 스택이 실행
중일 때 빌린 fiber는 멈춰 있다는 논증이다(`project_coroutines.md` "범위 안 borrow 구현").

스택을 옮긴 뒤 내부 포인터가 틀리던 이 영역의 결함(F-156 ~ F-159)은 0.4.13에 고쳐졌다. 0.5.13이 둘을 더 닫았다. 이 둘은
릴리스 노트의 기록을 인용한 것이다.

- 프레임이 새 fiber 스택보다 큰 진입 함수(큰 구조체 인자)의 첫 `resume`이 VM을 죽이던 것(N-100).
- `spawn`의 인자나 결과가 새 스레드의 첫 스택보다 클 때 스택 끝을 넘겨 쓰던 것(N-114).

모든 멈춘 fiber를 걷는 데는 비용도 든다. 스택이 한 번 옮겨질 때의 일이 그 스레드의 멈춘 fiber 수에 비례하므로, fiber
N개가 각자 한 번씩 스택을 키우면 N²이다. 0.5.13에서는 fiber 안의 `time.sleep` 한 번이 새 fiber의 64칸 스택을 넘긴다.
그래서 자는 fiber 2000개의 시작이 0.5.10의 52 ms에서 약 0.9 s로 늘었다(실험 6.18, 이 판에서 찾은 성능 회귀 N-144).

0.5.14 뒤에는 다른 fiber를 시작한 적이 없는 스택(`Fiber.has_started`)이 옮겨지면 걷지 않는다. 스택의 borrow는 그
스택에서 시작한 fiber의 인자로만 밖에 나가기 때문이다. 자는 fiber의 시작은 다시 N과 무관하게 약 52 ms다.

### 4.4 `Future`와 colorless `await`

`Future[T]`는 `^FutureValue[T]` 하나를 담은 구조체다(`core.cy:6469`). `FutureValue`는 `shared_state`, `completed`,
`tag`, `data ?T`를 담는다(`core.cy:6503`). `shared_state`는 spawn 스레드의 동기 상태이고, 없으면 null이다. `tag`는
호스트가 붙인다. 맨 앞에는 upstream의 continuation 큐에서 온 `cont_head` · `cont_tail`도 남아 있다(4.7).

`await()`(`core.cy:6475`)는 컴파일 시간 builtin `@await_`로 VM 명령 `AWAIT` 하나를 낸다. 0.5.11부터 복사할 수 없는
결과(`NoCopy`, `Map`이나 그것을 가진 레코드)는 `await`가 옮겨 꺼낸다. 이때 같은 future의 두 번째 `await`는 'The result
of this future was taken by an earlier `await` or `outcome`.' panic이다. `AWAIT` 명령은 맥락에 따라 세 가지로 갈린다.

```text
                         AWAIT  (src/vm.c:1633)
                            │
     ┌──────────────────────┼──────────────────────────────────┐
     ▼                      ▼                                  ▼
 cur_fiber != NULL     루트, shared_state 있음            루트, shared_state 없음
 미완료 Future          (spawn 스레드의 Future)            (FutureResolver · 호스트 · timer)
     │                      │                                  │
 await_single 기록      zAwait: 상태 2/5까지              timer면 그 시각까지 잔다
 대기 표 등록           큐의 스레드 작업을 직접 돌리며     그 밖에는 메인 스레드 · host_depth 0일 때
 FIBER_SWITCH_OUT       progress epoch로 futex 대기       RES_AWAIT → eval이 CL_AWAIT로 나감
 (resume은 같은 AWAIT   (src/vm.zig:1356)                  아니면 panic
  명령을 다시 실행)
```

colorless의 근거는 이 그림의 왼쪽 가지다. `await`는 함수 시그니처를 바꾸지 않는다. 보통 함수
`fn ask(fut Future[int]) -> int`가 fiber 안 깊이 50에서 불리면 그 fiber만 멈추고, 루트에서 이미 완료된 Future로 불리면
그대로 통과한다(실험 6.4).

fiber 안의 멈춤에는 힙 할당이 없다. `f->await_single`에 Future를 적고 `await_ptr`가 그 필드를 가리킨다. 멈춘 fiber의
`resume`은 같은 `AWAIT` 명령을 다시 실행한다. 그래서 "대기 중인 fiber를 resume하면 본문에 들어가지 않고 바로
`.suspended`"라는 동작에 따로 코드가 없다.

timer 칸의 "timer"에는 0.5.11부터 fiber가 기다리는 소켓의 future도 든다. `fiber_wait.isTimer`가 둘 다 센다. 여기서
timer는 스레드가 스스로 완료하는 future라는 뜻이다(4.12).

0.5.13은 맨 앞에 분기 하나를 더했다. 기다리는 future가 취소된 scope 스레드의 것(상태 7)이고, 조상 scope가 자기 스레드도
취소하는 중일 때의 분기다(`zAwaitWaitsForCancel`, `vm.zig:1343`). 이때는 panic하지 않고 `suspend`처럼 그 명령에서 실행을
내준다. 그러면 scope가 그 자리의 cancel pad로 fiber를 푼다(4.11).

fiber 안의 `await`는 큐에 쌓인 spawn 작업을 직접 돌리지 않는다. 이 점이 루트와 다르다(`vm.zig:1313` 주석). 처음 구현은
돌렸는데, 그 작업이 fiber 안에서 끝까지 돌아 형제 fiber가 시작도 못 했다. 이 문제는 Release 빌드 테스트가 순서로 잡았다.
그래서 큐의 작업은 루트의 `Fiber.wait_ready` · `@scope_wait`이 돌린다.

`Future.wait_any(futures [&]Future[%T]) -> int`(`core.cy:6554`)에는 새 opcode가 없다. builtin `@await_any`가
`CALL_HOST`에 `RET_AWAIT`(2) 또는 `RET_FIBER_AWAIT`(3)를 돌려주는 방식이다(`vm.c:1024`, `1029`). 호스트 함수 호출의 pc를
그대로 두고 나가서, 재개 때 같은 호출을 다시 실행한다. fiber에서는 빌린 목록을 그대로 쥐면 멈춘 동안 다른 맥락이 목록을
바꿀 수 있다. 그래서 Future마다 참조를 하나씩 잡은 사본(`await_owned`)을 둔다.

0.5.11에 둘이 더해졌다.

- `Future.await_all(futs) -> []T`(`core.cy:6563`): JS의 `Promise.all`에 해당한다. `NoCopy` 결과는 컴파일 오류다.
- `time.await_timeout(fut, d)`(`src/std/time.cy:434`): tokio의 `timeout`, Python의 `asyncio.wait_for`에 해당한다. 시간이
  지나면 `error.TimedOut`을 주지만 일을 멈추지 않는다. spawn 스레드는 계속 돌고, 같은 future를 다시 `await`할 수
  있다(실험 6.17). `Future[%E!%T]`를 받는 overload는 `(TimeoutError || E)!T` 한 겹을 돌려준다.

fiber를 멈추는 내장 호출은 런타임 exclusivity의 대상이다. 0.5.10까지는 내장 함수 호출이 "스크립트 코드를 돌리지
않는다"고 보아 borrow 인자를 런타임 표(06장 4.9)에 적지 않았다. 그런데 fiber를 멈추는 호출(`Future.await`, `time.sleep`,
`Scope.join`) 동안에는 같은 스레드의 다른 fiber가 돈다. 멈춘 호출이 빌린 자리를 그 fiber가 바꾸면, 깨어난 호출이 해제된
메모리를 읽었다. 예컨대 전역 리스트의 `G[0].await()` 도중에 `G = {}`를 실행하면 segfault가 났다.

0.5.11부터 그런 함수는 `#[runs_script]`로 표시한다. `Future.await`(`core.cy:6474`), `Fiber.resume` · `cancel`,
`Scope.join` · `abort`, `time.sleep`이 그렇다. 표시 없이 fiber를 멈추거나 이어 돌리는 표준 모듈 본문은 컴파일
오류다(`project_io_blocking_model.md` "빌림 기록"). 대가는 그런 호출마다 붙는 `@borrow_push` · `@borrow_pop`이다.

같은 기록이 `^Generator`의 `next()`에도 붙는다. builtin 템플릿 인스턴스의 타입 인자가 프로그램 코드를 실을 수 있으면, 그
인스턴스의 메서드는 스크립트를 돌릴 수 있는 호출로 보기 때문이다(`sema_call.instanceRunsScript`,
`src/sema_call.zig:629`. 10장 N-5의 수정). 실험 6.11의 generator 수치가 그 비용을 보인다.

#### 예제로 보기: 라이브러리 콜백 안의 `await`

색이 실제로 아픈 자리는 직접 부르는 함수가 아니라 고차 함수다. 색 있는 언어에서 콜백이 멈출 수 있으려면 `sort`나 `map`
자체가 async 판이어야 한다. 여기서는 표준 라이브러리의 `sort_by_key`에 `await`하는 키 함수를 넘긴다.

```cy
-- x07_color_hof.cy
-- 보통 함수: fiber도 Future도 모른다
fn describe(id int, look &OpaqueFunc[fn(int) -> int]) -> str:
    return 'id %{id} -> %{look(id)}'

fn show(name str, futs ^ArrayStore[Future[int]]):
    ids := []int{0, 1, 2}
    ids.sort_by_key(|i| futs[i].await())       -- 표준 라이브러리의 정렬 한가운데서 멈춘다
    print('  %{name}: by score %{ids}')
    print('  %{name}: %{describe(0, |i| futs[i].await())}')

rs := []FutureResolver[int]{FutureResolver.new(int), FutureResolver.new(int), FutureResolver.new(int)}
futs := ^ArrayStore[Future[int]]{}
for rs |r|:
    futs << r.future()

f := fiber show('fiber', futs)
print(f.resume())
for {30, 10, 20} |i, score|:
    rs[i].complete(score)
    print('complete %{i}: %{f.resume()}')

show('root', futs)                             -- 같은 함수, 이미 끝난 Future
```

```
FiberStatus.suspended
complete 0: FiberStatus.suspended
complete 1: FiberStatus.suspended
  fiber: by score {1, 2, 0}
  fiber: id 0 -> 30
complete 2: FiberStatus.done
  root: by score {1, 2, 0}
  root: id 0 -> 30
exit=0
```

`sort_by_key`(`core.cy:2119`)는 원소마다 키 함수를 한 번 부르는 보통 Cyber 함수다. 첫 `resume`은 0번 키에서,
`complete 0` 뒤의 `resume`은 1번 키에서 다시 멈춘다. 그때마다 스택에는 `show` → `sort_by_key` → lambda → `await`의
프레임이 그대로 남아 있고, 라이브러리에도 `describe`에도 fiber를 위한 코드가 없다. 같은 `show`가 루트에서는 멈춤 없이
지나간다.

JS의 `Array.prototype.sort`에 async 비교 함수를 넘기면 오류 없이 틀린다(node 22.24.0에서 실행).

```js
const futs = [30, 10, 20].map((v) => Promise.resolve(v));
const ids = [0, 1, 2];
ids.sort(async (a, b) => (await futs[a]) - (await futs[b]));
console.log("async comparator:", ids);
(async () => {
  const keys = await Promise.all(futs);
  console.log("keys first:", [0, 1, 2].sort((a, b) => keys[a] - keys[b]));
})();
```

```text
async comparator: [ 0, 1, 2 ]
keys first: [ 1, 2, 0 ]
```

비교 함수가 수가 아니라 Promise를 돌려주고, 그것이 `NaN`으로 바뀌어 "같다"로 취급된다. 고치려면 키를 먼저 모두 기다린 뒤
동기 정렬을 해야 한다.

Cyber가 치르는 대가는 반대편에 있다. `ids.sort_by_key(...)`라는 호출 한 줄이 다른 fiber에 실행을 내줄 수 있다는 사실이
타입에도 호출 자리에도 보이지 않는다. 그 사이 다른 fiber가 `ids`를 건드리는 문제는 정적 borrow 검사와 위에 적은 런타임
borrow 기록이 맡는다. 또 이 방식은 콜백을 부르는 쪽이 Cyber 함수일 때만 성립한다. C 함수가 부르는 콜백이면 'Cannot await
across a host call.'이다.

### 4.5 `scope |s|:`: structured concurrency와 borrow

#### 낮추기

파서는 문장 머리의 `scope` 뒤가 `|`일 때만 블록으로 본다. 다른 자리의 `scope`는 06장의 lifetime 수식어다. sema의
`sema_scope_stmt`(`src/sema_stmt.zig:2002`)는 `try` 블록과 같은 방식으로 본문의 `!`를 가로채(`Proc.try_ctx`) 다음 꼴로
낮춘다.

```text
s := @scope_new()
<body>                         -- 본문의 `!` 실패: @scope_abort(&s); 오류를 semaPropagateError로 내보냄
@scope_join(&s)!               -- 끝에 닿으면 합류, 그 결과를 `!`처럼 처리
```

본문이 끝난 뒤에야 fiber가 돈다. `s.start`는 fiber를 만들어 큐에 넣을 뿐이다(`core.cy:7012`). `s.spawn`의 스레드는
반대로 호출할 때 시작해 본문과 함께 돈다(4.11). 출구는 셋으로 나뉜다.

- 끝에 닿음: `@scope_join`.
- 본문의 `!` 실패: 취소(`abort`)한 뒤 오류를 전파한다.
- `return` · `break` · `continue`: 취소가 아니라 합류다. `semaScopeExitJoin`(`sema_stmt.zig:2336`)이 그 문장 앞에
  `s.join()!`을 넣는다. `return expr`의 식은 합류 뒤에 분석하고 실행한다. 합류하는 동안 fiber가 오류를 내면, 그 문장이
  실행되는 대신 오류가 블록을 떠난다. LSP는 그 문장에 Information 진단과 inlay hint `waits for fibers`를 낸다(0.4.15).

마지막 규칙을 다른 언어와 비교할 때는 범위가 문법 블록인지 클로저인지를 먼저 가른다. 바깥 함수의 `return` · `break`가
범위를 직접 가로지를 수 있는 것은 블록꼴뿐이다.

- Trio의 `async with` nursery와 asyncio `TaskGroup`은 그때 자식을 기다린다. 취소하지 않는다.
- Java `StructuredTaskScope`(try-with-resources)는 `join()` 없이 닫히면 `close()`가 scope를 취소하고, 스레드가 끝나기를
  기다린 뒤 `IllegalStateException`을 던진다. 자식이 범위보다 오래 살지 않는다는 불변식은 같지만 조기 탈출을 프로그래밍
  오류로 본다.

클로저꼴(Kotlin `coroutineScope { }`, Swift `withTaskGroup`, Rust `thread::scope`)에서는 `return`이 클로저만 끝낸다.
그래서 같은 질문이 "본문이 자식보다 먼저 끝나면"으로 바뀌고, 답은 셋 다 기다림이다.

- Kotlin은 블록과 그 안에서 시작한 coroutine이 모두 끝나야 반환한다.
- Swift는 정상 반환이면 남은 child task를 암묵적으로 await하고, throw면 취소한 뒤 await한다(SE-0304).
- Rust는 join하지 않은 스레드를 함수 반환 전에 join한다.

Cyber는 블록꼴이면서 기다리는 쪽이다. 본문이 오류로 끝나면 Swift의 throw처럼 취소한 뒤 합류한다(`project_coroutines.md`
"다른 언어의 블록 안 조기 탈출"). 그 문서가 "기억, 미확인"이라 적은 Kotlin, Rust, asyncio 칸은 이 장에서 각 공식 문서로
확인했다. LSP 알림은 선례를 따라 두었다. flake8-async ASYNC121('return, continue, and break inside a TaskGroup / Nursery
can lead to counterintuitive behaviour.')이 같은 지점을 lint로 경고한다.

함수 안의 `scope` 블록은 `!T` · `error` 반환이나 바깥 `try`가 필요하다. 오류가 나갈 길이 있어야 하기 때문이다. `void`
fiber만 쓰는 블록에도 요구한다. 규칙을 하나로 두려는 것이다.

0.5.7부터 블록의 오류 타입은 `s.start`로 시작한 fiber들의 오류 집합의 합이다.

- `void` fiber는 더하는 것이 없다. 열린 `!void`가 하나라도 있으면 열린 `error`다.
- 0.5.13부터 `s.spawn`의 진입 함수가 `E!T`를 돌려주면 그 `E`도 더한다(`addScopeMember`, `sema_stmt.zig:2247`).
- `s.timeout(...)`이 있으면 `noteScopeTimeout`(`sema_stmt.zig:2225`)이 `TimeoutError`(`core.cy:818`)를 합친다.
- 블록 이름을 `s.start` · `s.spawn` · `s.active` · `s.timeout` · `s.cancel_after`가 아닌 방식으로 쓰면 열린 `error`로
  본다. 예컨대 다른 함수에 `&s`를 넘기면 아무 fiber나 시작될 수 있기 때문이다.

0.5.11부터 `Scope`의 메서드는 `&&Scope`가 아니라 `&Scope`를 받는다. 상태가 힙에 있어 shared borrow로 충분하다. 그래서
`join`이 도는 동안 fiber가 같은 `^Scope`에 `start`할 수 있다.

#### 예제로 보기: 본문에서 fiber를 기다리면

`s.start`의 fiber는 합류할 때 돌고 `s.spawn`의 스레드는 호출할 때 시작한다. 본문에서 결과를 기다릴 수 있는가가 여기서
갈린다.

```cy
-- x07_start_body_wait.cy
fn work(r FutureResolver[int]):
    print('  work runs')
    r.complete(42)

fn twice(n int) -> int:
    return n * 2

scope |s|:
    f := s.spawn(twice, {21})
    print('thread result in the body: %{f.await()}')

r := FutureResolver.new(int)
scope |s|:
    s.start(work, {r})
    print('active=%{s.active()}, body waits for the fiber')
    print(r.future().await())
```

```
thread result in the body: 42
active=1, body waits for the fiber
panic: The evaluation was abandoned while it awaited a future.

core:6476:5 Future.await:
    @await_(as[&FutureValue[T]] self.inner)
    ^
x07_start_body_wait.cy:17:11 main:
    print(r.future().await())
          ^
exit=1
```

둘째 블록의 'work runs'는 찍히지 않는다. 본문의 `await`는 루트 맥락의 대기라 fiber를 돌리지 않고, `work`를 돌릴
`Scope.run`은 본문이 끝나야 불린다. 완료할 주체가 없는 대기이므로 CLI가 버린다(6.4의 `f3_root_abandon.cy`와 같은 경로).
결과를 쓰는 일도 fiber로 옮기면 순서가 풀린다.

```cy
-- x07_start_body_fix.cy
fn work(r FutureResolver[int]):
    print('  work runs')
    r.complete(42)

fn use_result(f Future[int], out &int):
    print('  use_result waits')
    out.* = f.await() + 1

r := FutureResolver.new(int)
out := 0
scope |s|:
    s.start(use_result, {r.future(), &out})
    s.start(work, {r})
    print('body end')
print('out=%{out}')
```

```
body end
  use_result waits
  work runs
out=43
exit=0
```

`use_result`가 먼저 돌아 대기 표에 들어가고, `work`의 `complete`가 그것을 준비 큐로 옮긴다. 값은 블록보다 먼저 선언한
`out`을 빌려 밖으로 낸다.

asyncio `TaskGroup`이라면 본문의 `await`가 이벤트 루프로 돌아가므로 첫 꼴도 진행한다. Cyber에는 루트 맥락에서 돌고 있는
루프가 없다. 그래서 본문을 "무엇을 시작할지 적는 구간"으로 한정했다. 대신 본문이 fiber와 번갈아 돌지 않으므로, 본문이
끝날 때까지 빌려준 값을 다른 fiber가 바꾸는 일도 없다.

#### borrow 규칙

`Scope.start`(`core.cy:7012`)는 일반적으로 borrow 인자를 받지 않는다(`sema_hint.checkScopeStartCall`,
`src/sema_hint.zig:431`). 예외는 수신자가 `scope` 블록의 이름이고 둘째 인자가 리터럴 `{...}`인 호출뿐이다. 그때
`semaScopeStart`(`sema_stmt.zig:2385`)가 리터럴의 borrow 원소마다 값을 소유한 지역 변수를 찾아 세 가지를 본다.

1. 임시 값의 borrow면 오류다.
2. 소유한 지역 변수가 `scope` 블록의 이름보다 뒤에 선언됐으면 오류다: 'A fiber of the `scope` block cannot borrow
   `inner`, which is declared inside the block and is gone before the fibers are done. Declare it before the block.'
3. 그 밖에는 `checkSharedBorrow` · `checkExclusiveBorrow`를 거쳐 소유한 지역 변수의 활성 borrow 수를 올리고, 블록이 끝날
   때 내린다. 그동안 본문은 그 값을 resize하거나 옮기지 못하고, `&&a`는 fiber 하나에만 줄 수 있다.

"블록보다 먼저 선언"이 기준인 이유는 소멸 순서다. 본문의 지역 변수는 본문이 끝날 때 해제되고 합류는 그 뒤다. `s`보다
먼저 선언된 지역 변수는 어느 출구에서든 `s`보다 늦게 해제된다. 그러므로 soundness 논증은 "`s`가 소멸하기 전에 모든
fiber가 끝난다"로 줄어든다. 이 명제가 성립하는 경로는 넷이다.

- 정상 끝: `@scope_join`이 합류시킨다.
- 조기 출구: `s.join()!`이 합류시킨다.
- 본문의 `!` 실패: `@scope_abort`가 남은 fiber를 취소하고 `run()`으로 끝까지 돌린다.
- 그 밖의 모든 경로: `Scope.@deinit`(`core.cy:6995`)이 맡는다. scope를 쥔 fiber가 취소된 것이면 `abort()`를, 아니면
  `run()`을 부른다. `abort()`도 안에서 `run()`을 부른다.

Rust leakpocalypse의 구멍은 guard를 `Rc` 순환이나 `mem::forget`으로 누수시켜 소멸자를 건너뛰는 것이었다. 여기서는 규칙
하나가 이 구멍을 막는다. 블록의 `Scope`는 `NoCopy`이고 `move`할 수 없어, 힙 객체나 다른 owner로 옮겨 누수시킬 길이
없다('Cannot move `s`: it is the scope of a `scope` block, ...', 0.4.17). 남은 경로는 panic이고, 4.6 끝에서 다룬다.

일반 `fiber f(&n)`은 'Cannot borrow a stack value across fibers. The parameter type is `&int`. Use `^T`.'
오류다(`semaFiberExpr`, `src/sema_call.zig:1234`). `s.spawn`은 블록 이름에서도 borrow를 받지 않는다(4.11). `fiber:`
블록은 람다의 캡처 규칙을 따른다. 값은 복사하고 `^T`는 공유한다.

#### `Scope.run`

블록과 `Scope.join`의 실제 스케줄러는 Cyber로 쓴 `Scope.run`(`core.cy:7130`)이다. 런타임에 전역 스케줄러를 두지 않는다는
결정(2026-11-12 단계 3 결정 1)의 결과다.

```cy
-- src/builtins/core.cy:7130~ (요약)
while:
    if @scope_threads_poll(self.queue):          -- 0.5.13: 끝난 scope 스레드를 걷는다. 오류면 첫 오류로
        ...
    if !cancelled and self.state.err != none:   -- 오류를 처음 본 바퀴에 나머지를 모두 취소
        cancelled = true
        self.cancel_all()                        -- fiber는 cancel pad로, 스레드에는 취소 요청
    else cancelled:
        @scope_cancel_threads(self.queue)        -- 오류 뒤에도 도는 fiber가 새로 띄운 스레드
    if self.state.deadline and self.members() > 0:
        mode := @scope_deadline_due(self.queue)  -- 1: timeout, 2: cancel_after, 3: 위쪽 scope의 취소(scope 스레드 안)
        ...
    child := @scope_pop(self.queue)               -- 준비 큐에서 하나
    if child == none:
        if self.members() == 0: break             -- fiber와 스레드가 모두 없을 때 끝난다
        if !@scope_wait(self.queue): @scope_wake_all(self.queue)
        continue
    if self.state.err != none and fiber_cancel(child):   -- 오류 뒤에 시작된 fiber
        @fiber_deinit(child)
        continue
    if @bitCast(FiberStatus, @fiber_resume(child)) == .done:
        @fiber_deinit(child)
    else:
        @scope_park(self.queue, child)            -- await면 park, suspend면 큐 끝
```

`members()`는 끝나지 않은 fiber 수와 scope가 끝을 보지 못한 스레드 수의 합이다(`core.cy:7064`). fiber 진입은
`@scope_entry[Sig]`(`core.cy:7228`)다. 반환 타입이 `!void`이면 `try`로 받아 `ScopeState.err`에 첫 오류만 둔다. 실패한
fiber가 있으면 위 루프의 다음 바퀴가 `err`를 보고 나머지를 모두 취소하므로, 준비 큐에서 그 뒤에 서 있던 형제는 돌지
않는다. 조기 출구 뒤 fiber의 오류가 panic이 되던 F-110을 고친 뒤에 확정한 규칙 4다(결정 문서는 준비 큐를 한 번 도는 것을
라운드라고 부르고, 이 규칙을 "같은 라운드의 뒤쪽 형제도 바로 취소한다"로 적는다).

#### 예제로 보기: 한 fiber가 실패했을 때의 취소 순서

fiber 다섯 개 가운데 셋째가 실패한다. 앞의 둘은 한 함수 안쪽에서 기다리는 중이고, 뒤의 둘은 아직 시작하지 않았다.

```cy
-- x07_cancel_order.cy
type Res:
    name str

fn (&Res) @deinit():
    print('  close %{self.name}')

fn hold(name str, f Future[int]) -> !void:
    outer := Res{name: '%{name}.outer'}
    print('  %{name}: wait')
    use_it(name, f)
    print('  %{name}: never')

fn use_it(name str, f Future[int]):
    inner := Res{name: '%{name}.inner'}
    _ = f.await()

fn fail(name str) -> !void:
    r := Res{name: name}
    print('  %{name}: fail')
    return error.Boom

r := FutureResolver.new(int)
try:
    scope |s|:
        s.start(hold, {'a', r.future()})
        s.start(hold, {'b', r.future()})
        s.start(fail, {'c'})
        s.start(hold, {'d', r.future()})
        s.start(fail, {'e'})
else |err|:
    print('scope: %{err}')
```

```
  a: wait
  b: wait
  c: fail
  close c
  close a.inner
  close a.outer
  close b.inner
  close b.outer
scope: error.Boom
exit=0
```

| 시점 | 준비 큐 | 기다림(park) | 한 일 |
| --- | --- | --- | --- |
| 본문 끝 | a b c d e | | `@scope_join` → `run` |
| 바퀴 1 · 2 | c d e | a b | a와 b가 `await`에서 멈춤 |
| 바퀴 3 | d e | a b | c가 오류를 반환. 자기 지역 변수(`close c`)를 먼저 정리하고 `ScopeState.err`에 적음 |
| 바퀴 4의 앞부분 | | | `err`를 보고 `cancel_all`: a → b → d → e |
| 끝 | | | 멤버가 0이라 루프를 떠나고 `join`이 `error.Boom`을 돌려줌 |

정리 순서는 두 겹이다. fiber 사이에서는 시작한 순서를 따른다(`@scope_first` · `@scope_next`가 걷는 목록). 한 fiber
안에서는 안쪽 프레임부터 정리한다. 한 fiber의 정리가 완전히 끝난 뒤에 다음 fiber로 간다.

d와 e는 이름이 한 번도 찍히지 않는다. 한 번도 resume하지 않은 fiber를 취소할 때는 진입 함수를 부르지 않고 인자만
해제하기 때문이다. 그래서 e의 오류는 생기지도 않는다. asyncio `TaskGroup`은 오류를 모두 모으지만(`ExceptionGroup`),
`scope`는 첫 오류 하나만 내보낸다.

fiber 사이의 정리 순서는 시작의 역순이 아니다. 그러므로 b의 자원이 a의 자원을 쓰는 것처럼 시작 순서에 기대는 정리 의존은
fiber 사이에 두지 말고 블록 밖의 owner에 두어야 한다.

### 4.6 취소: cancel pad를 통한 강제 unwind

#### 메커니즘

취소는 04장의 landing pad(Itanium C++ ABI에서 unwind 중 정리 코드가 실행되는 진입점)와 같은 아이디어를 바이트코드에 옮긴
것이다. 차이는 unwinder가 없다는 점이다. 멈춘 fiber의 스택에 있는 각 프레임의 반환 주소를 패드로 바꿔 놓고 fiber를 한 번
resume한다. 그러면 프레임들이 위에서부터 자기 패드를 실행하고 `return`해 결국 `FIBER_END`에 닿는다. 정상 실행 경로에는
명령이 하나도 늘지 않는다. ReleaseFast에서 `fib(32)`와 문자열 연결 30만 회가 변경 전과 같은 0.08 s였다는 기록이
있다(`project_coroutines.md` "취소 구현").

1. sema의 `semaCancelPad`(`src/sema_call.zig:884`)가 fiber가 멈출 수 있는 트리 IR 지점마다 정리 블록을 만들어
   `Chunk.cancel_pads`(IR 노드 → 패드)에 적는다.
   - 멈출 수 있는 지점은 호출(`.call` · `.call_ptr` · `.call_union` · `.call_trait` · `@call`), `suspend`, `await`,
     스크립트 `@deinit`을 부를 수 있는 소멸이다.
   - 블록의 내용은 `return`처럼 살아 있는 지역 변수를 소멸하는 `semaDestructBlock3(c, b, var_end)` + `.ret`이라 사용자
     `@deinit`이 불린다. 블록 끝의 소멸 도중인 지점이면 `var_end`가 이미 소멸하는 지역 변수를 뺀다.
   - 살아 있는 지역 변수의 해시가 같은 연속 지점은 블록을 공유한다.
   - 블록을 만들기 직전에 `semaCancelHoist`(`sema_call.zig:867`)가 식 중간의 소유 값을 지역 변수로 올린다.
     `foo(a(), b())`가 `b()` 안에서 멈출 때 `a()`의 결과가 그런 값이다.
2. MIR이 지점마다 패드의 자리를 정한다. 0.5.12부터 이 단계가 0.5.10의 `bc_gen.zig` `push_cancel_site` ·
   `gen_cancel_pads`를 대신한다.
   - `mir_lower.lowerCancel`(`src/mir_lower.zig:1779`)이 지점마다 `mir.Cancel`(`src/mir.zig:288`: `.none` · `.keep` ·
     `.pad: BlockId`)을 정해 호출, 소멸, `suspend`, `await`의 종결자에 단다.
   - 패드는 그 지점의 지역 변수 대응으로 한 번 낮춘 MIR 블록이고 `cancel_return`으로 끝난다. 살아 있는 지역 변수의
     집합이 같은 지점은 블록을 공유한다.
   - main 블록은 취소될 fiber가 아니므로 `.none`이다. 패드 안의 호출은 `.keep`이다.
   - 인라인된 본문에서는 호출 지점과 인라인된 프레임이 한 프레임이다. 그래서 모두 `.keep`이거나 모두 패드여야 하고,
     어긋나면 `.none`이 된다(`callCancelKind`, `mir_lower.zig:1852`).
   - 배치(`mir.layout`)가 패드를 본문 뒤의 side code로 놓는다. `mir_bc`는 명령을 낸 뒤 지점의 pc와 패드 블록의 pc를
     `cancel_table`에 적는다(`src/mir_bc.zig:636~644`). 패드가 본문 뒤에 놓이므로 표는 pc 순서를 유지한다.
3. 런타임의 `Thread.unwindFiber`(`src/thread.zig:655`)가 스택을 두 번 훑는다. 첫 패스에서는 모든 프레임에 패드가 있는지
   확인하고, 없으면 아무것도 바꾸지 않고 false를 돌려준다. 둘째 패스에서는 `Fiber.pc`와 각 프레임의 `base[1]`(반환
   주소)을 패드로 바꾼다. 각 지점은 `get_unwind_target`(`thread.zig:269`)이 `.pad` · `.keep` · `.unwound` 셋으로
   분류한다.
4. `fiber_cancel`(`core.cy:6872`)이 fiber를 unwind한 뒤 resume한다. 그래도 `.done`이 아니면 패드가 부른 `@deinit`이 다시
   멈춘 것이므로, 다시 unwind하고 resume한다.

`.keep`은 소멸 루틴(`@destruct` · `@partial_destruct` · builtin `@deinit` 등, `isCancelKeepFunc` `sema_call.zig:762`)
안의 지점이다. 그 프레임은 반환 주소를 바꾸지 않고 소멸을 끝까지 한 뒤 자기 호출자의 패드로 돌아간다. 사용자 `@deinit`
프레임은 보통의 패드(곧 반환)를 받는다. 그래서 사용자 코드는 더 돌지 않고, 그 아래의 `@destruct`가 필드를 마저 해제한다.

`.unwound`는 이미 패드의 시작으로 바뀐 반환 주소다. 다시 unwind할 때는 거기서 멈추므로, 몇 번을 멈추든 프레임을 한 번만
걷는다. 깊이 4000에서 0.51 s가 걸리던 것이 0.01 s 미만으로 줄었다(0.4.13).

generator 본문도 패드를 받는다. generator proc의 패드는 `.ret` 대신 `.yield{end: true}`(MIR의 `yield_end`)로 끝난다.
그래서 `RET_Y`의 end 경로로 `gen->done`을 세우고 소비자 프레임으로 돌아간다. 실험 6.6의 (4)가 이 경우다.

패드의 내용은 sema가 정하고 그 자리는 MIR이 정한다. 0.5.12는 이 분업을 MIR로 옮기며 취소 경로의 결함을 여럿 닫았다. N-64
~ N-100 가운데 fiber를 cancel할 때 생기는 이중 해제와 누수가 그것이다. 예를 들어 `^Res{id: susp()}`처럼 필드를 계산하는
중에 취소되면 이미 만든 상자가 샜는데, 필드를 다 계산한 뒤에 상자를 만들게 했다(N-67). 0.5.13에 열려 있는 것은 8절 3에
있다.

#### 의미론

- 취소는 타입에 나타나지 않는다. `await`는 `!T`가 아니라 `T`를 돌려준다. 사용자 코드가 취소를 잡아 삼킬 방법이 없으므로,
  3.6에서 본 "취소 예외를 잡아 재시도"하는 실수가 `retry`에서는 구조적으로 불가능하다(`project_schedule.md` "설계 검토와
  후속").
- 취소 도중 `@deinit`이 다시 `suspend` · `await`하면 그 `@deinit`도 그 자리에서 끝난다. 이 규칙은 0.4.13부터이고, 그
  전에는 'A fiber was suspended while it was cancelled.' panic이었다.
  - Kotlin, Trio와 같은 선택이다. Kotlin은 `finally` 안의 suspend가 곧바로 `CancellationException`을 내고, Trio는 취소된
    범위의 checkpoint가 곧바로 `Cancelled`를 낸다. asyncio는 반대로 `finally` 안의 await를 끝까지 돌린다.
  - 근거는 둘이다. 끝까지 돌리면 취소가 Future를 기다리며 막힐 수 있고, "멈춘 함수는 더 돌지 않는다"는 규칙이 둘로
    갈린다.
  - 실험 6.6 (1)에서 `@deinit`의 `suspend` 뒤 줄이 출력되지 않는다. 같은 `@deinit`이 정상 경로에서는 `suspend` 뒤까지
    돈다(6.6 (2)).
- 한 번도 resume하지 않은 fiber는 `@fiber_cancel`이 `cancelled` 플래그를 켜고 한 번 resume한다.
  `@fiber_entry`(`core.cy:6949`)가 `@fiber_cancelled()`를 보고 호출 없이 반환하면 진입 프레임의 매개변수(인자)가
  해제된다. `Sig`를 아는 해제 함수를 따로 둘 필요가 없는 대신 fiber를 시작할 때마다 호스트 함수 호출이 한 번 든다.
- 취소할 수 없는 fiber(실행 중이거나 패드 없는 지점에 있는 fiber)를 소멸하면 'The fiber is still in progress.'
  panic이다. 'A fiber that was cancelled stopped where it cannot be cancelled.'은 불변식을 지키는 panic이고, 스크립트로
  닿는 경로는 알려지지 않았다.

#### 예제로 보기: 멈춘 자리마다 다른 패드

같은 함수를 1 ~ 4번 resume한 뒤 취소한다. 그때 살아 있는 지역 변수만 소멸해야 한다.

```cy
-- x07_cancel_pad.cy
type Res:
    name str

fn (&Res) @deinit():
    print('  close %{self.name}')

fn eat(r Res):
    suspend
    print('  eat done')

fn steps():
    a := Res{name: 'a'}
    suspend
    if true:
        b := Res{name: 'b'}
        suspend
    c := Res{name: 'c'}
    eat(move c)
    suspend

for 1..5 |k|:
    print('cancel after %{k} resumes:')
    f := fiber steps()
    for 0..k:
        _ = f.resume()
    print('  -> %{f.cancel()}')
```

```
cancel after 1 resumes:
  close a
  -> true
cancel after 2 resumes:
  close b
  close a
  -> true
cancel after 3 resumes:
  close b
  close c
  close a
  -> true
cancel after 4 resumes:
  close b
  eat done
  close c
  close a
  -> true
exit=0
```

resume 횟수마다 살아 있는 값이 다르다.

- 2번 뒤에는 `b`가 살아 있다.
- 3번 뒤에는 `b`가 이미 블록 끝에서 소멸했다. 'close b'는 취소가 아니라 resume 도중에 찍힌 것이다. `c`는 `eat`의
  매개변수로 옮겨졌으므로 `eat`의 패드가 닫고, `steps`의 패드는 `a`만 닫는다. 'eat done'이 없는 것은 `eat`이 `suspend`
  뒤로 이어지지 않고 패드에서 반환했기 때문이다.
- 4번 뒤에는 `eat`이 정상으로 반환하면서 `c`가 이미 닫혔다.

VM은 "지금 무엇이 살아 있는가"를 실행 중에 기록하지 않는다. 그 답은 `cyber compile`의 덤프에서 `steps`의 뒷부분에 있다.

```text
0:868 .suspend_op:
0:869 .addr: %18 = &%4
0:872 .call: core.@destruct(%18..%19) 16
0:877 .ret_0:                                    <- 정상 경로의 끝
0:878 .addr: %10 = &%4                           <- 패드: a
...
0:889 .ret_0:
0:890 .addr: %10 = &%4                           <- 패드: a
...
0:902 .ret_0:                                    <- 패드: 소멸할 것 없음
0:903 .addr: %10 = &%7                           <- 패드: b 다음 a
0:906 .mov: %15 = %10
0:909 .call: core.@destruct(%15..%16) 16
0:914 .addr: %10 = &%4
0:917 .mov: %15 = %10
0:920 .call: core.@destruct(%15..%16) 16
0:925 .ret_0:
0:926 .addr: %10 = &%4                           <- 패드: a
...
```

(`...`는 줄인 자리다.) 정상 경로는 `0:877`에서 끝나고 패드 다섯 개가 그 뒤에 놓인다. 어느 패드로 갈지는 멈춘 pc로
`cancel_table`에서 찾는다. 그래서 취소가 없으면 지불하는 것은 코드 크기뿐이다. C++의 예외 표와 같은 거래다.

#### 예제로 보기: 취소를 예외로 주는 asyncio와의 대조

같은 두 상황(정리 중의 `await`, 취소를 잡는 코드)을 Python으로 돌린다. 실행한 버전은 python3 3.13.18이다.

```python
import asyncio

async def cleanup(log):
    try:
        await asyncio.sleep(5)
    finally:
        log.append("finally: begin")
        await asyncio.sleep(0.01)
        log.append("finally: after await")

async def swallow(log):
    try:
        await asyncio.sleep(5)
    except BaseException as e:
        log.append(f"caught {type(e).__name__}")
    log.append("ran on")

async def main():
    for fn in (cleanup, swallow):
        log = []
        t = asyncio.create_task(fn(log))
        await asyncio.sleep(0.01)
        t.cancel()
        await asyncio.wait([t])
        print(fn.__name__, log, "cancelled:", t.cancelled())

asyncio.run(main())
```

```text
cleanup ['finally: begin', 'finally: after await'] cancelled: True
swallow ['caught CancelledError', 'ran on'] cancelled: False
```

`cleanup`은 정리 안의 `await`를 끝까지 기다린다. 비동기 정리를 쓸 수 있는 대신, 정리가 멈추면 취소한 쪽도 멈춘다.
Cyber의 `@deinit`은 6.6의 (1)처럼 그 자리에서 끝난다.

`swallow`는 취소를 받고도 계속 돌아 정상 완료로 기록된다. Cyber에는 이 함수에 대응하는 코드를 쓸 문법이 없다. 패드는
`try`가 볼 수 있는 값을 만들지 않고 호출자의 패드로 반환할 뿐이다.

#### panic sweep과의 비대칭

panic은 이 경로를 타지 않는다. 05장에서 본 대로 스레드의 힙 페이지를 통째로 해제하고(`freeHeapPages`, `freeAllFibers`,
`freeAllQueues`), 사용자 `@deinit`은 돌지 않는다.

0.5.13은 `@deinit` 대신 호스트 쪽 정리 목록으로 틈 하나를 메웠다. spawn 스레드가 panic하면 그 스레드가 만든 `os.Trap` ·
`Process` · `File` · `Dir` · `Watcher`를 그때 정리한다(`cl_thread_add_cleanup`, N-59). 전에는 이 자원들이 프로그램
끝까지 남았다. 스크립트 타입의 `@deinit`은 여전히 돌지 않는다.

실험 6.7이 이 비대칭을 보인다. `scope` 안에서 형제 fiber가 panic하면 다른 fiber가 쥔 `Res`의 `@deinit`이 출력하지
않는다. 오류(취소)였다면 실험 6.5처럼 'closed 1', 'closed 2'가 찍혔을 것이다.

| 종료 경로 | 프레임별 정리 | 사용자 `@deinit` | 이후 VM |
| --- | --- | --- | --- |
| `return` · 정상 끝 | 블록 끝 소멸 | 돈다 | 계속 |
| fiber 오류 → 형제 취소 | cancel pad | 돈다(멈추면 거기서 끝) | 계속 |
| `Scope.timeout` · `cancel_after` | cancel pad | 돈다 | 계속 |
| panic | 없음(힙 sweep) | 돌지 않는다 | eval 종료, VM 재사용 가능 |
| `cl_vm_abandon` · interrupt | 없음(`exitFibers` 후 sweep) | 돌지 않는다 | eval 종료 |

이 비대칭이 borrow soundness에 주는 의미는 8절 1번이 다룬다.

### 4.7 스케줄링: pull에서 push로

0.4.9의 `Scope.run`은 바퀴마다 모든 자식에게 `waiting()`을 물었다(pull). 기다리는 fiber N개 중 바퀴마다 하나만 깨면
비용이 N²이다. 이 방식은 그 뒤 두 번 바뀌었다. 0.4.13은 fiber 사이의 소유 링크(`owner` · `owned_head`,
`thread.setFiberOwner` `thread.zig:203`)로 "내가 돌리는 fiber의 Future만" 보게 해 헛깨움을 없앴다. 0.4.22는 futex식 대기
표와 준비 큐를 넣어 push로 바꿨다(`src/fiber_wait.zig`).

- 등록: `AWAIT`와 `RET_FIBER_AWAIT`에서 멈출 때 `zFiberRegisterWait` → `fiber_wait.register`(`fiber_wait.zig:702`)가
  `Thread.waits`(키 `*FutureValue` → 대기 fiber 목록)에 fiber를 넣는다. resume, 깨움, unwind, 해제 때 뺀다. 스레드를
  해제할 때는 Future가 먼저 풀릴 수 있으므로, 뺄 때는 fiber 자신의 목록만 읽는다. 옛 `FutureValue.cont_head`(upstream의
  continuation 큐 흔적)를 쓰지 않은 이유도 그것이다.
- 깨움: 같은 스레드에서 Future가 완료되면(`FutureResolver.complete`, `cl_future_complete`, timer, 준비된 소켓)
  `wakeFuture`(`fiber_wait.zig:756`)가 대기자를 꺼내 `wakeFiber`(`fiber_wait.zig:769`)한다. scope의 fiber면 그 scope의
  준비 큐에 넣는다. 그리고 그 큐를 기다리는 fiber(`@scope_wait`에서 멈춘 waiter)로 올라가 같은 일을 한다.
- spawn 스레드의 Future: 힙과 표는 스레드가 소유하고 잠금이 없으므로 worker는 주인 스레드의 표를 건드릴 수 없다. 그런
  Future는 `Thread.shared_waits`에 따로 두고, worker pool의 progress epoch가 바뀌었을 때만 주인이 확인한다(`pollShared`,
  `fiber_wait.zig:790`). futex의 "기대 값이 같을 때만 잔다"는 패턴이 `progressEpoch()` → 상태 확인 →
  `waitProgress(seen)`에 그대로 있다(`worker.zig:110`). 0.5.13부터는 같은 자리에서 scope 스레드의 끝도
  본다(`pollScopeThreads`, `fiber_wait.zig:373`).
- park(`fiber_wait.zig:808`): resume 뒤 다시 멈춘 fiber를 어디에 둘지 정한다. fiber가 이미 끝난 Future를 들고 있거나
  등록되지 않았으면 바로 큐에 넣고, 아니면 `parked`로 둔다. `suspend`만 한 fiber는 큐 끝에 넣는다.

0.4.22 릴리스는 fiber 8000개가 각자 Future를 기다리고 드라이버가 한 바퀴에 하나를 완료하는 경우를 쟀다(ReleaseFast).
시간은 1767 ms에서 6 ms로 줄었다. 같은 시나리오를 0.5.13 ReleaseSafe로 재면 macOS 5 ms, Linux 6 ms였다(실험 6.9). 같은
기계에서 `scope` 없이 손으로 짠 pull 루프는 N=1000/2000/4000에서 27/109/434 ms로 N²였다. `Fiber.waiting` ·
`Fiber.wait_ready`의 계약은 그대로 pull이라, scope를 쓰지 않는 스케줄러는 여전히 이 비용을 진다.

#### 예제로 보기: 준비 큐의 시간 순서

두 fiber는 Future를 기다리고, 하나는 `suspend`만 하고, 나머지 하나는 기다리는 순서와 반대로 Future를 완료한다. 시계를
쓰지 않으므로 순서가 정해져 있다.

```cy
-- x07_ready_queue.cy
fn waiter(name str, f Future[int]):
    print('  %{name}: await')
    v := f.await()
    print('  %{name}: got %{v}')

fn yielder():
    for 0..3 |i|:
        print('  y: turn %{i}')
        suspend

fn driver(ra FutureResolver[int], rb FutureResolver[int]):
    print('  d: complete b')
    rb.complete(2)
    suspend
    print('  d: complete a')
    ra.complete(1)

ra := FutureResolver.new(int)
rb := FutureResolver.new(int)
scope |s|:
    s.start(waiter, {'a', ra.future()})
    s.start(waiter, {'b', rb.future()})
    s.start(yielder, {})
    s.start(driver, {ra, rb})
    print('body end, active=%{s.active()}')
print('joined')
```

```
body end, active=4
  a: await
  b: await
  y: turn 0
  d: complete b
  y: turn 1
  b: got 2
  d: complete a
  y: turn 2
  a: got 1
joined
exit=0
```

| 바퀴 | 꺼낸 fiber | 한 일 | 바퀴 끝의 준비 큐 | 대기 표 |
| --- | --- | --- | --- | --- |
| 1 | a | `await` → park | b y d | a |
| 2 | b | `await` → park | y d | a b |
| 3 | y | 'turn 0', `suspend` | d y | a b |
| 4 | d | b를 완료(`wakeFuture`가 b를 큐 끝에), `suspend` | y b d | a |
| 5 | y | 'turn 1' | b d y | a |
| 6 | b | 'got 2', 끝 | d y | a |
| 7 | d | a를 완료, 끝 | y a | |
| 8 | y | 'turn 2' | a y | |
| 9 | a | 'got 1', 끝 | y | |
| 10 | y | 루프가 끝남 | | |

세 가지를 확인할 수 있다.

- 먼저 시작한 a가 나중에 끝난다. 순서를 정하는 것은 시작이 아니라 완료다.
- `complete`는 대기자를 큐에 넣을 뿐 그 자리에서 전환하지 않는다. 바퀴 4에서 d는 b를 완료한 뒤에도 자기 `suspend`까지
  돈다.
- 기다리는 fiber는 바퀴를 쓰지 않는다. a는 바퀴 1과 9에서만 꺼내진다. 0.4.9의 pull 방식이면 바퀴마다 a와 b에
  `waiting()`을 물었을 것이다.

큐가 FIFO이고 `suspend`가 큐 끝으로 가므로 `y`처럼 계속 준비 상태인 fiber도 다른 fiber를 굶기지 못한다. 굶기는 것은
`suspend` 없는 계산이다(4.8의 예제).

### 4.8 timer와 시한 (0.5.10)

0.5.9까지는 "시간으로 깨어나는 대기"가 없었다. `time.sleep`이 스레드 전체를 100 ms 조각으로 막았으므로, `scope` 안의
fiber 5개가 각자 100 ms를 자면 약 520 ms가 걸렸다(`project_schedule.md` 측정).

1층은 스레드별 timer다. `Thread.timers`는 `(at, id, target, kind)`의 이진 heap(`fiber_wait.zig:33` `Timer`,
`TimerQueue = std.PriorityQueue`)이고 `Thread.timer_ids`는 target → id 표다.

timer는 Future를 retain하지 않는다. 완료되지 않은 Future가 해제되면 `FutureValue.@deinit`(`core.cy:6519`)이
`@timer_forget`으로 `timer_ids`에서만 빼고, heap의 항목은 맨 앞에 올 때 버린다. 같은 주소에 새로 생긴 Future와는 `id`로
구별한다. 버린 항목이 산 것의 두 배를 넘으면 heap을 줄인다(`forgetTimer`, `fiber_wait.zig:107`). 마감이 흩어진 fiber
5000개에서 처음 구현(정렬된 배열 + 선형 `isTimer`)은 CPU 0.46 s를 썼고 지금은 0.17 s라는 기록이 있다.

- 발화: `fireTimers`(`fiber_wait.zig:295`)가 만료된 timer의 Future를 완료하고 `wakeFuture`한다. 대기 루프 네
  곳(`zAwait`의 루트 경로, `await_any`, `fibers_wait`, `scope_wait`)과 `scope_pop`, 그리고 대기하던 fiber의
  `FIBER_RESUME`(`zFireTimers`)이 이것을 먼저 부른다. `FIBER_RESUME`에서 부르는 것은 `wait_ready` 없이 `resume`만 하는
  손 루프가 끝나지 않던 문제(Fable 리뷰)를 고친 결과다.
- 잠: 기다릴 것 중 spawn 스레드의 것이 아닌 것이 모두 timer면(`onlyTimers`, `fiber_wait.zig:402`) 다음 timer까지 자되,
  길어야 100 ms 잔다(`waitTimer`, `fiber_wait.zig:458`). 100 ms 상한은 `cl_vm_interrupt`를 보기 위해서다. fiber가 소켓을
  기다리고 있으면 같은 자리에서 sleep 대신 `poll`을 한다(4.12).
- `time.sleep`(`src/std/time.cy:400`)은 `in_fiber_()`(`time.zig:78`, 현재 fiber가 있고 `host_depth`가 같음)이면
  `after(d).await()`이고, 아니면 예전처럼 스레드를 막는다. `time.after(d) -> Future[void]`(`time.cy:420`)도 있다. 둘 다
  색이 없다. `retry`가 `time.sleep`을 부르므로 fiber 안의 재시도는 모듈을 고치지 않고도 동시성을 얻었다(실험 6.13).

2층은 scope 시한이다. `Scope.timeout(d)`(Trio `fail_after`, Kotlin `withTimeout`)와 `Scope.cancel_after(d)`(Trio
`move_on_after`)는 같은 heap에 `kind = .scope` 항목을 넣는다(`setDeadline`, `fiber_wait.zig:394`). 만료되면
`deadlineDue`(`fiber_wait.zig:327`)가 `ScopeQueue.deadline_due`를 켜고 waiter를 깨운다. `Scope.run`은
`@scope_deadline_due`로 그것을 보고, `timeout`이면 `err = TimeoutError.TimedOut`, `cancel_after`면 `cancel_all`한다.

시한의 타입은 0.5.11에서 바뀌었다. 0.5.10에서는 core가 `time` 모듈을 볼 수 없어 `d %D`를 받고
`type.name(D) == 'Duration'`을 compile time에 확인했다. 이름만 보는 검사였다. 0.5.11부터는 `Duration`이 core의
타입이고(`core.cy:7407`) `timeout(d Duration)` · `cancel_after(d Duration)`이 그것을 직접 받는다(`set_deadline`,
`core.cy:7098`). `s.timeout(20)`은 호출 줄을 가리키는 'Expected argument `Duration`, found `int`, ...' 오류다(0.5.11
릴리스 노트).

취소는 fiber가 멈춘 자리에서만 일어난다. 다음은 시한에 끊기지 않는다.

- `suspend` 없이 계산만 하는 fiber
- 스레드를 막는 호출(파일, C 함수, 실행 중인 `os.Process`의 메서드)
- 그냥 `spawn`한 스레드의 일

이 장의 0.5.10 판은 여기에 "비동기 I/O 리액터가 없기 때문"이라고 적었다. `project_schedule.md`는 "가장 이른 마감까지
대기"가 리액터의 대기 자리이므로 나중에 fd 준비 대기를 같은 루프에 더할 수 있다고 적었다. 0.5.11이 그 자리에 소켓
`poll`을 넣었다(4.12). 그래서 fiber 안의 `net` 대기는 이제 취소 지점이고, scope의 시한이 소켓을 기다리는 fiber에도
걸린다. `s.spawn`의 스레드도 기다리는 자리에서 취소된다(4.11).

#### 예제로 보기: 계산이 timer와 시한을 늦추는 방식

80 ms 동안 멈추지 않는 fiber를 자는 fiber들과 함께 돌린다. 그리고 20 ms 시한을 두 가지 상황에 건다.

```cy
-- x07_starve.cy
use time

fn nap(name str, ms int, t0 Duration) -> !void:
    time.sleep(time.millis(ms))
    late := (time.monotonic() - t0).millis() >= 80
    print('  %{name}: woke, late=%{late}')

fn busy(t0 Duration) -> !void:
    while (time.monotonic() - t0).millis() < 80:
        pass
    print('  busy: done')

t0 := time.monotonic()
scope |s|:
    s.start(nap, {'n30', 30, t0})
    s.start(nap, {'n10', 10, t0})
    s.start(nap, {'n20', 20, t0})
    s.start(busy, {t0})

print('timeout 20 ms, only busy:')
t1 := time.monotonic()
scope |s|:
    s.timeout(time.millis(20))
    s.start(busy, {t1})
print('  no error')

print('timeout 20 ms, busy and a sleeper:')
t2 := time.monotonic()
try:
    scope |s|:
        s.timeout(time.millis(20))
        s.start(nap, {'n10', 10, t2})
        s.start(nap, {'n200', 200, t2})
        s.start(busy, {t2})
else |err|:
    print('  %{err}')
```

```
  busy: done
  n10: woke, late=true
  n20: woke, late=true
  n30: woke, late=true
timeout 20 ms, only busy:
  busy: done
  no error
timeout 20 ms, busy and a sleeper:
  busy: done
  error.TimedOut
exit=0
```

첫 블록은 timer가 스스로 발화하지 않는다는 것을 보인다. `fireTimers`는 `Scope.run`이 바퀴를 돌 때 불리므로, `busy`가
스레드를 쥔 80 ms 동안 만료된 timer 셋은 heap에 그대로 있다. `busy`가 끝난 다음 바퀴에서 셋이 한꺼번에 발화한다. 마감이
이른 것부터 꺼내므로 시작 순서(30, 10, 20)와 무관하게 n10, n20, n30 순으로 깬다. `time.sleep(d)`의 계약은 "d 이상"이지
"d 뒤"가 아니다. 협력 스케줄링이 공유하는 성질이다. Go는 계산하는 goroutine을 선점하고 다른 P가 timer를 처리할 수 있어
이 꼴로는 막히지 않는다.

둘째 블록은 시한을 네 배 넘겼는데 오류가 없다. `run`은 `self.members() > 0`일 때만 시한을 보는데(`Scope.run`,
`core.cy:7130`), `busy`가 끝나며 멤버가 0이 됐기 때문이다. 시한은 걸린 시간에 대한 단언이 아니라 "아직 끝나지 않은 것을
취소하라"는 지시다. asyncio의 `timeout`도 `await` 없이 끝난 본문에는 오류를 내지 않는다(python3 3.13.18에서 확인).

셋째 블록에서는 남은 멤버가 있어 `error.TimedOut`이다. 여기서는 n10의 줄이 없는 것에 주의한다. n10의 마감 10 ms는 시한
20 ms보다 이르지만, 둘 다 `busy`가 끝난 뒤 같은 `fireTimers`(`@scope_deadline_due`가 부른 것)에서 발화한다. n10은 준비
큐에 들어갔으나 `run`은 큐에서 꺼내기 전에 시한을 먼저 본다. 그래서 n10은 돌지 못하고 취소된다. 늦게 본 시한은 그 전에
준비된 일보다 앞선다.

#### 호스트 대기 프로토콜

호스트 경계는 Lua의 `lua_resume`/`lua_yield`에 대응한다.

```text
eval ──► 루트가 호스트 Future를 기다림 ──► CL_AWAIT로 반환(스택 · 지역 · fiber · 연료 그대로)
           host: cl_vm_pending_future(s)로 무엇을 기다리는지 본다(태그로 요청 식별)
                 cl_future_complete(_error)로 완료
                 cl_vm_next_timer(vm) >= 0 이면 그 시각까지는 resume해야 자는 fiber가 이어 감
           host: cl_vm_resume ──► 같은 AWAIT(또는 CALL_HOST) 명령을 다시 실행
```

`cl_vm_resume`(`src/lib.zig:341`)은 `prepEval`을 부르지 않는다. `prepEval`은 fiber와 연료를 초기화하기 때문이다. 멈춘
동안 들어온 interrupt 요청은 지운다. 완료하지 않고 resume하면 다시 `CL_AWAIT`다.

`cl_vm_next_timer`(`lib.zig:453`)는 대기를 깨울 수 있는 것만 센다(`nextWakeNs`, `fiber_wait.zig:427`). fiber가 기다리는
Future의 timer, fiber가 남은 scope의 시한, fiber가 기다리는 소켓이 그것이다. 루트의 `Future.wait_any`가 timer를 기다리는
동안만 예외로, 스레드의 모든 timer를 센다(`nextTimerNs`). 이 규칙은 변수에만 쥔 `time.after(1h)`가 아무도 완료하지 않는
대기를 한 시간 붙잡던 문제를 막는다. fiber가 소켓을 기다리고 있으면 값은 100 ms 이하다. 소켓은 언제든 준비될 수 있기
때문이다. 루트의 plain `await`에서 멈춘 eval에는 -1이다. 그 대기는 fiber를 돌리지 않으므로 timer가 깨울 수 없다. 기다릴
것이 timer뿐인 eval은 `CL_AWAIT`로 나오지 않고 VM 안에서 잔다.

CLI도 이 프로토콜의 호스트다. `main.resumeAtTimers`(`src/main.zig:316`)는 `CL_AWAIT`인 동안 `cl_vm_next_timer`가 0
이상이면 그만큼 기다리고 resume한다. -1이면 'The evaluation was abandoned while it awaited a future.'로 끝낸다. 기다릴
때는 0.5.11부터 sleep이 아니라 `cl_vm_wait(vm, ns)`(`lib.zig:461`, `fiber_wait.hostWait` `fiber_wait.zig:486`)를 부른다.
스스로 완료할 future가 없는 호스트가 부르는 함수로, fiber의 소켓이 준비되거나 spawn 스레드가 진행하면 시간 전에
돌아온다.

실험 6.8의 첫 블록은 아무도 완료하지 않는 Future를 기다리는 fiber가 시한으로 `error.TimedOut`을 내는 경로다. 이것이
CLI에서 `CL_AWAIT` → `cl_vm_next_timer` → `cl_vm_resume` 루프를 실제로 돈 결과다. C
호스트(`examples/libcyber/host_await.c`)는 이 판에서 `adade453`의 `libcyber.a`에 링크해 돌렸다. macOS에서 승인, 거부,
재개 시나리오가 끝까지 돌고 'Live objects: 0'으로 끝난다(실행 확인).

spawn한 스레드나 호스트 함수 안(`host_depth != 0`)에서는 eval이 VM을 떠날 수 없다. 이런 곳에서 호스트만 완료할 수 있는
Future를 기다리면 panic이다. 문구는 'Cannot wait in a spawned thread for a future that the host or another context
completes.'(`canSuspendEval`, `src/vm.zig:1291`, 실험 6.10)와 'Cannot await across a host call.'이다. 다만 timer가
있으면 잔다(`sleepsForTimers`, `fiber_wait.zig:416`). 자던 fiber가 그 Future를 완료할 수 있기 때문이다.

### 4.9 `spawn f(args)`: 격리된 힙과 복사

`spawn`은 0.4.16부터 키워드다. 0.5.13부터는 메서드 이름과 `.` 뒤 이름으로도 쓸 수 있다(`s.spawn`). `spawn f(a, b)`는
`@spawn(f, {a, b})`(`core.cy:7263`)로 풀린다(`semaSpawnExpr`, `src/sema_call.zig:1387`). 첫 호출까지만 받으므로
`spawn fib(40).await()`는 `(spawn fib(40)).await()`다.

진입으로 쓸 수 있는 것은 다음과 같다.

- 함수 이름. 0.5.11부터 겹쳐 실린 이름은 인자 수로 고른다(`spawn http.get(url)`).
- 메서드. `spawn T.m(obj)`로 쓴다.
- 몸체 없는 `#[extern]` C 함수. 0.5.13부터 된다. 몸체 있는 extern은 컴파일 오류다(N-113).

클로저는 진입이 될 수 없고 'A closure cannot be the entry of `spawn`, because what it captures stays with this thread.
...' 오류다(0.5.0).

힙의 격리는 다음 규칙으로 이루어진다.

- 인자: 부르는 쪽 스레드에서 `@spawn`이 `@send(thread, ...)`로 새 스레드의 힙에 복사한다. 새 스레드는 작업이 큐에 들어간
  뒤에야 돌기 시작하므로 안전하다.
- 결과(0.4.18, `project_spawn_result_ownership.md`): worker는 부모 힙을 건드리지 않는다.
  `@thread_entry`(`core.cy:7307`)의 결과는 spawn된 스레드의 힙에 남고, `Future.await`가 `@receive`(`core.cy:6494`)로
  자기 스레드에서 `@send`해 가져온다(pull). 처음 구현에서는 worker가 부모 힙에 잠금 없이 할당해, Debug에서 10번 중 4번
  hash map 잠금 단언으로 abort했다.
- 보낼 수 있는 값: `@check_sendable`이 compile time에 거른다. 판정은 Rust의 `Send` 같은 marker trait이 아니라 "복사
  루틴이 존재하는가"를 보는 구조적 판정이다. 공유가 없으므로 `Sync`에 대응하는 것도 없다.
  - 참조 없는 값, `str`, payload를 보낼 수 있는 option, `@send`가 있는 구조체를 보낼 수 있다.
  - 0.5.9부터 slice `[]T`와 레코드를 보낼 수 있다. 레코드는 `@send` · `@deinit`이 없고 `NoCopy`가 아니며 필드가 모두
    보낼 수 있는 것이어야 한다.
  - 0.5.11부터 `Map[K, V]`를 보낼 수 있다. 키와 값을 받는 스레드의 힙에 복사하고, `NoCopy`라 인자는 move한다. 스스로
    선언하지 않고 필드 때문에 `NoCopy`인 레코드(`Map` 필드를 가진 `http.Response` 등)도 필드별로 보낸다.
  - `^T`는 이 장을 쓸 때 'Expected sendable: `^Node`. ...'였다(실험 6.10). 0.5.18 뒤(미릴리스)에 `Array` · `Heap`,
    박스 `^T`(받는 스레드의 새 객체, 한 전송 안의 공유는 지킨다), `^Dyn[T]`, 클로저(캡처의 복사본)를 보낼 수 있게 됐다.
    사용자 `@send`가 복사본을 밖에 두거나 보내는 스레드의 값을 섞으면 `spawn`이 panic한다(N-301,
    `docs/decisions/project_send_verify.md`).
- 동기 상태(`FutureSyncState`, `src/sync.zig:34`): spawn된 스레드를 누가 해제하는지를 상태 하나로 정한다.
  - 0(진행) → 2(완료) / 3(panic) / 4(interrupt) / 7(취소됨, scope 스레드만. 0.5.13)은 worker의 `cmpxchg`이고, 0 →
    6(버림)은 owner의 `cmpxchg`다. 5(받음)는 owner만 만든다.
  - 경쟁하는 전이는 이 둘뿐이다. 그래서 `cmpxchg` 하나로 해제 책임이 정확히 한 쪽에 간다. 2면 owner, 6이면 worker다.
  - 상태 구조체 자체의 lifetime은 별도의 `refs`(처음 2)가 정하고, "나중에 끝나는 쪽"이 해제한다. scope 스레드는 use가 더
    있다(scope가 하나, 자식 scope 스레드마다 하나. 4.11).
- panic 전달(0.4.4): 실패한 스레드의 메시지를 공유 상태에 복사해 두고 기다리는 쪽이 'Spawned thread panicked:
  <메시지>'를 만든다. 중첩이면 접두사가 겹친다(실험 6.10).
- worker pool: 크기는 `CPU 수 - 1`, 최소 2다(`vm.zig:173`).
  - 0.5.9부터 기다리는 worker는 CPU 몫에서 빠진다. `net` · `http` · `time.sleep`과
    `c.blocking_begin()`/`blocking_end()`로 감싼 FFI에서 기다리는 worker가 그렇다. 큐에 작업이 남으면 worker를 더
    띄운다(`enterBlocking`, `worker.zig:467`; 상한 `MaxBlockedWorkers = 256`, `worker.zig:60`). Go가 시스템 콜 중인
    goroutine의 P를 다른 M에 넘기는 것과 같은 동기다.
  - 10코어 기계에서 100 ms씩 자는 spawn 스레드 8/64/256개가 모두 약 110 ms, 600개가 약 320 ms였다(실험 6.12). 9 + 256 =
    265개씩 세 묶음이라는 계산과 맞는다.
- 기다리는 루트는 큐의 작업을 직접 돌린다(`Pool.run_queued_task`, `worker.zig:249`). pool이 꽉 찬 상태에서 각 worker가
  자식을 기다리는 교착을 막고, worker가 0개인 환경에서도 진행하게 한다(0.4.4). 0.5.14 뒤에 이 규칙이 바뀌었다. 이제
  기다리는 그 작업만 직접 돌리고, 나머지는 CPU 자리를 내주고 worker에게 맡긴다(N-178, `Pool.beginWait`).
- 취소와 멈춤: 그냥 `spawn`한 스레드는 스크립트에서 취소되지 않는다. 취소할 수 있는 것은 `scope` 블록의 `s.spawn`
  스레드다(4.11).
  - 버린 Future의 작업도 끝까지 돈다. 타이밍에 따라 fire-and-forget이 돌기도 하고 안 돌기도 하는 것이 더 나쁘다는
    결정이다.
  - 다만 프로그램이 끝나거나 호스트가 `cl_vm_interrupt`를 부르면 스레드는 멈춘다. 0.5.11부터 `net`의 소켓은 모두
    non-blocking이고 대기를 100 ms씩 끊어 그 멈춤을 본다(`project_net_stop_waits.md`). 전에는 `accept` · `read`에서
    기다리는 spawn 스레드가 프로그램 끝을 막았다.
- 전역 변수(0.5.11, `project_spawn_globals.md`): 전역 변수는 VM에 하나이고 힙은 스레드마다 따로다. 그래서 spawn 스레드는
  힙 값을 담은 전역 변수를 쓸 수 없다.
  - 0.5.10까지 `@check_sendable`은 인자와 결과만 보았고 진입 함수가 전역 변수를 쓰는지는 보지 않았다. spawn 스레드가
    관리 타입 전역 변수에 쓴 값은 그 스레드의 힙에 있어, 스레드가 끝나면 전역 변수가 dangling이었다(10장 O-1, F-273).
    main과 같은 전역 컨테이너를 동시에 쓰면 data race였다(O-2).
  - 지금은 힙 값을 담은 전역 변수(`Type.isManaged()`)의 주소를 `const_64` 대신 `global_addr` 명령으로
    얻는다(`bc_emit.pushGlobalAddr`, `src/bc_emit.zig:426`). 그 명령은 스레드 id가 0(main)이 아니면
    panic한다(`GLOBAL_ADDR`, `src/vm.c:2029`). 문구는 'A spawned thread cannot use the global `names`. A global that
    holds heap values belongs to the main thread. Pass the value as an argument of `spawn`, and send the result back
    through the future.'다.
  - 읽기도 쓰기도 같다. 값 복사가 refcount를 잠금 없이 바꾸므로 읽기만으로도 경쟁이다.
  - 힙 값이 없는 전역 변수(`int`, 숫자 구조체)는 전처럼 공유한다. 경쟁은 있지만 VM 메모리를 깨지 않는다.
  - Rust와 Swift 6은 이런 접근을 정적으로 검사한다. Rust의 `static`은 `Sync`여야 하고 `static mut`은 `unsafe`이며, Swift
    6은 전역 가변 변수를 global actor로 격리한다. Cyber가 실행 시간 검사를 고른 이유는 함수 값과 trait 호출 너머의 전역
    변수 접근을 호출 그래프로 따라갈 수 없어서다. 대가는 관리 타입 전역 변수에 접근할 때마다 비교 하나이고, panic은
    스레드가 그 줄에 닿아야 난다.
  - 실험 6.15가 O-1 · O-2의 0.5.13 판정이다.
- 프로그램 끝의 순환 panic과 살아 있는 스레드(N-124): 0.5.13에서는 열려 있다. 프로그램 끝에 `^T` 순환이 남으면
  `VM.checkCycles`(`src/vm.zig:709`)가 spawn 스레드를 멈추지 않은 채 힙을 쓸고 자원 정리를 부른다. 이때 버린 future의
  스레드가 아직 `os.Process`를 기다리고 있으면 호스트가 abort한다(실험 6.15의 둘째 예제, 종료 134). 0.5.13 뒤
  `f3dd45bc`가 먼저 `stopSpawnedThreads`를 부르게 해 닫았다.

#### 예제로 보기: 복사로 건너는 값, 공유로 건너는 값

slice를 가진 레코드를 스레드에 보내 양쪽에서 고치고, 같은 일을 fiber와 `^T`로 한 번 더 한다.

```cy
-- x07_spawn_copy.cy
type Job:
    name  str
    parts []int

fn edit(job Job) -> Job:
    job.parts[0] = 100
    job.parts << 4
    job.name += '!'
    return job

fn edit_shared(job ^Job):
    job.parts[0] = 100
    job.name += '!'

job := Job{name: 'a', parts: {1, 2, 3}}
fut := spawn edit(job)
job.parts[1] = -1                    -- 보낸 뒤의 변경은 스레드에 보이지 않는다
got := fut.await()
print('mine   %{job.name} %{job.parts}')
print('theirs %{got.name} %{got.parts}')

got.parts[2] = 7                     -- 받은 뒤에는 내 힙의 보통 슬라이스다
print('again  %{fut.await().parts}')

box := ^Job{name: 'b', parts: {1, 2, 3}}
f := fiber edit_shared(box)          -- fiber는 같은 힙: 공유한다
_ = f.resume()
print('fiber  %{box.name} %{box.parts}')
```

```
mine   a {1, -1, 3}
theirs a! {100, 2, 3, 4}
again  {100, 2, 7, 4}
fiber  b! {100, 2, 3}
exit=0
```

| 시점 | 부모 힙의 `job.parts` | 스레드 힙의 `job.parts` | 부모 힙의 결과 |
| --- | --- | --- | --- |
| `spawn` 호출 | {1, 2, 3} | {1, 2, 3}(부모 스레드가 `@send`로 복사) | |
| `job.parts[1] = -1` | {1, -1, 3} | 그대로 | |
| `edit` 실행 | 그대로 | {100, 2, 3, 4} | |
| 첫 `await` | | `@receive`가 읽고 스레드를 해제 | {100, 2, 3, 4} |
| `got.parts[2] = 7` | {1, -1, 3} | (없음) | {100, 2, 7, 4} |

`spawn` 뒤의 변경이 스레드에 보이지 않는 것은 타이밍의 우연이 아니다. 인자 복사는 `@spawn` 안에서 스레드를 시작하기 전에
끝난다.

격리가 두 경계에서만 일어난다는 것도 보인다. 결과는 첫 `await`에서 한 번 복사돼 `FutureValue.data`에 남는다. 그 뒤로는
보통의 slice라 `got`과 future가 같은 버퍼를 가리킨다. 그래서 두 번째 `await`가 7이 든 목록을 준다.

같은 `edit`을 Go의 goroutine으로 돌리면(go 1.27.5에서 실행, `Job`을 값으로 넘김) 부모의 목록도 `[100 2 3]`이 된다.
구조체는 복사돼도 slice 헤더가 가리키는 배열은 공유되기 때문이다. 채널로 동기화하지 않으면 그대로 data race다.

Cyber는 같은 스레드 안에서는 Go와 같은 공유 의미를 두고(마지막 줄의 fiber) 스레드 경계에서만 깊은 복사를 한다. 대가는
목록 크기에 비례하는 복사를 왕복으로 두 번 한다는 것이다.

### 4.10 `retry` 모듈

`retry`(`src/std/retry.cy`, 0.5.10)는 정책을 값 필드를 가진 struct `Policy`와 체이닝 메서드(`spaced` · `exponential` ·
`fixed`, `times` · `up_to` · `cap` · `jitter`)로 둔다. effect.ts `Schedule`의 `union` · `intersect` · `andThen` 같은
합성 대수는 쓰지 않는다. 지터의 목적은 Brooker("Exponential Backoff And Jitter", AWS Architecture Blog, 2015)가 정리한
"실패한 클라이언트가 함께 재시도하지 않게"이고, `retry`의 지터는 그것의 대칭 ±f 판이다. 언어 설계에서 흥미로운 점은
시그니처다.

```cy
-- src/std/retry.cy:185, 199, 216
fn run(policy Policy, op &OpaqueFunc[fn() -> %E!%T]) -> E!T
fn run_if(policy Policy, op &OpaqueFunc[fn() -> %E!%T], when &OpaqueFunc[fn(E) -> bool]) -> E!T
fn repeat(policy Policy, op &OpaqueFunc[fn() -> %E!void]) -> E!void
```

처음 구현은 `fn() -> !%T`를 받았다. 그래서 닫힌 오류 집합이 열린 `!T`로 넓어졌고, `run_if`의 `err == error.TimedOt`
오타를 잡지 못했다. 이것을 라이브러리에서 우회하지 않고 언어에 `%E!%T`(오류 집합의 infer 파라미터)를 열어 고쳤다(02장 ·
`project_error_sets.md`). 이제 실험 6.13에서 `.TimedOt`가 '`.TimedOt` is not in the error set `NetError`. Did you mean
`.TimedOut`?'으로 잡힌다. `when`이 `op` 뒤에 오는 것도 lambda 매개변수 타입을 앞 인자에서 정하기 때문이다.

대기는 `time.sleep`이므로 fiber 안에서는 그 fiber만 잔다. 취소가 오류 값이 아니라 프레임 unwind이므로 `!else`가 취소를
삼킬 수 없다.

#### 예제로 보기: 시한 안의 재시도

바로 실패하는 연산과 영영 끝나지 않는 연산을 돌린다. 정책은 40 ms 간격으로 아홉 번까지 재시도하는 것이고, 시한은 100
ms다. `retry.run`의 오류는 `!else`가 받는다.

```cy
-- x07_retry_cancel.cy
use retry
use time

fn flaky(log ^ArrayStore[str]) -> !int:
    log << 'try %{log.len() + 1}'
    return error.Down

fn hang(log ^ArrayStore[str], never Future[int]) -> !int:
    log << 'try %{log.len() + 1}'
    return never.await()

fn job(op Func[fn() -> !int], log ^ArrayStore[str]) -> !void:
    v := retry.run(retry.spaced(time.millis(40)).times(9), |_| op()) !else |err|:
        log << 'gave up: %{err}'
        return
    log << 'ok %{v}'

fn run(name str, op Func[fn() -> !int], log ^ArrayStore[str]):
    try:
        scope |s|:
            s.timeout(time.millis(100))
            s.start(job, {op, log})
    else |err|:
        log << 'scope: %{err}'
    for log |l|:
        print('%{name}: %{l}')

a := ^ArrayStore[str]{}
run('flaky', |_| flaky(a), a)
b := ^ArrayStore[str]{}
never := FutureResolver.new(int)
run('hang', |_| hang(b, never.future()), b)
```

```
flaky: try 1
flaky: try 2
flaky: try 3
flaky: scope: error.TimedOut
hang: try 1
hang: scope: error.TimedOut
exit=0
```

| 시각(약) | flaky | hang |
| --- | --- | --- |
| 0 ms | try 1 실패, `time.sleep(40 ms)` | try 1, `await`에서 멈춤 |
| 40 ms | try 2 실패, 다시 잠 | 멈춤 |
| 80 ms | try 3 실패, 120 ms까지 잠 | 멈춤 |
| 100 ms | `sleep` 안의 `await`에서 취소 | `never.await()`에서 취소 |

'gave up' 줄이 어느 쪽에도 없다. 시한은 `op`의 실패로 보이지 않고, 재시도 횟수를 쓰지 않으며, `!else`에도 닿지 않는다.
fiber가 `op` 안에 있든 재시도 사이의 잠에 있든 `retry.run`의 프레임은 패드로 풀리고, `error.TimedOut`은 fiber 밖의
`scope`가 만든다. `retry` 모듈에는 취소를 다루는 코드가 없다.

연산 하나의 시한을 재시도하고 싶다면 층을 바꿔 `op` 안에 `scope`와 `s.timeout`을 둔다. 그러면 `TimedOut`이 `op`의 보통
오류가 되어 정책이 센다. 어느 시한이 재시도 대상인지가 블록의 위치로 정해진다.

### 4.11 `s.spawn`: `scope`에 묶인 스레드와 협력 취소 (0.5.13)

`s.spawn(func, {args}) -> Future[T]`(`core.cy:7027`, `project_scope_spawn.md`)는 스레드를 `scope` 블록에 묶는다.
0.5.12까지 `scope` 블록은 fiber만 묶었다. 스레드를 블록에 넣으려면 스레드를 기다리는 fiber를 하나
감쌌는데(`out.* = spawn fib(n).await()`를 하는 함수를 `s.start`), 이 방법은 구조가 새어 나갔다. 감싼 fiber가 오류나
시한으로 취소되면 cancel pad가 `Future`를 버리고(상태 6) 스레드는 블록 밖에서 끝까지 돌았다. `s.spawn`이 이것을 닫는다.

3.5의 계보에서 보면 Rust `thread::scope`의 `s.spawn`, Swift `group.addTask`, Java `StructuredTaskScope.fork`와 같은
자리이고, 차이는 borrow와 취소에 있다.

| | Rust `thread::scope` | Swift task group | Java `StructuredTaskScope` | Cyber `s.spawn` |
| --- | --- | --- | --- | --- |
| 블록을 떠날 때 | 남은 스레드를 join | 남은 자식을 기다림(오류면 취소 뒤 기다림) | `join()` 필수 | 모든 출구에서 스레드가 끝날 때까지 기다림 |
| 취소 | 없음 | 협력(취소 지점, `Task.isCancelled`) | `Thread.interrupt`(협력) | 협력: 기다리는 자리에서 cancel pad |
| 부모 스택 borrow | 허용(존재 이유) | 없음(Sendable 캡처) | 없음 | 없음(인자 · 결과는 복사) |

(이 표의 다른 언어 칸은 `project_scope_spawn.md`의 요약을 옮긴 것이다. 그 문서는 Rust, Java, Trio 칸을 기억과 공개 문서
요약이라고 밝힌다. 이 장에서 원문으로 다시 확인하지 않았다.)

의미는 다음과 같다.

- 시작: fiber(`s.start`)는 합류 안에서만 돌지만, 스레드는 `s.spawn`을 호출할 때 시작해 본문과 병렬로 돈다. 인자는 그
  자리에서 평가해 보낸다.
- 엄격 합류: 블록을 떠나는 모든 길(본문 끝, `return` · `break` · `continue`, 본문의 `!` 실패, 멤버의 실패, 시한)에서
  블록은 `s.spawn`한 스레드가 모두 끝날 때까지 기다린다. 버린 future(`_ = s.spawn(log, {msg})`)의 스레드도 기다린다.
  scope가 멤버십을 future와 따로 쥐기 때문이다(`fiber_wait.ScopeQueue.threads`).
- 오류: 진입 함수가 `E!T`의 오류를 돌려주면 fiber의 오류처럼 scope를 실패시킨다. 나머지를 취소하고 블록을 `!`처럼
  떠난다. 블록의 오류 집합에는 `E`가 더해진다. 스레드의 panic은 합류 지점에서 부모를 'Spawned thread panicked: ...'로
  panic시킨다.
- 합류는 결과를 받지 않는다. 결과는 사용자가 `await`할 때만 부모 힙으로 온다. 합류가 받아 오면 `NoCopy` 결과가 옮겨져
  사용자의 `await`가 panic하기 때문이다. 오류 판정은 스레드 쪽에서 한다. 진입 래퍼가 `@thread_set_err`로 `error` 값(참조
  없는 값)을 공유 상태의 `err_set` · `err_val`에 적고, 합류는 그것만 읽는다.
- borrow 인자는 받지 않는다. Rust가 borrow checker의 `'scope` lifetime과 `Sync`로 허용한 것을 Cyber는 복사로 대신했다.
  오류는 그냥 `spawn`의 'Cannot borrow a value across threads. The parameter type is `&int`. Take the value
  instead.'다(`sema_call.checkThreadParam`, `src/sema_call.zig:1402`. 실험 6.14). `s.start`가 scope borrow를 허용하는
  것은 "빌려준 스택이 실행 중일 때 빌린 fiber는 멈춰 있다"는 전제(4.3의 스택 패치 논증) 위에 서 있다. 그래서 스택이
  옮겨질 때 fiber가 쥔 포인터를 고칠 수 있다. 스레드에서는 이 전제가 성립하지 않는다.
  - 스레드는 본문과 병렬로 돈다.
  - 부모 스택은 자라며 옮겨지고, 돌고 있는 스레드의 포인터는 고칠 수 없다.
  - 관리 값은 읽기만 해도 원자적이지 않은 refcount를 건드린다.

구현은 세 겹이다.

1. sema: `semaScopeSpawn`(`src/sema_stmt.zig:2273`)이 블록 이름의 `s.spawn`을 알아보고 진입의 오류 집합을 블록에
   더한다(`addScopeMember(thread=true)`). `deny_spawn`은 `Scope.spawn`도 막는다.
2. 공유 상태(`sync.FutureSyncState`, `src/sync.zig:34`): scope 스레드의 끝, 오류, 취소를 다음 필드로 주고받는다.
   - `ended`는 producer가 모든 끝 경로에서 use를 놓기 전에 1로 적는다.
   - `outcome`은 0 반환, 3 panic, 4 정지, 7 취소다. future를 버려 `state`가 6이어도 적힌다.
   - 그 밖에 `scoped`, `err_set` · `err_val`, `cancel` · `cancelled`, `parent`가 있다.
   - scope는 세 번째 use를 쥔다. 스레드를 시작하기 전에 `@scope_add_thread`가 더한다.
   - `Scope.run`은 바퀴마다 `@scope_threads_poll`로 끝난 스레드를 걷는다. 깨우기는 `pollShared`가 맡는다.
     `pollScopeThreads`(`src/fiber_wait.zig:373`)로 끝난 스레드가 있는 큐에 `threads_ended`를 세워 시한처럼 waiter를
     깨운다.
3. 취소(2단계): 새 unwind 기계가 없다는 것이 설계의 요점이다. 스레드 쪽 진입 `@scope_thread_entry`(`core.cy:7319`)가 그
   스레드 위에 `Scope`를 하나 만들고, 진입 호출을 그 scope의 fiber(`@scope_thread_body`)로 돌린다. 취소는 이 안쪽
   scope를 거쳐 다음과 같이 일어난다.
   - 소유 scope의 `cancel_all`은 fiber를 취소하기 전에 `@scope_cancel_threads`로 끝나지 않은 스레드의 `cancel`을 세우고,
     진행 알림(`notifyProgress`)으로 잠든 대기를 깨운다.
   - 스레드 쪽에서는 `@scope_link_cancel`이 그 상태를 안쪽 scope 큐에 달아 둔다(`ScopeQueue.cancel_src`).
     `@scope_deadline_due`가 요청을 `cancel_after`의 마감처럼 한 번 돌려준다.
   - 안쪽 `Scope.run`의 기존 `cancel_all`이 진입 fiber를 cancel pad로 푼다. 그래서 스레드 안의 `await` · `time.sleep` ·
     소켓 대기 · 중첩 `scope`가 모두 취소 지점이 되고 값의 `@deinit`이 돈다(4.6의 의미론 그대로).
   - 진입 fiber가 결과 없이 끝나면 `@thread_cancelled`가 상태 7로 적는다. 그 future의 `await`는 'The spawned thread was
     cancelled.' panic이다(`vm.zAwait`).

   취소 전에 돌아온 스레드는 결과를 지킨다. 그냥 `spawn`은 이 경로를 타지 않는다. 취소할 주체가 없어 비용만 들기
   때문이다.

조상 취소 체인은 깊은 트리에 취소가 늦게 닿던 문제를 고친 것이다(N-122). 취소 요청이 직계 자식의 상태에만 쓰이면, 스레드
안의 scope가 다시 `s.spawn`한 깊은 트리에서 손자는 제 부모가 자기 `run`으로 돌아와 요청을 넘겨줄 때까지 계속 돈다. 예제
`tree_size.cy`의 리뷰에는 depth 12 이진 트리의 50 ms 시한이 전체 스캔과 같은 1.66 s였다는 기록이 있다.

지금은 자식 상태의 `parent`가 지금 스레드의 진입 상태를 가리키고, 기다리는 자리마다 조상 체인 중 하나라도 `cancel`이면
취소로 본다(`fiber_wait.cancelChainRequested`, `src/fiber_wait.zig:510`). Trio의 cancel scope, Kotlin의 부모 job
취소처럼 아래 전체가 한 번에 취소된다. 체인은 새 경쟁을 만든다. 자식이 부모보다 먼저 취소될 수 있는데, 이 경우는 4.4의
`zAwaitWaitsForCancel` 분기가 받는다.

돕기는 취소와 충돌한다. 4.9의 "기다리는 쪽이 큐의 작업을 직접 돌린다"(F-07의 교착 방지)에서 돕는 스레드는 꺼낸 작업을
끝까지 돌린다. 그래서 같은 scope의 잠든 스레드를 꺼내면 소유자는 그동안 다른 스레드의 오류를 보지 못하고 취소도 못 건다.

이 때문에 취소에 반응해야 하는 대기(`responsive`)는 worker가 그 작업을 가져갈 수 있는 동안 돕지 않는다(`helpQueue`,
`src/builtins/core.zig:3156`; `Pool.workersCanTake`, `src/worker.zig:239`). 이 스레드에 scope 스레드가 있거나 이
스레드가 scope 스레드인 경우가 그런 대기다. 기다리는 쪽이 worker면 `enterBlocking`으로 자리를 내준다. 풀이 더 자랄 수
없을 때만 다시 돕는다. 그때 취소는 늦어지지만 서로 영영 기다리지는 않는다. 교착 방지와 취소 응답성이라는 두 요구가
worker 수라는 자원으로 중재되는 자리다.

결정 문서와 `HANDOFF.md`가 적은 남은 한계는 다음과 같다.

- 기다리지 않고 계산만 하는 스레드와, 스레드를 막는 호출(`os` 명령, `http`, 파일, C 함수) 중인 스레드는 끝날 때까지
  돈다. fiber와 같은 한계다(실험 6.14 (5)).
- 취소 중의 `@deinit`이 그 전에 띄운 스레드를 `await`하면 panic이다('The spawned thread was cancelled.'). 의도된
  규칙이다. 정리에는 새 스레드를 띄운다.
- 수동 fiber를 대기 없이 `resume`만으로 돌리면, 그 안의 scope는 취소 뒤에도 블록 뒤 코드가 돈다. `Fiber.wait_ready`를
  쓰는 루프는 취소된다.
- 소켓만 기다리는 스레드는 진행 알림으로 깨지 않아 취소가 최대 100 ms 늦다.

### 4.12 fiber 안의 I/O: 소켓 `poll`과 worker 넘김 (0.5.11)

이 장의 0.5.10 판에서 4.8은 "비동기 I/O 리액터가 없다"로 끝났다. 그때는 `scope` 안 fiber가 `net.accept`를 부르면 스레드
전체가 멈췄다. 그래서 같은 스레드의 클라이언트 fiber를 기다리는 서버 fiber는 영영 돌아오지 않았다(실험 6.16의 예제가
0.5.10 바이너리에서 멈춘다). 0.5.11이 정한 모델은 다섯 규칙이다(`project_io_blocking_model.md`).

1. 일 하나에 동기 꼴 함수 하나를 둔다. `async` 짝도 콜백도 없다.
2. 동시성은 부르는 쪽이 고른다(`spawn`, `scope` · `fiber`, `Future`).
3. 기다림은 한 길로 가되 맥락에 따라 다르게 동작한다.
4. 멈출 수 없는 호출은 fiber 안에서 worker로 넘긴다.
5. 이름 규칙을 둔다(`try_` 접두사, `Duration` 시간 제한).

3.3의 지도에서 보면 Go가 netpoller로 goroutine만 재우는 것과 같은 자리에 선 것이다. 다만 M:N 스케줄러 없이 스레드별
`poll`로 한다.

소켓은 규칙 3을 따른다.

- `net`의 소켓은 모두 non-blocking이다. `net.cy`의 대기 길목은 fiber 안이면
  `time._await_socket(fd, events, end)`(`src/std/time.cy:472`)로 간다. 이 함수는 `Future(void)`를 core
  `@fd_wait`(`src/builtins/core.zig:1941`)로 스레드의 `fd_waits`(future → fd, events. `fiber_wait.FdWait`,
  `src/fiber_wait.zig:55`)에 걸고 `await`한다. 그래서 소켓 대기는 4.4의 왼쪽 가지(대기 표 등록, `FIBER_SWITCH_OUT`)
  그대로이고, 취소, 시한, `set_timeout`이 timer와 같은 경로로 걸린다.
- 소켓 future는 timer처럼 스레드가 스스로 완료한다(`isTimer`가 둘 다 센다, `fiber_wait.zig:129`). 호스트에 넘기지
  않는다.
- 자는 자리(`waitTimer`, `waitProgress`)에서는 sleep이나 futex 대신 `poll`(Windows는 `WSAPoll`)을 한다(`pollFds`,
  `fiber_wait.zig:219`). 돌 fiber가 있는 스레드는 `fireTimers`에서 1 ms마다 `poll(0)`으로 본다(`fd_look_ns`,
  `fiber_wait.zig:77`). 계산하는 fiber가 소켓 fiber를 굶기지 않게 하려는 것이다.
- fiber가 spawn 스레드의 future를 기다리고 있으면(`shared_waits`), 그 스레드가 끝날 때 `poll`을 바로 깨운다. POSIX는
  스레드마다 wake pipe를 두고 `notifyProgress`가 거기에 쓴다(`wakePollers`, `fiber_wait.zig:163`). Windows는 pipe를
  `WSAPoll`할 수 없어 그동안 poll을 1 ms로 끊는다. 그런 future가 없으면 pipe를 달지 않는다. 4.11의 마지막 한계가 여기서
  나온다.
- 한 fiber가 소켓을 닫으면 그 소켓을 기다리던 fiber는 오류로 깬다(`@fd_wake`, `wakeFd` `fiber_wait.zig:140`).
- 호스트 쪽 짝이 4.8의 `cl_vm_wait`다.

결정 문서가 적은 한계는 셋이다.

- `poll` 배열을 대기마다 새로 만들어 O(n)이다. 연결 1만 개에는 kqueue · epoll이 필요하다(`project_c10k_server_todo.md`,
  미착수).
- 다른 스레드가 같은 fd를 닫으면 이 스레드의 대기를 깨우지 못한다. 다음 poll의 `POLLNVAL`로 깬다.
- `scope` 본문의 fiber는 본문이 끝난 뒤 돌므로 연결마다 fiber를 더하는 서버 꼴은 아직 쓸 수 없다. 같은 listener에서
  `accept`하는 fiber N개로 쓴다.

멈출 수 없는 호출은 규칙 4를 따른다. `poll`할 수 없는 호출은 fiber 안이면 `(spawn f(args)).await()`로 worker에서 돌리고
그 fiber만 결과를 기다린다. `http` 요청, `os.cmd(...)`의 `run` · `read` · `run_status`, `net`의 이름
찾기(`getaddrinfo`)가 그렇다. Go의 `entersyscall`, tokio의 `spawn_blocking`과 같은 장치다. 넘긴 일은 fiber가 취소돼도
끝까지 돌고, 시간 제한이 그 끝을 정한다.

fiber 안에서도 worker로 넘기지 않는 경우가 있다.

- 취소된 fiber의 `@deinit` 안에서는 `@in_fiber`가 false를 주어 스레드로 끝까지 기다린다. 정리가 잘리지 않게 하려는
  것이다.
- POSIX의 stdin 읽기는 `@await_fd(0, POLLIN)`으로 기다린 뒤 읽는다. worker가 읽은 줄을 취소된 fiber가 잃지 않게 하려는
  것이다.
- 실행 중인 `os.Process`의 메서드, 파일, `os.read_password`, C 함수는 fiber 안에서도 스레드째 기다린다.
- `s.spawn` 스레드의 진입 fiber에서는 `@offload_blocking()`이 거짓이라 `os.cmd` · `http`가 그 스레드에서 돈다. 넘기면
  스레드가 취소된 뒤에도 그 일이 scope 밖에서 돈다.

이 모델이 2장의 "색" 질문에 주는 답은 4.4와 같다. `net.connect`의 시그니처는 루트, fiber, spawn 스레드 어디서 부르든
같고, 어느 실행 단위가 멈추는지는 런타임 맥락이 정한다. 대가도 같다. 그 차이가 타입에 보이지 않는다. 또 넘김 경로의
`spawn` 인스턴스가 fiber를 쓰지 않는 스크립트에도 컴파일되어 시작 비용이 약 0.6 ms 는다(결정 문서의 측정, 다시 재지
않았다).

## 5. 소스 읽기 지도

| 주제 | 위치 (adade453) |
| --- | --- |
| generator 시그니처 변환 · borrow 매개변수 거부 | `src/sema_resolve.zig:928` `resolveGeneratorSig` |
| generator 프롤로그(`ret_gen`) | `src/sema_local.zig:98` `semaGeneratorPrologue` |
| `yield`를 건너는 borrow checking | `src/sema_stmt.zig:59` `checkNoBorrowAcrossYield` |
| `ret_gen` 생성과 프레임 끝 되채움 | `src/mir_lower.zig:385`(`return_gen` 종결자), `src/mir_bc.zig:2093`, `src/bc_emit.zig:1132~1136`(`endFunc`) |
| generator 명령 | `src/vm.c:1460` `RET_GEN`, `1478` `RET_Y`, `1500` `GEN_NEXT`, `1532` `GEN_END` |
| generator 힙 프레임 | `src/thread.zig:17` `ret_generator` |
| `Generator` · `take` · `collect` | `src/builtins/core.cy:6755`, `6804`, `6814` |
| fiber 상태 구조체 | `src/vm.h:451` `Fiber`, `433` `Generator` |
| fiber 명령 | `src/vm.c:370` `FIBER_SWITCH_OUT`, `1568` `FIBER_RESUME`, `1609` `SUSPEND`, `1626` `FIBER_END`, `367` `fiber_end_code` |
| fiber 생성 · 스택 크기 · 성장 | `src/thread.zig:42` `InitFiberStackLen`, `588` `newFiber`, `1499` `growStackPrecise`, `1475` `patchFiberPtrs` |
| fiber 진입식 검사 | `src/sema_call.zig:1234` `semaFiberExpr`, `1387` `semaSpawnExpr`, `1402` `checkThreadParam` |
| `Fiber` API | `src/builtins/core.cy:6852~6960` |
| `AWAIT` · `wait_any`의 탈출 | `src/vm.c:1633` `AWAIT`, `998` `CALL_HOST`(`1024` `RET_AWAIT`, `1029` `RET_FIBER_AWAIT`) |
| 루트 대기 | `src/vm.zig:1356` `zAwait`, `1343` `zAwaitWaitsForCancel`, `1285` `evalCanLeave`, `1291` `canSuspendEval` |
| scope 블록 낮추기 | `src/sema_stmt.zig:2002` `sema_scope_stmt`, `2336` `semaScopeExitJoin`, `2385` `semaScopeStart`, `2273` `semaScopeSpawn`, `2247` `addScopeMember`, `2225` `noteScopeTimeout` |
| `Scope.start`의 borrow 거부 | `src/sema_hint.zig:431` `checkScopeStartCall` |
| `Scope` 런타임 | `src/builtins/core.cy:6972~7240`(`start` `7012`, `spawn` `7027`, `run` `7130`, `@scope_entry` `7228`) |
| scope 스레드 | `src/builtins/core.cy:7319` `@scope_thread_entry`; `src/builtins/core.zig:2945` `scope_add_thread`, `2969` `scope_threads_poll`, `3008` `scope_cancel_threads`, `3025` `scope_link_cancel`, `3156` `helpQueue`; `src/fiber_wait.zig:373` `pollScopeThreads`, `510` `cancelChainRequested`; `src/sync.zig:34` |
| cancel pad(sema) | `src/sema_call.zig:762` `isCancelKeepFunc`, `867` `semaCancelHoist`, `884` `semaCancelPad` |
| cancel pad(MIR) | `src/mir.zig:288` `Cancel`; `src/mir_lower.zig:1779` `lowerCancel`, `1841` `findCancelPad`, `1852` `callCancelKind`; `src/mir_bc.zig:636~644`(`cancel_table`) |
| 취소 unwind | `src/thread.zig:269` `get_unwind_target`, `655` `unwindFiber`; `core.cy:6872` `fiber_cancel` |
| 대기 표 · 준비 큐 · timer | `src/fiber_wait.zig`(`register` `702`, `wakeFuture` `756`, `wakeFiber` `769`, `pollShared` `790`, `park` `808`, `fireTimers` `295`, `nextWakeNs` `427`, `waitTimer` `458`) |
| 소켓 대기(fiber) | `src/fiber_wait.zig:55` `FdWait`, `134` `addFdWait`, `140` `wakeFd`, `163` `wakePollers`, `219` `pollFds`, `486` `hostWait`; `src/builtins/core.zig:1941` `fd_wait`, `1906` `offload_blocking`; `src/std/time.cy:472` `_await_socket` |
| 대기 builtin | `src/builtins/core.zig:1968` `await_any`, `2670` `fibers_wait`, `3062` `scope_wait`, `2893` `scope_park` |
| `time.sleep` · `time.after` · `await_timeout` | `src/std/time.cy:400`, `420`, `434`; `src/std/time.zig:56` `sleepNs`, `78` `inFiber` |
| `retry` | `src/std/retry.cy:185~224` |
| spawn | `src/builtins/core.cy:7263` `@spawn`, `7285` `@check_sendable`, `6475` `Future.await`, `6494` `@receive`; `src/sync.zig:34`; `src/worker.zig:60`, `249`, `467` |
| spawn과 전역 | `src/bc_emit.zig:426` `pushGlobalAddr`; `src/vm.c:2029` `GLOBAL_ADDR`; `src/vm.zig:1586` `zPanicGlobalOffMain` |
| 호스트 대기 C API | `src/lib.zig:341` `cl_vm_resume`, `453` `cl_vm_next_timer`, `461` `cl_vm_wait`; `src/include/cyber.h:469~565`; `src/main.zig:316` `resumeAtTimers` |
| 결정 문서 | `docs/specs/2026-11-03-generator-and-fiber-coexistence.md`, `docs/decisions/project_coroutines.md` · `project_schedule.md` · `project_spawn_nested_await.md` · `project_spawn_result_ownership.md` · `project_generator_take.md` · `project_generator_borrow_params.md` · `project_scope_spawn.md` · `project_spawn_globals.md` · `project_io_blocking_model.md` · `project_net_stop_waits.md` · `project_future_timeout.md` |

## 6. 실험

모든 예제는 0.5.13(`adade453`)의 macOS 바이너리로 다시 돌렸다. 6.1 ~ 6.13의 기능 예제는 0.5.10 바이너리의 출력과도
비교했고, 달라진 것은 trace의 core 줄 번호뿐이다.

같은 커밋의 Linux musl 바이너리로도 돌려 diff로 견주었다. 다음 둘을 빼면 출력이 같았다.

- 표준 출력과 표준 오류가 섞이는 순서가 다르다(6.4의 `f3_root_abandon`).
- 6.16은 musl 빌드에서 돌지 않는다. 이 빌드는 FFI가 꺼져 있어 `net`의 이름 찾기가 'Calling an extern function requires
  FFI, which this build disables (-Dffi=false).' panic이다. 10장 S-2와 같은 플랫폼 차이다.

아래에는 macOS 출력을 싣고 다른 점만 따로 적는다. 6.14 ~ 6.18은 이 판에서 더한 실험이다.

시간은 10코어 Apple Silicon 한 대에서 쟀다. macOS는 직접, Linux는 같은 기계의 Docker(aarch64 Linux VM) 안에서 쟀다.
ReleaseSafe 빌드라 릴리스 노트의 ReleaseFast 수치와 직접 비교할 수 없다.

4절의 '예제로 보기'(`x07_*.cy`)는 같은 커밋의 Linux x86_64(glibc) 배포 바이너리로 돌렸다. 0.5.14에서는 trace의 core 줄
번호만 다르고(`Generator.next` 6783 → 6807, `Future.await` 6476 → 6500) 나머지 출력은 같다.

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

0.4.2에서는 같은 세 시나리오의 결과가 합 882, `10 <쓰레기> <쓰레기>`, segfault였다(옛 07장 2.4). 지금은 셋 다 맞다.
`take`가 원본을 공유하므로 두 번째 `take(2)`는 3부터 이어 간다.

마지막 줄에서 보듯 세 번째 `yield` 뒤의 generator는 아직 `.suspended`다. 본문 끝에 닿는 다음 `next()`에서 `.done`이
된다.

다음은 borrow 규칙 두 개를 보는 예다. 컴파일이 실패하는 것이 요점이다.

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
CompileError: `x` is borrowed across a `yield`. A generator moves its variables while it waits, so a borrow of one cannot be used after `yield`. Borrow it again after the `yield`, or keep the value in a `^T`.

<ex>/g2_borrow_yield.cy:5:5:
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
CompileError: A `generator fn` cannot take the borrow type `&int` as a parameter. The generator outlives the call, so pass an owned value or a `^T` pointer instead.

<ex>/g3_borrow_param.cy:2:20:
generator fn watch(p &int) -> int:
                   ^~~~~~
```

두 파일 모두 종료 코드 1로 끝난다. 바이트코드(`cyber compile g4_bytecode.cy`)는 4.2에 실었다. 두 플랫폼의 덤프가 같았다.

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
core:6791:12 Generator.next:
    return @gen_next(self.*)
           ^
<ex>/g5_panic_in_gen.cy:6:5 main:
for g() |v|:
    ^
```

0.4.2에서는 `unwindStack`의 `.gen` 분기가 반환 슬롯을 1개로 가정해 이 경우 호스트가 abort했다.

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

프레임마다 16칸 배열을 쥔 200단 재귀는 64칸 스택을 여러 번 키운다. 그 스택 위에서 멈췄다 재개해도 값(0부터 200까지의
합)이 맞다. 함수 `down`의 시그니처에는 멈춘다는 표시가 없다.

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

같은 `ask`가 루트에서 완료되지 않은 Future를 받으면 어떻게 되는가. CLI는 Future를 완료하는 호스트가 아니다.

```cy
-- f3_root_abandon.cy
r := FutureResolver.new(int)
f := r.future()
print('before')
print(f.await())
```

```text
before
panic: The evaluation was abandoned while it awaited a future.

core:6476:5 Future.await:
    @await_(as[&FutureValue[T]] self.inner)
    ^
<ex>/f3_root_abandon.cy:5:7 main:
print(f.await())
      ^
```

eval은 `CL_AWAIT`로 나왔다. `cl_vm_next_timer`가 -1이라 CLI의 `resumeAtTimers`는 재개하지 않았고, CLI는
`reportAbandonedAwait`(`src/main.zig:328`)로 eval을 버렸다.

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
    c := Conn{id: id}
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

(2)에서는 'session N done'이 찍히지 않고 'closed N'만 찍힌다. 사용자 코드는 멈춘 자리 뒤로 더 돌지 않고 `Conn.@deinit`만
돈다.

(3)에서 `return out.*`는 5다. 식이 합류 전에 계산됐다면 0이었다. 여기서 `s.start`가 borrow를 받는 까닭은 `out`이
매개변수, 곧 블록보다 먼저 선언된 값이기 때문이다.

다음 두 파일은 borrow 규칙에 걸려 컴파일되지 않는다.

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
CompileError: A fiber of the `scope` block cannot borrow `inner`, which is declared inside the block and is gone before the fibers are done. Declare it before the block.

<ex>/s3_scope_inner_borrow.cy:8:23:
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

<ex>/s4_fiber_borrow.cy:5:6:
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
    r := Res{id: n}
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
    r := Res{id: 9}

g := fiber normal()
print('normal:')
print(g.resume())
print(g.resume())

-- (3) 한 번도 resume하지 않은 fiber의 cancel
h := fiber inner(1)
print('cancel(never resumed): %{h.cancel()}')

-- (4) 제너레이터 본문 안에서 멈춘 fiber의 취소
generator fn gen() -> int:
    r := Res{id: 42}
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

(1)은 0.4.13의 규칙을 그대로 보여 준다. 각 `@deinit`은 `suspend`에서 다시 멈춘다. `fiber_cancel`은 그 자리를 다시
unwind하고, 'after suspend'가 찍히지 않은 채 다음 프레임으로 간다. 프레임 네 개에서 재unwind가 네 번 일어났지만,
`.unwound` 표지 덕분에 프레임 걷기는 매번 새로 멈춘 프레임까지만 간다.

(2)는 대조군이다. 같은 `@deinit`도 취소가 아닐 때는 끝까지 돈다.

(4)는 generator proc의 패드(`.yield{end: true}`)가 generator를 끝내고 소비자 `consume`의 패드로 돌아가는 경로다.

### 6.7 panic은 `@deinit`을 부르지 않는다

```cy
-- s2_panic_sweep.cy
type Res:
    id int

fn (&Res) @deinit():
    print('deinit %{self.id}')

fn hold(id int) -> !void:
    r := Res{id: id}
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
core:7235:13 @scope_entry[<FuncSig>]:
            @call(func, &args)!
            ^
core:7181:34 Scope.run:
        if @bitCast(FiberStatus, @fiber_resume(child)) == .done:
                                 ^
core:7072:5 Scope.join:
    self.run()
    ^
core:7127:12 @scope_join:
    return s.join()
           ^
<ex>/s2_panic_sweep.cy:18:5 run:
    scope |s|:
    ^
<ex>/s2_panic_sweep.cy:23:1 main:
run()!
^
```

'deinit 1'이 없다. 트레이스는 fiber 스택에서 `Fiber.prev_*`를 따라 resume 지점의 스택으로 넘어가며 이어
붙는다(`allocContextTrace`).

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
panic: The evaluation was abandoned while it awaited a future.

core:7173:17 Scope.run:
            if !@scope_wait(self.queue):
                ^
core:7072:5 Scope.join:
    self.run()
    ^
core:7127:12 @scope_join:
    return s.join()
           ^
<ex>/s5_timeout_hostwait.cy:16:1 main:
scope |s|:
^
```

첫 블록에서 `@scope_wait`이 기다릴 것은 호스트만 완료할 수 있는 Future와 scope 시한이다. 그래서 eval은 `CL_AWAIT`로
나오고, CLI는 `cl_vm_next_timer`(약 50 ms)만큼 자고 resume한다. 그러면 시한이 발화해 `error.TimedOut`이 된다.

둘째 블록은 시한이 없다. `cl_vm_next_timer`가 -1이므로 CLI가 eval을 버린다. 0.5.9까지는 첫 블록도 바로 '버려진
await'였다(`project_schedule.md` "2층 구현").

측정할 때 주의할 점이 있다. Docker로 실행할 때 처음에는 stdout과 stderr를 컨테이너 밖에서 따로 받아 줄 순서가
섞였다(`... >= 50 mspanic: ...`). 컨테이너 안에서 `2>&1`로 합치면 위와 같다. 바이너리가 달라서가 아니라 측정 방법 때문에
생긴 차이다.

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

fiber들은 시작 순서(100, 90, ...)가 아니라 마감 순서로 깨어난다. (5)의 tick 수는 sleep 10 ms에 루프 비용이 더해져 4다.
이 수는 타이밍에 달려 있어 다시 돌리면 5도 나온다(0.5.10과 0.5.13 두 바이너리 모두에서 4와 5를 보았다).

실제 ms는 `t2_timing.cy`로 세 번씩 쟀다. 코드는 두 가지다. 하나는 `t1`과 같은 `nap`이고, 다른 하나는 fiber N개가 각자
`FutureResolver`의 Future를 기다리고 드라이버 fiber가 한 바퀴에 하나씩 완료하는 시나리오다. 0.5.10 판의 스크립트는 남아
있지 않아 같은 시나리오로 다시 썼다.

| 시나리오 | 0.5.13 macOS | 0.5.10 macOS | 0.5.13 Linux(Docker) |
| --- | --- | --- | --- |
| fiber 5개 × `time.sleep(100 ms)` | 101~107 ms | 101 ms | 103 ms |
| fiber 2000개 × `time.sleep(50 ms)` | 860~1000 ms | 52 ms | 453 ms |
| 준비 큐, N=8000 | 5 ms | 6 ms | 6 ms |

둘째 줄이 이 판에서 찾은 회귀다(N-144). timer heap이나 준비 큐가 느려진 것이 아니라 fiber의 스택을 키우는 데 드는
비용이다. 6.18에서 따로 잰다.

같은 첫 시나리오가 0.5.9에서는 약 520 ms였다(`project_schedule.md`, ReleaseFast). 그 빌드로 직접 재지는 않았다.

pull 루프와도 대조했다(`t3_pull_vs_push.cy`). `scope` 없이, 바퀴마다 모든 fiber에 `status()`와 `waiting()`을 묻고 하나씩
완료하는 손 스케줄러다.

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

| N | 0.5.13 macOS | 0.5.10 macOS | 0.5.13 Linux |
| --- | --- | --- | --- |
| 1000 | 27 ms | 26 ms | 26 ms |
| 2000 | 109 ms | 107 ms | 105 ms |
| 4000 | 434 ms | 432 ms | 419 ms |

(0.5.10 판에 적힌 37/150/601 ms는 그때의 스크립트로 잰 값이다. 스크립트를 다시 써서 절대값은 다르지만 비율은 같다.)

N을 두 배로 하면 시간은 네 배가 된다. 0.4.22 전의 `Scope.run`이 치르던 N² 비용이 손 루프에는 그대로 남아 있다.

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
    return {x: sx / ps.len(), y: sy / ps.len()}

ps := []Point{{x: 0, y: 0}, {x: 4, y: 2}, {x: 8, y: 4}}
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

core:6476:5 Future.await:
    @await_(as[&FutureValue[T]] self.inner)
    ^
<ex>/p1_spawn.cy:48:7 main:
print(spawn mid(-1).await())
      ^
```

중첩된 `spawn ... .await()`는 0.4.2에서 Zig `@panic("TODO")`로 호스트를 abort시키던 경로다(F-07). 0.4.4에서
고쳤다(`56af553f`).

```cy
-- p3_sendable.cy
type Node:
    v int
fn get(n ^Node) -> int:
    return n.v
print(spawn get(^Node{v: 1}).await())
```

(2026-12-30부터 박스 `^T`도 보낸다. 아래는 그 전의 출력이다. `docs/decisions/project_box_send.md`)

```text
CompileError: Expected sendable: `^Node`. `spawn` copies its arguments and its result to the other thread, which takes values without references, `str`, and slices, options and structs of those. A `NoCopy` struct or one with `@deinit` needs a method `@send(dst Thread) -> Self`; a box `^T` cannot be sent yet.

core:7287:9:
        meta.error('Expected sendable: `' + type.name(T) + '`. `spawn` copies its arguments and its result to the ' +
        ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
While specializing `@check_sendable[^Node]` here:
core:7272:9:
        @check_sendable(param.type)
        ^~~~~~~~~~~~~~~~~~~~~~~~~~~
While specializing `@spawn[<FuncSig>]` here:
<ex>/p3_sendable.cy:6:7:
print(spawn get(^Node{v: 1}).await())
      ^~~~~~~~~~~~~~~~~~~~~~
```

오류 위치가 사용자 코드가 아니라 `core`의 템플릿 본문이다. 사용자 코드의 위치는 "While specializing" 사슬 끝에 있다. 이
검사를 sema가 진입식에서 하지 않고 `@spawn` 템플릿 안의 `meta.error`가 하기 때문이다. C++ 템플릿 오류와 같은 구조다.

```cy
-- p4_spawn_local_future.cy
fn wait_local() -> int:
    r := FutureResolver.new(int)
    return r.future().await()
print(spawn wait_local().await())
```

```text
panic: Spawned thread panicked: Cannot wait in a spawned thread for a future that the host or another context completes.

core:6476:5 Future.await:
    @await_(as[&FutureValue[T]] self.inner)
    ^
<ex>/p4_spawn_local_future.cy:5:7 main:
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

| 측정(두 번 실행) | 0.5.13 macOS | 0.5.10 macOS | 0.5.13 Linux |
| --- | --- | --- | --- |
| generator `next()` 100만 번, 지역 하나 | 44~45 ms | 25 ms | 44 ms |
| generator `next()` 100만 번, 32칸 배열 지역 | 82~83 ms | 57 ms | 95 ms |
| fiber `resume` + `suspend` 100만 번 | 19~20 ms | 21 ms | 20 ms |
| generator 10만 개 생성 + 한 번 재개 | 18 ms | 11 ms | 17 ms |
| fiber 10만 개 생성 + 한 번 재개 | 12 ms | 11 ms | 13 ms |

(스크립트는 같은 시나리오로 다시 썼다. 0.5.10 열은 그 스크립트를 `c2e4dbd0` 바이너리로 잰 것이다.)

generator의 재개 비용은 프레임 크기에 따라 늘고, fiber의 재개 비용은 일정하다. 다만 `wide`에는 인덱싱 비용이 섞여
있으므로 증가분 전부가 memcpy는 아니다. 0.5.10 판은 fiber 생성에 플랫폼 차이(약 1.7배)가 있다고 적었지만 이번 측정에서는
보이지 않았다.

0.5.13에서 generator `next()`가 약 20 ns 느려졌다. 두 버전의 바이트코드를 비교하면 원인이 보인다. 0.5.13은
`^Generator`의 `g.next()` 호출 자리마다 런타임 borrow 기록을 넣는다. 호출 앞에 `@borrow_push`, 뒤에 `@borrow_pop`이
붙고, 기록 값 `BorrowMark_`의 소멸도 더해진다. 0.5.10의 같은 자리에는 이것이 없다.

이것은 4.4 끝에 적은 런타임 exclusivity의 비용이다. generator 본문이 소비자가 쥔 자리를 바꿀 수 있으므로 기록이
필요하다. 그러므로 결함이 아니라 의도한 대가다. fiber `resume`의 비용은 그대로다.

0.5.10 판은 이 실험을 만들다 `[32]int{}`가 `[0]int`가 되는 결함을 찾았다(10장 O-16). 0.5.11에 컴파일 오류로 닫혔다(10절
끝).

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

| n | 0.5.13 macOS | 0.5.13 Linux |
| --- | --- | --- |
| 8 | 105 ms | 105 ms |
| 64 | 105~106 ms | 105 ms |
| 256 | 110 ms | 114 ms |
| 600 | 309~312 ms | 310 ms |

두 플랫폼 모두 `nproc`이 10이다. 곧 CPU worker 9개에 blocking 상한 256개가 더해진다. 그래서 600개는 세 묶음으로 나뉘어
돈다.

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

`p.delay(0)`은 'Expected a retry of 1 or more, found 0.' panic이다. 재시도 번호는 1부터이기 때문이다. 처음 쓴 예제가
0부터 돌다가 이 panic을 만났다.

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

<ex>/r2_retry_typo.cy:11:84:
w := retry.run_if(retry.spaced(time.millis(5)).times(2), |_| flaky(), |err| err == .TimedOt)!
                                                                                   ^~~~~~~~
```

fiber 안의 재시도는 시간이 서로 겹친다.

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

### 6.14 `s.spawn`: 합류, 오류, 취소 (0.5.13)

```cy
-- ss1_scope_spawn.cy
use time

fn fib(n int) -> int:
    if n < 2:
        return n
    return fib(n - 1) + fib(n - 2)

fn nap(ms int) -> int:
    time.sleep(time.millis(ms))
    return ms

fn ms_since(t0 time.Duration) -> int:
    return (time.monotonic() - t0).millis()

-- (1) 스레드는 본문과 함께 돌고, await가 결과를 받는다
fn sum() -> !int:
    res := 0
    scope |s|:
        a := s.spawn(fib, {20})
        b := s.spawn(fib, {21})
        res = a.await() + b.await()
    return res
print('sum=%{sum()!}')

-- (2) 버린 future도 블록이 기다린다. return 식은 합류 뒤에 계산된다
fn dropped() -> !int:
    t0 := time.monotonic()
    scope |s|:
        _ = s.spawn(nap, {60})
        return ms_since(t0)
    return -1
print('dropped: %{if (dropped()! >= 60) 'waited 60 ms' else 'left early'}')

-- (3) 스레드의 E!T 오류는 fiber 오류처럼 scope를 실패시키고, 형제 스레드는 기다리는 자리에서 취소된다
type JobError error:
    case Bad

type Res:
    id int

fn (&Res) @deinit():
    print('  closed %{self.id}')

fn bad(ms int) -> JobError!int:
    time.sleep(time.millis(ms))
    return error.Bad

fn slow(id int) -> int:
    r := Res{id: id}
    time.sleep(time.millis(5000))
    print('  never: slow %{id} woke')
    return id

fn group() -> !void:
    scope |s|:
        _ = s.spawn(slow, {1})
        _ = s.spawn(bad, {30})

t1 := time.monotonic()
try:
    group()!
else |err|:
    print('group: %{err}, %{if (ms_since(t1) < 2000) 'under 2 s' else '2 s or more'}')

-- (4) cancel_after로 취소된 스레드의 future를 블록 뒤에서 await
keep := ^ArrayStore[Future[int]]{}
scope |s|:
    s.cancel_after(time.millis(30))
    keep << s.spawn(slow, {2})
print('await after cancel:')
print(keep[0].await())
```

```text
sum=17711
dropped: waited 60 ms
  closed 1
group: error.Bad, under 2 s
  closed 2
await after cancel:
panic: The spawned thread was cancelled.

core:6476:5 Future.await:
    @await_(as[&FutureValue[T]] self.inner)
    ^
<ex>/ss1_scope_spawn.cy:72:7 main:
print(keep[0].await())
      ^
```

(3)에서 5초를 자던 `slow(1)`은 30 ms 뒤에 형제가 오류를 내자 취소됐다. 다른 스레드에 있는 그 지역 변수 `Res`의
`@deinit`이 돌아 'closed 1'이 찍혔다. 4.6의 cancel pad가 스레드 너머에서 그대로 쓰인 것이다. 'never: ...' 줄은 찍히지
않는다.

(4)에서는 future를 블록 밖에 두려고 리스트에 넣었다. 블록 안에서 선언한 이름은 블록 밖에서 쓸 수 없기 때문이다. 종료
코드는 1이다.

`s.spawn`에 borrow 인자를 주면 컴파일 오류다.

```cy
-- ss2_scope_spawn_borrow.cy
fn add(out &int, n int):
    out.* += n

fn f() -> !void:
    total := 0
    scope |s|:
        _ = s.spawn(add, {&total, 1})
```

```text
CompileError: Cannot borrow a value across threads. The parameter type is `&int`. Take the value instead.

<ex>/ss2_scope_spawn_borrow.cy:8:13:
        _ = s.spawn(add, {&total, 1})
            ^~~~~~~~~~~~~~~~~~~~~~~~~
```

같은 꼴의 `s.start(add, {&total, 1})`은 통과한다(6.5). 두 메서드의 차이는 4.11의 전제에서 온다. 부모 스택이 옮겨질 때
빌린 fiber는 멈춰 있어 포인터를 고칠 수 있지만, 스레드는 돌고 있을 수 있어 고칠 수 없다.

(5)는 한계와 조상 취소 체인을 본다.

```cy
-- ss3_scope_spawn_cancel.cy
use time

fn ms_since(t0 time.Duration) -> int:
    return (time.monotonic() - t0).millis()

-- 기다리지 않고 계산만 하는 스레드는 취소되지 않는다
fn spin(n int) -> int:
    x := 0
    for 0..n |i|:
        x = (x + i) % 1000003
    return x

-- 스레드 안의 scope가 다시 s.spawn: 깊이 d의 잎이 5초를 잔다
fn tree(d int) -> !int:
    if d == 0:
        time.sleep(time.millis(5000))
        return 1
    n := 0
    scope |s|:
        a := s.spawn(tree, {d - 1})
        b := s.spawn(tree, {d - 1})
        n = a.await()! + b.await()!
    return n

t0 := time.monotonic()
scope |s|:
    s.cancel_after(time.millis(30))
    _ = s.spawn(spin, {60000000})
el := ms_since(t0)
print('compute only: %{if (el > 100) 'ran to the end, past the 30 ms deadline' else 'cancelled'}')

t1 := time.monotonic()
try:
    scope |s|:
        s.timeout(time.millis(50))
        _ = s.spawn(tree, {5})
else |err|:
    print('tree depth 5 (32 leaves x 5 s): %{err}, %{if (ms_since(t1) < 1000) 'under 1 s' else '1 s or more'}')
```

```text
compute only: ran to the end, past the 30 ms deadline
tree depth 5 (32 leaves x 5 s): error.TimedOut, under 1 s
```

깊이 5의 트리는 스레드가 63개이고, 그 가운데 잎 32개가 5초씩 잔다. 맨 위 scope에 50 ms 시한이 걸리자 전체가 1초 안에
끝났다.

다만 이 실험만으로는 취소가 조상 취소 체인(N-122)으로 닿았는지 층마다 차례로 내려갔는지 가를 수 없다. 층별 전달이라면
가운데 스레드들이 `await`에서 깨어 자기 `run`으로 돌아와야 취소가 다음 층에 닿는다. 그런데 기다리는 자리에서는 두 방식
모두 빨리 닿는다. 체인이 필요한 것은 가운데 스레드가 계산 중인 경우다. 이 경우는 회귀 시험
`src/test/concurrency/scope_spawn_cancel_deep.cy`가 덮는다(회귀 시험 확인: 전체 시험 통과).

### 6.15 spawn과 전역 (0.5.11, O-1 · O-2의 판정)

```cy
-- p5_spawn_global.cy: 힙 값을 담은 전역은 main 스레드의 것
global count int = 0
global names []str = {'a'}

fn bump() -> int:
    count += 1            -- 힙 값이 없는 전역: 검사 없이 공유된다
    return count

fn total(list []str) -> int:
    return list.len()     -- 힙 값은 인자로 복사해 보낸다

fn write() -> int:
    names = {'x', 'y'}    -- 힙 값을 담은 전역을 spawn 스레드가 쓴다
    return 1

print(spawn bump().await())
print(spawn total(names).await())
f := spawn write()
_ = f                     -- future를 버려도 전역은 그대로다
print(names)
print(spawn write().await())
```

```text
1
1
{'a'}
panic: Spawned thread panicked: A spawned thread cannot use the global `names`. A global that holds heap values belongs to the main thread. Pass the value as an argument of `spawn`, and send the result back through the future.

core:6476:5 Future.await:
    @await_(as[&FutureValue[T]] self.inner)
    ^
<ex>/p5_spawn_global.cy:21:7 main:
print(spawn write().await())
      ^
```

0.5.10 바이너리는 같은 파일에서 엉뚱한 진단을 냈다('Reference cycle: 1 heap object ... `RawBuffer` x1'). 스레드 힙의
값이 전역 변수에 남은 것을 프로그램 끝 검사가 순환으로 읽은 것이다.

0.5.13에서는 spawn 스레드가 힙 값을 담은 전역 변수를 읽기만 해도 같은 panic이다.

```cy
-- p6_spawn_global_read.cy: 읽기만 해도 같다
global names []str = {'a'}

fn reader() -> int:
    n := 0
    for names |&s|:
        n += s.len()
    return n

f := spawn reader()
for 0..1000 |i|:
    names << 'n%{i}'
print(names.len())
print(f.await())
```

```text
1001
panic: Spawned thread panicked: A spawned thread cannot use the global `names`. A global that holds heap values belongs to the main thread. Pass the value as an argument of `spawn`, and send the result back through the future.

core:6476:5 Future.await:
    @await_(as[&FutureValue[T]] self.inner)
    ^
<ex>/p6_spawn_global_read.cy:14:7 main:
print(f.await())
      ^
```

0.5.10 바이너리에서는 이 프로그램이 경쟁하며 끝까지 돌았다. 한 실행에서는 둘째 줄이 3891이었고 종료 코드는 0이었다.
main이 리스트를 다시 할당하는 동안 다른 스레드가 그 버퍼를 읽은 것이다.

판정: spawn 스레드가 힙 값을 담은 전역 변수를 쓰거나 읽던 구멍 O-1과 O-2는 0.5.13에서 닫혀 있다(실행 확인. 회귀 시험
`src/test/concurrency/spawn_global_write_panic.cy` · `spawn_global_read_panic.cy` · `spawn_global_plain.cy` ·
`spawn_global_deinit_panic.cy`).

다음은 스레드가 살아 있는 동안 프로그램 끝의 순환 panic이 나는 경우다(N-124). `f3dd45bc`의 회귀 시험
`src/test/concurrency/ref_cycle_live_thread.cy`를 0.5.13 바이너리로 돌렸다. 이 시험에서는 spawn 스레드가 `sleep 20`
프로세스를 기다리는 동안 main이 `^Node` 순환을 남기고 끝난다.

| 바이너리 | 결과 |
| --- | --- |
| 0.5.13 ReleaseSafe, 세 번 | 세 번 모두 'reached unreachable code' ... 'integer does not fit in destination type', 종료 134. 한 번은 그 앞에 순환 panic도 찍혔다 |
| 0.5.13 Debug | 'programmer bug caused syscall error: CHILD' |
| `f3dd45bc` ReleaseSafe, 두 번 | 'panic: Reference cycle: 2 heap objects are still alive after the program ended: `Node` x2...', 종료 1 |

N-124는 0.5.13에서 열려 있고 그 뒤 닫혔다. 종료 경로의 use-after-free다. 순환 panic의 자원 정리가, 아직 도는 spawn
스레드가 `wait`에서 쓰고 있는 `Process`의 자원을 해제한다. 그래서 깨끗한 panic 보고로 끝나야 할 것이 호스트 abort가
된다.

### 6.16 fiber 안의 소켓 (0.5.11)

```cy
-- k1_fiber_socket.cy: 서버 fiber와 클라이언트 fiber가 한 스레드에서 서로를 기다린다
use net
use time

fn serve(l &net.Listener, log ^ArrayStore[str]) -> !void:
    buf := [64]byte(0)
    conn := l.accept()!                  -- 이 fiber만 멈춘다
    n := conn.read(buf[..])!
    log << 'server got %{n} bytes'
    _ = conn.write(buf[0..n])!

fn client(port int, log ^ArrayStore[str]) -> !void:
    conn := net.connect('127.0.0.1', port)!
    _ = conn.write('ping')!
    buf := [64]byte(0)
    n := conn.read(buf[..])!
    log << 'client got %{str(buf[0..n])}'

fn tick(log ^ArrayStore[str]) -> !void:
    time.sleep(time.millis(1))
    log << 'tick'

l := net.listen('127.0.0.1', 0)!
log := ^ArrayStore[str]{}
scope |s|:
    s.timeout(time.millis(2000))
    s.start(serve, {&l, log})
    s.start(client, {l.port(), log})
    s.start(tick, {log})
for log |line|:
    print(line)
```

```text
server got 4 bytes
client got ping
tick
```

세 번 돌려 출력이 같았고 0.03초에 끝났다. 서버 fiber가 먼저 시작해 `accept`에서 멈추고, 클라이언트 fiber가 같은
스레드에서 접속한다. 0.5.13은 timer(`tick`)와 소켓을 같은 대기에서 함께 기다린다.

0.5.10 바이너리는 같은 파일에서 멈춘다(5초 제한으로 끊었다). `accept`가 스레드를 막아 클라이언트 fiber가 돌 기회가 없다.
scope의 2초 시한도 멈춘 자리가 없어 걸리지 않는다.

Linux musl 바이너리에서는 이 실험을 돌리지 못했다. FFI가 꺼져 있어 `net.connect`의 이름 찾기가 panic이기 때문이다(6절
머리).

### 6.17 `Future.await_all`과 `time.await_timeout` (0.5.11)

```cy
-- a1_await_timeout.cy
use time

fn nap(ms int) -> int:
    time.sleep(time.millis(ms))
    return ms

futs := []Future[int]{spawn nap(30), spawn nap(10), spawn nap(20)}
print(Future.await_all(futs))                       -- 목록 순서의 결과

slow := spawn nap(300)
try:
    print(time.await_timeout(slow, time.millis(20))!)
else |err|:
    print(err)                                      -- 스레드는 계속 돈다
print(slow.await())                                 -- 같은 future를 다시 기다릴 수 있다
```

```text
{30, 10, 20}
error.TimedOut
300
```

`await_timeout`은 기다림에 시한을 둘 뿐 일을 취소하지 않는다. 일을 끊으려면 `scope`의 `timeout`과 `s.spawn`을
쓴다(6.14).

### 6.18 자는 fiber N개의 시작 비용 (N-144)

```cy
-- ch07-1.cy
use time

fn nap(ms int) -> !void:
    time.sleep(time.millis(ms))

fn run(n int) -> !int:
    t0 := time.monotonic()
    scope |s|:
        for 0..n:
            s.start(nap, {50})
    return (time.monotonic() - t0).millis()

for {250, 500, 1000, 2000, 4000} |n|:
    print('%{n} fibers x sleep 50 ms: %{run(n)!} ms')
```

| N | 0.5.10 macOS | 0.5.13 macOS | `f3dd45bc` macOS | 0.5.13 Linux |
| --- | --- | --- | --- | --- |
| 250 | 51 ms | 57 ms | 64 ms | 56 ms |
| 500 | 51 ms | 98 ms | 79 ms | 77 ms |
| 1000 | 51 ms | 296 ms | 165 ms | 150 ms |
| 2000 | 52 ms | 1120 ms | 925 ms | 442 ms |
| 4000 | 56 ms | 4554 ms | 3928 ms | 1623 ms |

(한 번씩 잰 값이고, 함께 쓰는 기계라 흔들린다. 2000개는 다른 실행에서 860 ~ 1000 ms였다.)

0.5.10은 N과 무관하게 50 ms 남짓인데, 0.5.13은 N을 두 배로 하면 시간이 약 네 배가 된다. 구간을 나눠 재면 느린 곳은
fiber들이 자는 동안이 아니라 시작하는 구간이다. 2000개일 때 마지막 fiber가 `sleep`에 들어가기까지 366 ms가 걸렸다.

Debug 빌드를 `sample`로 보면 시간이 `thread.patch_frame_ptrs`, `get_ptr_layout`의 이진 탐색, `Thread.patchFiberPtrs`에
있다. 4.3의 스택 패치다. 스택이 한 번 옮겨질 때마다 스레드의 멈춘 fiber를 모두 걷는다.

이 비용 구조는 0.5.10에도 있었다. 자지 않고 스택만 키우는 fiber로 재면 두 버전이 똑같이 N²이다(1000/2000/4000개에서 약
226/890/3700 ms). 0.5.13에서 달라진 것은 fiber 안의 `time.sleep` 한 번이 새 fiber의 64칸 스택을 넘기게 됐다는 점이다. 이
점은 0.5.10의 같은 프로그램이 N과 무관했다는 데서 추정한 것이고, `sleep` 경로의 프레임 크기를 직접 재지는 않았다.

timer를 fiber 밖에서 만들어 넘기면(`s.start(wait, {time.after(d)})`) 2000개가 51 ms다.

시작이 느려도 결과는 맞고 메모리 안전에는 문제가 없다. 이것은 성능 병리이고, 연결이나 작업마다 fiber를 두는
프로그램(4.12의 서버 꼴)에서 fiber 수천 개부터 드러난다.

0.5.14 뒤 고쳤다. 다른 fiber를 시작한 적이 없는 스택이 옮겨질 때는 멈춘 fiber를 걷지 않는다. 그래서 4000개가 53 ms다.
다른 fiber를 시작한 스택이 옮겨지면 여전히 전부 걷는다(10장 N-144).

## 7. 0.4.2 → 0.5.13: 무엇이 왜 바뀌었나

0.4.2의 코루틴은 `#[generator]` 하나였고, 본문의 지역 변수를 보존하지 못했다(F-01). `src/fiber.zig`와 `vm.h`의 `Fiber`는
어디서도 쓰지 않는 잔재였다. `spawn(fn, {args})`와 `Future.await()`는 있었지만 main이 아닌 스레드의 `await`는
`@panic("TODO")`였다. 취소, 구조적 동시성, 호스트 대기, timer는 없었다.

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
| 0.5.0 | lambda 값 복사 캡처(`fiber:` 포함), 클로저 spawn 진입 오류 문구, `Generator.take`, `time.sleep(Duration)` | `project_closure_copy_capture.md`, `project_generator_take.md` |
| 0.5.3 | generator 지역 변수의 borrow가 `yield`를 건너면 오류 | `project_generator_borrow_params.md` 4 |
| 0.5.7 | `scope` 블록의 오류 = fiber 오류 집합의 합, `Scope.start`가 `E!void` 받음 | 0.5.7 노트 |
| 0.5.9 | spawn이 slice · 레코드를 주고받음, blocking worker가 CPU 몫에서 빠짐(+256), `spawn f(move x)` | 0.5.9 노트 |
| 0.5.10 | 스레드별 timer heap, fiber 안 `time.sleep`이 그 fiber만 멈춤, `time.after`, `Scope.timeout` · `cancel_after`, `cl_vm_next_timer`, `retry` 모듈과 `%E!%T` | `project_schedule.md` |
| 0.5.11 | fiber 안 `net` 대기가 그 fiber만 멈춤(스레드별 `poll`, wake pipe, `cl_vm_wait`), `http` · `os.cmd` · 이름 찾기를 fiber에서 worker로 넘김, `#[runs_script]`와 fiber를 멈추는 내장 호출의 런타임 borrow 기록, `net`의 대기를 100 ms로 끊어 프로그램 끝 · interrupt를 봄, 힙 값을 담은 전역 변수를 spawn 스레드가 쓰거나 읽으면 panic(O-1 · O-2), `time.await_timeout` · `Future.await_all`, `Future.await`가 `NoCopy` 결과를 옮김, `Map` 보내기, `Scope` 메서드가 `&Scope`, `Duration`이 core 타입, `[N]T{...}` 원소 수 오류(O-16) | `project_io_blocking_model.md`, `project_net_stop_waits.md`, `project_spawn_globals.md`, `project_future_timeout.md` |
| 0.5.12 | 코드 생성이 트리 IR → MIR → 바이트코드(cancel pad가 MIR 블록, `bc_gen.zig` 삭제), 취소 경로의 이중 해제 · 누수 · 스택 이동 결함 수정(N-64 ~ N-100 가운데), generator의 `return v`와 넓은 `?T` 반환 칸(N-97) | 0.5.12 노트, 04장 |
| 0.5.13 | `scope` 블록의 `s.spawn`(엄격 합류, 협력 취소, 조상 취소 체인 N-122), 취소된 스레드의 상태 7, C 콜백 안의 `suspend` · `await`가 panic으로 닿음(N-77 · N-108), spawn 스레드 panic의 호스트 자원 정리(`cl_thread_add_cleanup`, N-59), 큰 프레임의 fiber 진입(N-100)과 큰 spawn 인자(N-114), extern 진입의 `spawn`(N-106 · N-107 · N-113), `Func` 매개변수 generator의 이중 해제(N-111) | `project_scope_spawn.md`, 0.5.13 노트 |

흐름은 네 구간으로 줄일 수 있다.

- 0.4.3 ~ 0.4.8: upstream이 남긴 잔재를 동작하는 코드로 바꾸고 호스트 경계를 열었다.
- 0.4.9 ~ 0.4.13: 구조적 동시성과 취소를 넣고 그 의미론의 모서리(소멸자 안의 멈춤, 스택 이동)를 닫았다.
- 0.4.22 ~ 0.5.10: 스케줄러를 pull에서 push로 바꾸고, 시간을 일급 대기 원천으로 만들었다.
- 0.5.11 ~ 0.5.13: 대기 원천을 소켓으로 넓히고, 격리돼 있던 스레드 축을 구조(scope)와 취소 안으로 끌어들였다.

마지막 구간에서는 그 대가도 보인다. 실행 단위가 섞이자 공유 상태의 규칙(전역 변수는 main의 것, 멈추는 호출의 borrow
기록)을 런타임 검사로 세워야 했다.

각 단계의 계기는 대개 tars-agent의 요청(0.4.8 `CL_AWAIT`)이나 예제가 드러낸 마찰(0.5.10 `retry`의 블록 lambda 추론,
`%T type` 우회의 결함, 함수 값 borrow 호출)이었다.

## 8. 열린 문제 · 건전성 구멍 · 미완 지점

연구 과제로 적는다. 항목마다 지금 확인된 사실과 남은 질문을 나눈다.

1. scope borrow의 soundness 논증.

   확인된 것: 정상 끝, 조기 출구, 오류 전파, `Scope.@deinit` 경로에서 합류가 일어난다. `s`를 move할 수 없으므로 소멸자
   건너뛰기(Rust leakpocalypse)도 막힌다.

   남은 것: panic은 합류 없이 힙을 sweep한다(실험 6.7). "메모리를 통째로 버리므로 dangling을 관찰할 코드가 없다"는
   주장은 panic 뒤에 그 스레드의 어떤 스크립트 코드도 돌지 않는다는 전제에 기댄다. 임베딩 호스트가 panic 뒤 같은 VM으로
   다시 eval하는 것은 새 힙에서 시작하므로 맞아 보인다. 하지만 호스트가 쥔 `CLFuture` 포인터(retain 규칙의 "panic 뒤에는
   잊는다")처럼 VM 밖으로 나간 참조가 있으면 경계가 흐려진다. 이 논증을 형식화할 수 있는가.

   0.5.13 재판정(실행 확인): 실험 6.7의 결과는 그대로다. scope의 한 fiber가 panic하면 형제 fiber의 `@deinit`은 돌지
   않는다. 0.5.13이 더한 것은 호스트 자원의 정리 목록뿐이다(4.6). 그리고 `s.spawn`으로 전제가 하나 늘었다. panic한
   부모는 자식 스레드를 기다리지 않는다. 공유 상태의 `parent` use는 lifetime만 잡는다. 그래서 스레드가 부모 스택을
   borrow하지 않는다는 규칙(4.11)이 이 논증의 일부가 됐다.
2. 취소 중 다시 멈춘 `@deinit`의 의미론. 지금 규칙은 "그 `@deinit`도 멈춘 자리에서 끝나고 나머지 필드는 keep 프레임이
   해제한다"이다. 그래서 "정리 중에는 취소를 막고 끝까지 기다린다"를 표현할 수 없다. Kotlin `NonCancellable`이나 Trio
   shielded cancel scope는 이것을 제공한다. 비동기 정리(소켓 graceful close, 원격 롤백)를 `@deinit`에 둘 수 없다면
   어디에 두는가. shield 개념을 넣으면 "멈춘 함수는 더 돌지 않는다"는 단일 규칙과 어떻게 공존하는가.
3. cancel pad가 덮지 못하는 임시 값. `seq_pending`이 덮지 않는 식 모양의 임시 값은 취소 때 누수된다고 기록돼 있다.
   2026-11-14 탐침은 식 모양 35가지를 시험했고, 그중 `move x`만 새어 고쳤다. 탐침 기반이므로 완전성 증명은 없다. sema의
   소유 추적과 코드 생성(0.5.12부터 MIR)의 임시 값 사이의 불일치를 체계적으로 찾는 방법(예: 모든 호출 지점에서 Debug
   누수 검사를 켠 differential 실행)이 있는가.

   0.5.13 Debug 빌드로 등록부의 열린 항목을 다시 돌렸다(실행 확인). 다음 셋은 열려 있다. 셋 다 평가 순서와 pad가 아는
   지역 변수 집합이 어긋나는 같은 종류다.

   - N-65: 반환 칸을 쓴 뒤 지역 변수의 `@deinit` 안에서 멈춘 fiber를 취소하면 샌다('Reference cycle ... `StrBuffer`
     x1').
   - N-69: 뒤로 밀린 인덱스 인자 안에서 취소하면 샌다('`Res` x2').
   - N-81: `void` 인자가 뒤 인자보다 늦게 실행된다('bac'). 그 안에서 취소하면 샌다('`StrBuffer` x1').

   N-71(자리 호출 안의 취소)은 꼴에 따라 다르다. 인덱스 꼴은 `repro/n71_place_call_cancel.cy`와 필드 변형을 0.5.13 Debug
   · ReleaseSafe와 `f3dd45bc` Debug에서 돌렸고, 재현되지 않았다(2를 찍고 누수 없이 끝난다). 0.5.13의 대입 순서(키 → 우변
   → 자리, N-79)로 키 호출이 우변보다 먼저 돌아 새지 않게 된 것이다. 10장의 재판정은 우변 뒤에 도는 자리 호출(`scope`
   함수가 돌려준 자리 `pick(&&a).* = mk(3)`, 사용자 `@index_addr`)에서 누수를
   재현했다(`repro/n71_scope_place_call_cancel.cy`, 0.5.13 Debug · ReleaseSafe와 `f3dd45bc` Debug에서 같다). N-71은 그
   꼴로 열려 있다.

   N-143은 이 재검증의 다른 조각이 찾았다. 멈춘 fiber를 cancel할 때 pad가 돌린 `@deinit`이 panic하면 ReleaseSafe에서
   'unexpected 4'가 난다. 같은 VM의 다음 panic은 'Panic during unwinding. TODO: Abort.'로 abort한다. 기록을 인용한
   것이고 이 장에서 돌리지 않았다. 0.5.13 뒤 고쳤다(10장 N-143).
4. 취소의 범위. fiber는 멈춘 자리에서만 취소된다. 0.5.10 판이 든 두 길 가운데 (b) I/O 리액터는 소켓에 한해
   들어왔고(4.12), 스레드는 `s.spawn`으로 취소 범위에 들어왔다(4.11). 남은 것은 다음과 같다.

   - 계산만 하는 fiber와 스레드(실험 6.14 (5))
   - 스레드를 막는 호출(파일, C 함수, 실행 중인 프로세스 대기)
   - worker로 넘긴 일(`http`, `os.cmd`): fiber는 취소돼도 일은 끝까지 돈다
   - 그냥 `spawn`한 스레드

   길 (a)는 컴파일러가 루프 백엣지에 취소 checkpoint를 넣는 것이다. 이미 fuel · interrupt 검사점이 백엣지와 호출에
   있다(05장). 다만 이 길은 사용자 코드 사이 임의 지점에서 취소가 일어나게 하므로 cancel pad를 모든 백엣지로 넓혀야
   한다. 비용은 얼마인가. 그리고 넘긴 일을 취소하려면 프로세스를 죽이거나 소켓을 닫는 호스트 쪽 장치가 필요하다. Loom의
   interrupt가 블로킹 호출을 깨우는 것에 해당한다.
5. `CL_AWAIT`과 reactor 통합. `cl_vm_next_timer`는 "다음 시각에 resume하라"는 단일 정수다. 0.5.11에 VM 쪽 fd 대기가
   생겼고, 답은 둘로 나뉘었다.

   - 자기 루프가 없는 호스트는 `cl_vm_wait`로 VM이 대신 `poll`하게 한다.
   - 자기 루프가 있는 호스트는 fd 목록을 받지 못한다. 대신 fiber가 소켓을 기다리는 동안 `cl_vm_next_timer`가 100 ms
     이하를 준다(`cyber.h`의 `cl_vm_wait` 주석).

   곧 호스트 루프와 VM 소켓의 통합은 100 ms 폴링이다. fd 목록이나 backend fd를 내주는 설계(libuv)는 열려 있고, `poll`의
   O(n)과 함께 `project_c10k_server_todo.md`의 과제다.

   또 Windows에서는 호스트 sleep이 VM 시계보다 일찍 끝나 다시 `CL_AWAIT`가 될 수 있다고 적혀 있다. 시계 원천을 호스트와
   공유하는 API가 필요한가.
6. 손 스케줄러의 N². `Fiber.waiting`과 `wait_ready`의 계약은 pull로 남았다(실험 6.9). 준비 큐를 스크립트에
   노출해(`Fiber.wait_ready`가 깬 fiber를 돌려주는 식) 손 루프도 O(깨어난 수)로 만들 수 있는가. 아니면 `scope`만 권하는
   것으로 충분한가.
7. spawn 경계의 복사 비용. 유일 소유 값은 복사 없이 스레드를 넘을 수 있다. 0.5.9에 `spawn f(move x)`가 들어왔지만,
   이것은 `@send`가 있는 `NoCopy` 값의 move다. 06장의 last-use 분석으로 "마지막 사용인 인자"를 자동으로 move-send하면
   Swift의 `sending` 매개변수(SE-0430)와 비슷한 효과가 난다. 다만 Cyber의 스레드는 힙이 다르므로 move가 곧 힙 간
   이전이다. 힙이 스레드 소유라는 불변식을 어떻게 유지하는가가 핵심이다.
8. `Sendable`의 이름과 실제. 문서는 `Sendable`을 말하지만 구현은 `@check_sendable`의 구조적 판정이다. `^T`는 Erlang식
   깊은 복사로 보내기로 했다(미릴리스, `docs/decisions/project_box_send.md`). Swift식 actor 격리는 넣지 않았다.
9. generator 저장 크기. 지금은 함수가 쓰는 레지스터 전부를 `yield`마다 두 번 복사한다. `yield` 지점의 liveness로 복사
   범위를 줄이면 비용이 준다. C#/Rust 변환이 필드 수를 줄이는 것과 같은 정보다. 다만 패드와 포인터 레이아웃이 그 범위를
   알아야 한다. 이득이 생기는 프레임 크기의 문턱은 어디인가. 실험 6.11의 44 → 82 ms가 출발점이다. 0.5.13에서는
   `next()`마다의 borrow 기록 약 20 ns가 먼저 보이는 비용이다.
10. `CL_YIELD`의 부재와 루트 `suspend` no-op. 어느 언어의 선례와도 다른 선택이다(Lua 오류, Squirrel 호스트 양보, Ruby ·
    Python · Kotlin 오류). 스크립트를 모델이 쓴다는 관점(설계 원칙 6)에서 조용한 no-op이 실수를 숨기는지, 오류가
    나은지는 측정할 수 있는 질문이다.
11. fiber 스택 성장의 O(멈춘 fiber 수)(N-144, 이 판에서 찾음, 0.5.14 뒤 고침. 실험 6.18). scope borrow를 지키는 스택
    패치가 모든 멈춘 fiber를 걷는다. fiber 2000개가 각자 `time.sleep`하면 0.5.10의 52 ms가 약 0.9 s가 된다. 고치는
    길로는 옮겨진 범위를 빌릴 수 있는 fiber(scope borrow를 받은 것)만 걷는 것과 첫 스택을 키우는 것이 있다. 0.5.14 뒤의
    수정은 앞의 길에 가깝고, 다른 fiber를 시작한 스택이 옮겨질 때의 비용은 남아 있다. 4.12의 "연결마다 fiber" 서버가 설
    자리라 c10k 과제의 전제다.
12. spawn 스레드와 프로그램 끝 · 자원 소유(10장 6절).

    - N-124: 프로그램 끝의 순환 panic이 스레드를 멈추지 않고 정리한다. 0.5.13에서 열려 있고(실험 6.15) `f3dd45bc`에서
      닫혔다.
    - N-125: `@new_thread` 뒤 인자의 `@send`가 panic하거나 시작이 실패하면 그 `Thread`가 샌다.
    - N-126: 사용자 `@send(dst)`가 만든 자원이 보내는 스레드의 정리 목록에 남아, 보낸 스레드가 panic하면 받는 쪽이 쥔
      fd가 닫힌다. spawn 스레드가 panic할 때 호스트 자원을 정리하게 한 N-59 수정의 설계상 남은 틈이다. 0.5.13 뒤
      `File`은 `File.@send`로 고쳤다.
    - N-139: `stopSpawnedThreads`가 도는 동안 들어온 `cl_vm_interrupt` 요청이 지워진다.

    뒤의 셋은 열려 있다. N-125와 N-126은 기록을 인용한 것이고 이 장에서 돌리지 않았다. N-139는 `src/vm.zig:611`을 읽어
    플래그를 2로 바꾼 뒤 값을 보지 않고 0으로 되돌리는 꼴을 확인했다(코드 판독, 재현 없음).
13. `s.spawn`의 남은 한계(4.11 끝).

    - 소켓만 기다리는 스레드는 취소가 최대 100 ms 늦다.
    - `resume`만 도는 수동 fiber 안의 scope는 취소 뒤에도 블록 뒤 코드가 돈다.
    - 취소 중 `@deinit`이 스레드를 `await`하면 panic이다. 이 규칙은 2번의 "정리 중 비동기 작업" 문제가 스레드로 넓어진
      것이다.

## 9. 이해도 확인 Q&A

### Q1. generator를 fiber 위의 라이브러리(Ruby `Enumerator`, Lua `coroutine.wrap`)로 만들지 않은 이유를 비용 모델로 설명하라. 그 선택이 만든 borrow 규칙은 무엇인가.

generator를 fiber 위에 얹으면 메모리를 더 쓴다. fiber는 최소 64칸(512 B) 스택과 `vmc.Fiber` 상태를 할당하고, generator는
48 B 객체와 레지스터 수 × 8 B 버퍼를 할당한다. 시퀀스를 대량으로 만드는 용도(spec이 든 "generator 100만 개")에서
계층화는 그 차이를 잃는다. 다만 시간 차이는 보이지 않았다. 실험 6.11의 0.5.13 측정에서 10만 개 생성 + 한 번 재개는
generator 17~18 ms, fiber 12~13 ms였다. 남는 차이는 메모리다.

대신 stackless는 재개마다 프레임을 소비자 스택의 다른 자리로 복사하므로(`GEN_NEXT`의 memcpy) 프레임 안 주소가
`yield`마다 바뀐다. 그래서 지역 변수의 borrow가 `yield`를 건너는 것을 금지한다(`checkNoBorrowAcrossYield`). 또
generator가 호출보다 오래 살므로 borrow 매개변수를 금지한다(`resolveGeneratorSig`). Rust는 같은 문제에서 `Pin`으로
프레임을 고정해 borrow를 허용했다.

### Q2. `RET_Y`에서 프레임을 힙으로 되돌려 쓰는 memcpy만 넣었다면 F-01이 고쳐졌을까?

아니다. 0.4.2의 `ret_gen`은 내보낼 때의 `reg_end`(매개변수 끝)까지만 스냅샷 범위로 잡았으므로 본문의 지역 변수는
처음부터 범위 밖이었다. `RET_Y`가 되저장해도 그 범위만 저장한다. 수정은 셋이 함께 필요했다.

- 본문을 생성한 뒤 `ret_gen`의 끝을 최대 레지스터 수로 되채운다. 0.5.13에서는
  `bc_emit.endFunc`(`bc_emit.zig:1132~1136`)가 하고, 수정 당시에는 `bc_gen.zig`의 `genFuncBlock`이 했다.
- `RET_Y`가 프레임을 되저장한다.
- `GEN_NEXT`와 `GEN_END`가 자리를 직접 확인한다(`RES_STACK_OVERFLOW`, `vm.c:1514~1518`). 재개가 `CHK_STK`를 건너뛰기
  때문이다. 이것이 없으면 넓어진 프레임이 소비자 스택 끝 너머에 쓰인다.

### Q3. "`await`는 colorless다"를 구현 수준에서 증명하라. 어떤 조건에서 그 성질이 깨지는가.

`await`는 VM 명령 `AWAIT`(`vm.c:1633`) 하나이고 함수의 타입이나 호출 규약을 바꾸지 않는다. fiber 안에서는
`FIBER_SWITCH_OUT`으로 그 fiber의 스택 포인터 · pc · fp만 바꿔 resume한 쪽으로 돌아간다. 그러므로 호출 체인의 어느
함수도 멈춤을 알 필요가 없다(실험 6.4의 `deep(50)` → `ask`). 0.5.11부터는 같은 논리가 I/O에도 선다. `net.connect`는
fiber 안에서 그 fiber만 멈추고 시그니처는 그대로다(4.12).

이 성질은 C 프레임이 끼면 깨진다. 호스트 함수가 VM을 되부른 안쪽에서 `await`하면 'Cannot await across a host call.'이다.
`host_depth`가 resume 때와 다른 경우이고, 0.5.13에서는 C 콜백의 본문이 그렇다.

또 루트에서 호스트만 완료할 수 있는 Future는 eval 전체를 `CL_AWAIT`로 탈출시킨다. spawn 스레드에서는 탈출할 곳이 없어
panic이다(실험 6.10). 즉 색은 없지만 "어느 실행 맥락이 멈추는가"는 런타임 맥락에 달려 있다. 그 차이가 타입에 보이지
않는다는 것이 대가다.

### Q4. Trio는 nursery와 cancel scope를 분리했다. Cyber의 `Scope`가 둘을 겸하는 것의 장단점은?

장점은 개념이 하나라는 것이다. 시한(`timeout` · `cancel_after`)과 오류 취소가 같은 `cancel_all` 경로를 탄다. 0.5.13의
스레드 취소도 새 기계 없이 이 경로에 얹혔다. 스레드 안쪽 scope의 `cancel_after` 마감 한 번으로 전달된다(4.11). 또 sema가
블록 이름의 쓰임(`s.start` · `s.timeout`)을 보고 오류 집합을 정확히 합칠 수 있다(`noteScopeTimeout`).

단점은 fiber를 시작하지 않는 순수 시한 범위(Trio의 `with move_on_after(5):` 안의 순차 코드)를 바로 쓸 수 없다는 것이다.
fiber 하나짜리 scope를 만들어야 하고, 결과를 borrow로 받아야 한다(fiber 진입 함수는 `void`). `time.timeout(d, op)`를
두지 않은 것도, 값을 돌려주는 모양을 결과 타입 추론과 함께 정하려고 미뤘기 때문이다(`project_schedule.md` 2층). 0.5.11의
`time.await_timeout(fut, d)`는 값을 돌려주는 시한이지만 취소 범위가 아니다(일은 계속 돈다, 실험 6.17).

### Q5. 취소를 오류 값(`await` → `!T`)으로 전달하지 않은 결정의 비용과 이득을 `retry`를 예로 설명하라.

이득은 사용자 코드가 취소를 잡아 삼킬 수 없다는 것이다. `retry.run`의 `!else`는 오류 값만 보므로, 시한으로 취소된 fiber
안의 재시도는 패드를 따라 프레임이 풀리며 끝난다. Kotlin `CancellationException`이나 3.8 이전 Python `CancelledError`를
일반 오류처럼 잡아 재시도해 버리는 실수(3.6)가 구조적으로 없다. 또 모든 `await`의 타입이 `!T`로 부풀지 않는다.

비용은 셋이다.

- 취소 중에 할 일(정리 중 비동기 작업)을 표현할 수 없다(8절 2번).
- 취소가 일어났는지를 함수 안에서 알 방법이 없어 로그나 계측도 `@deinit`에서만 할 수 있다.
- 패드를 만드는 컴파일 비용과 표 크기가 모든 호출 지점에 든다(실행 경로 비용은 0).

### Q6. 실험 6.7에서 'deinit 1'이 찍히지 않은 이유를 설명하고, 그것이 scope borrow의 soundness에 위협이 되는지 논하라.

panic은 cancel pad를 타지 않고 스레드의 힙 페이지 · fiber 스택 · scope 큐를 통째로 해제한다. 소멸 루틴을 부르지 않는
sweep이라 사용자 `@deinit`은 돌지 않는다.

soundness에는 위협이 되지 않는다는 논증이 성립한다. borrow가 위험해지는 것은 "borrow를 내준 값이 해제된 뒤 borrow한 쪽
코드가 실행되는" 경우다. panic 뒤에는 eval이 끝나 그 스레드의 어떤 스크립트 코드도 실행되지 않으므로 관찰자가 없다.

위협은 자원 의미론 쪽이다. `@deinit`에 의존하는 외부 자원(파일 잠금, 소켓)이 정리되지 않는다. 소멸자가 돌지 않는다는
점에서는 Rust의 `panic = abort`와 같은 계약이지만 단위가 다르다. Rust는 프로세스를 끝내고, Cyber는 그 스레드의 힙만 버린
채 VM과 호스트가 살아남는다. 힙을 통째로 버리고 바깥이 계속 돈다는 점에서는 Erlang process의 비정상 종료에 더 가깝다.
다만 Erlang에는 link · monitor로 종료를 통지받는 장치가 있고, Cyber에서는 eval의 결과 코드가 그 역할의 전부다. 이 동작은
panic을 복구 대상이 아닌 오류로 두는 05장의 정의와 일관된다.

### Q7. 0.4.22 전 `Scope.run`이 N²였던 정확한 이유와, 준비 큐가 그것을 O(N)으로 만드는 데 필요했던 동기화 문제를 설명하라.

전에는 바퀴마다 모든 자식에게 `waiting()`(각 fiber의 Future 확인)을 물었다. 기다리는 fiber N개 중 바퀴마다 하나만 깨면
N바퀴 × N번을 묻게 된다. 준비 큐는 push 방식이다. 완료하는 쪽이 대기 표(키: `FutureValue*`)에서 대기자를 찾아 큐에
넣으므로, 바퀴 비용이 깨어난 수에 비례한다.

동기화 문제는 완료하는 쪽이 같은 스레드일 수도 있고 다른 스레드일 수도 있다는 데서 온다. 같은 스레드의 `FutureResolver`
· `cl_future_complete` · timer(0.5.10) · 준비된 소켓(0.5.11)은 표를 직접 고칠 수 있다. 하지만 힙과 표는 잠금 없이
스레드가 소유하므로, spawn 스레드의 worker는 주인 스레드의 표를 고칠 수 없다. 그래서 spawn Future는 `shared_waits`에
따로 두고, 주인이 worker pool의 progress epoch가 바뀌었을 때만 `pollShared`로 확인한다. futex의 "값을 읽고, 확인하고, 그
값이 그대로일 때만 잔다"는 패턴이다.

### Q8. 임베딩 호스트가 `CL_AWAIT`를 받았다. 무엇을 확인하고 언제 `cl_vm_resume`해야 하는가. `cl_vm_next_timer`가 -1인 경우와 0 이상인 경우를 나눠라.

`cl_vm_pending_futures`로 기다리는 호스트 Future 목록을 받고(태그로 요청을 식별), 그중 하나 이상을 완료하면 resume한다.
그 밖에 언제 resume할지는 `cl_vm_next_timer`에 달려 있다.

- 0 이상이면 자는 fiber(또는 scope 시한)가 있다는 뜻이다. 호스트 Future가 완료되지 않았어도 그 시각까지는 resume해야
  한다. resume 뒤 다시 `CL_AWAIT`이면 `cl_vm_next_timer`를 다시 읽는 루프로 쓴다(CLI의 `resumeAtTimers`가 그 꼴).
- -1이면 시간으로 깨어날 것이 없다. 호스트 Future를 완료하지 않는 한 resume해도 진행이 없다. 호스트가 모르는 Future(태그
  0, 스크립트의 `FutureResolver`)만 남았고 -1이면 `cl_vm_abandon`한다.

기다릴 것이 timer뿐인 eval은 애초에 `CL_AWAIT`로 나오지 않고 VM 안에서 잔다.

0.5.11부터 하나가 더 있다. fiber가 소켓을 기다리거나 spawn 스레드를 `await`하고 있으면 그것은 VM이 스스로 완료하는
future다. 자기 것을 기다릴 일이 없는 호스트는 sleep 대신 `cl_vm_wait(vm, ns)`를 부른다(준비되면 일찍 돌아온다). 자기
이벤트 루프가 있는 호스트는 `cl_vm_next_timer`(소켓 대기 중에는 100 ms 이하)까지 resume한다.

### Q9. 이 언어의 fiber를 "green thread"라고 부르면 무엇이 틀리는가.

green thread는 런타임 스케줄러가 사용자 수준 스레드를 (보통 선점 또는 I/O 지점에서) 전환하는 모델이다. Go처럼 M:N으로
여러 OS 스레드에 분산하기도 한다. Cyber의 fiber는 세 가지가 다르다.

1. 전역 런타임 스케줄러가 없다. 누가 다음에 도는지는 스크립트의 `resume` 루프나 `Scope.run`(Cyber 코드)이 정한다.
2. 선점이 없다. `suspend` · `await` · `time.sleep` · `net`의 소켓 대기에서만 멈춘다.
3. 한 OS 스레드에 묶인다. 다른 스레드로 옮겨 가지 않고, 그래서 fiber 간 데이터 경쟁이 없다.

병렬성은 격리 힙의 `spawn`에서만 나온다. 정확한 이름은 first-class stackful asymmetric coroutine이다.

### Q10. `spawn`의 결과 해제 책임을 정하는 상태 기계를 설명하고, 왜 refcount가 아니라 상태 하나의 `cmpxchg`로 충분한지 논하라.

상태 0(진행)에서 두 쪽이 `cmpxchg`를 시도한다. 생산자(worker)는 0 → 2(완료) · 3(panic) · 4(interrupt) · 7(취소됨,
`s.spawn` 스레드만)을, owner(future)는 `@deinit`에서 0 → 6(버림)을 시도한다. 경쟁하는 전이는 이 둘뿐이므로, 진 쪽이 이긴
쪽의 상태를 보고 해제 책임을 안다.

- 2를 본 owner는 자기 스레드에서 스레드와 결과를 해제한다(2 → 5). 2 → 5는 owner만 하므로 경쟁이 없다(`Future`는
  `@send`가 없어 다른 스레드로 가지 않는다).
- 6을 본 생산자는 자기 OS 스레드에서 `dropThreadResult`로 해제한다.

상태 구조체 자체의 lifetime은 다른 질문이다. 5 · 3 · 4 뒤에도 owner는 상태와 panic 메시지를 읽는다. 그래서 별도의
`refs`(처음 2)로 "나중에 끝나는 쪽"이 구조체를 해제한다. 두 질문을 한 카운터에 섞지 않은 것이 설계의 요점이다.

0.5.13의 `s.spawn`은 여기에 세 번째 질문("scope가 스레드의 끝을 보았는가")을 더했고, 같은 원칙으로 답했다. `state`에
섞지 않고 `ended`와 `outcome`을 따로 두었다. 그래서 future를 버려 `state`가 6이어도 scope가 끝과 그 결과를 읽는다.
lifetime은 `refs`에 use를 하나 더하는 것으로 풀었다.

## 10. 참고

논문 · 블로그

권 · 호를 적지 않은 것은 확인하지 않았다. 웹 원문으로 확인한 것은 Nystrom, Smith 두 편, Kelley, Zig 공지, Rust RFC 3151
· 1066과 이슈 24292, SE-0304 · SE-0430, Lua 5.1 · 5.2 manual, Java 25 `StructuredTaskScope` API 문서, Kotlin 문서,
flake8-async, CPython 문서, Go 1.14 release notes, future/promise의 명명(Wikipedia "Futures and promises")이다. ACM DL,
dblp, openjdk.org, Medium은 자동 접근이 막혀 있었다. 그래서 Conway의 논문, de Moura & Ierusalimschy의 논문, Liskov &
Shrira의 논문, Sivaramakrishnan 외의 논문은 권 · 호를 원문으로 대조하지 못했다. JEP 번호와 Elizarov 글의 날짜도
마찬가지다.

- M. E. Conway, "Design of a Separable Transition-Diagram Compiler", CACM 6(7), 1963.
- A. L. de Moura, R. Ierusalimschy, "Revisiting Coroutines", ACM TOPLAS 31(2), 2009.
- B. Liskov, A. Snyder, R. Atkinson, C. Schaffert, "Abstraction Mechanisms in CLU", CACM 20(8), 1977.
- C. Bruggeman, O. Waddell, R. K. Dybvig, "Representing Control in the Presence of One-Shot Continuations", PLDI 1996.
- D. Syme, T. Petricek, D. Lomov, "The F# Asynchronous Programming Model", PADL 2011.
- B. Nystrom, "What Color is Your Function?", 2015(블로그).
- K. C. Sivaramakrishnan, S. Dolan, L. White, T. Kelly, S. Jaffer, A. Madhavapeddy, "Retrofitting Effect Handlers onto
  OCaml", PLDI 2021.
- H. C. Baker, C. Hewitt, "The Incremental Garbage Collection of Processes", Symposium on Artificial Intelligence and
  Programming Languages, 1977.
- D. P. Friedman, D. S. Wise, "The Impact of Applicative Programming on Multiprocessing", 1976.
- R. H. Halstead, "Multilisp: A Language for Concurrent Symbolic Computation", ACM TOPLAS 7(4), 1985.
- B. Liskov, L. Shrira, "Promises: Linguistic Support for Efficient Asynchronous Procedure Calls in Distributed
  Systems", PLDI 1988.
- R. D. Blumofe, C. F. Joerg, B. C. Kuszmaul, C. E. Leiserson, K. H. Randall, Y. Zhou, "Cilk: An Efficient Multithreaded
  Runtime System", PPoPP 1995.
- M. Sústrik, "Structured Concurrency", 250bpm.com blog:71, 2016-02-07(원 게시일). 옛 주소 http://250bpm.com/blog:71 은
  지금 404이고, 현재 사본 https://250bpm.com/p/structured-concurrency 는 2024-06-29로 표시된다. 원 게시일은 그
  페이지에서 직접 확인하지 못했다. libdill(https://sustrik.github.io/libdill/).
- N. J. Smith, "Notes on structured concurrency, or: Go statement considered harmful",
  2018-04-25(https://vorpus.org/blog/notes-on-structured-concurrency-or-go-statement-considered-harmful/); "Timeouts and
  cancellation for humans", 2018-01-11(https://vorpus.org/blog/timeouts-and-cancellation-for-humans/).
- R. Elizarov, "Structured concurrency", 2018(블로그).
- H. Franke, R. Russell, M. Kirkwood, "Fuss, Futexes and Furwocks: Fast Userlevel Locking in Linux", Ottawa Linux
  Symposium, 2002.
- G. Varghese, T. Lauck, "Hashed and Hierarchical Timing Wheels", SOSP 1987.
- M. Brooker, "Exponential Backoff And Jitter", AWS Architecture Blog, 2015.
- A. Kelley, "Zig's New Async I/O", 2025-10-29(https://andrewkelley.me/post/zig-new-async-io-text-version.html);
  ziglang.org 공지 "The Upcoming Release Postponed Two More Weeks and Lacks Async Functions"(2023-07-19,
  https://ziglang.org/news/0.11.0-postponed-again/); Zig 0.16.0 release notes "I/O as an
  Interface"(https://ziglang.org/download/0.16.0/release-notes.html).

언어 제안 · 문서

- Python PEP 255, 342, 380, 492, 654; asyncio 문서의 `CancelledError`(3.8에서 `BaseException`, bpo-32528 "Change base
  class for futures.CancelledError"). Swift Evolution SE-0302 "Sendable and @Sendable closures", SE-0304 "Structured
  concurrency"(Swift 5.5), SE-0430 "`sending` parameter and result values"(Swift 6.0). Java JEP 428, JEP 444, JEP 505;
  Java 25 API `java.util.concurrent.StructuredTaskScope`(`close`의 계약). Kotlin 문서 "Coroutines
  basics"(`coroutineScope`).
- Rust RFC 3151 "Scoped threads", RFC 1066 "Safe `mem::forget`"(2015-04-15), rust-lang/rust#24292
  "std::thread::JoinGuard (and scoped) are unsound because of reference cycles"(2015-04-10), `std::thread::scope`
  문서(1.63.0).
- Lua 5.2 Reference Manual 4.7 "Handling Yields in C"(`lua_yieldk` · `lua_callk` · `lua_pcallk`). Go 1.14 release
  notes("Goroutines are now asynchronously preemptible.").
- flake8-async ASYNC121(https://flake8-async.readthedocs.io/en/latest/rules.html).

저장소

- `docs/specs/2026-11-03-generator-and-fiber-coexistence.md`
- `docs/decisions/project_coroutines.md`, `project_schedule.md`, `project_spawn_nested_await.md`,
  `project_spawn_result_ownership.md`, `project_generator_take.md`, `project_generator_borrow_params.md`,
  `project_for_fallible_iter.md`, `project_error_sets.md`, `project_last_use.md`, `project_stack_ptr_patch.md`,
  `project_scope_spawn.md`, `project_spawn_globals.md`, `project_io_blocking_model.md`, `project_net_stop_waits.md`,
  `project_future_timeout.md`, `project_c10k_server_todo.md`
- `docs/history/coroutines_concurrency.md`, `docs/history/concurrency_model_fit.md`
- `docs/releases/0.4.3.md` ~ `0.5.13.md`(특히 0.4.4, 0.4.7 ~ 0.4.9, 0.4.13, 0.4.16, 0.4.18, 0.4.22, 0.5.9 ~ 0.5.13)
- `docs/docs.md` Concurrency 장, Retrying and repeating 절; `src/include/cyber.h` "Suspended evals and host futures"
- 발견 표: [10-findings-register.md](10-findings-register.md)의 F-01 · F-02 · F-03 · F-07 · F-14 · F-61 · F-94 · F-97 ·
  F-104 ~ F-111 · F-156 ~ F-159, O-1 · O-2 · O-16, N-59 · N-65 · N-69 · N-71 · N-81 · N-100 · N-114 · N-122 · N-124 ~
  N-126 · N-139 · N-143 · N-144

### 이 장의 작업에서 발견한 것

- `[N]T{}`(원소 수가 N보다 적은 초기화)가 조용히 `[k]T`가 된다. `a := [4]int{}`는 `type.name(type.of(a))`가 `[0]int`이고
  `a.len()`이 0이다. `a[0] = 1`은 'Out of bounds index: 0' panic이다. `[4]int{1}`은 길이가 1이다. 매뉴얼 Vectors 절은
  `[N]T`를 "크기가 N"이라 적고 이 경우를 말하지 않는다. 컴파일 오류이거나 나머지를 0으로 채워야 할 자리로
  보인다(0.5.10에서 실행 확인, macOS · Linux 같음).

  10장 O-16으로 등록됐고 0.5.11에 닫혔다. 0.5.13에서 실행해 보면 `[4]int{}` · `[4]int{1}` · `[2]int{1, 2, 3}` 모두
  'CompileError: `[4]int` takes 4 elements, found 0. Write `[N]T(v)` for `N` copies of `v`, or `[_]T{...}` to count the
  elements.' 꼴의 오류다(수는 경우마다 다르다).
- (0.5.13 판) 자는 fiber N개의 시작에 N²의 시간이 든다(N-144, 실험 6.18). 0.5.10 대비 성능 회귀이고 결과와 메모리
  안전에는 영향이 없다. 0.5.14 뒤 고쳤다.
- (0.5.13 판) 자리 호출 안의 취소(N-71)는 인덱스 꼴 재현과 필드 변형이 0.5.13에서 누수를 내지 않는다. `scope` 함수 ·
  사용자 `@index_addr` 자리 호출 꼴은 샌다(8절 3, 10장 6절 N-71 행).
