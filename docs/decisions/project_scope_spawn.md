# `scope` 블록의 스레드: `s.spawn` (2026-12-17)

상태: 결정(사용자 승인 2026-12-17), 1단계 구현(2026-12-20, 아래 "1단계 구현 기록"). 2단계(취소) 구현(2026-12-21, 아래
"2단계 구현 기록"). 관련 결정 `project_coroutines.md`("구조적 동시성" · "0.5 범위" 절),
`project_spawn_result_ownership.md`(버린 future는 끝까지 돈다), `project_spawn_nested_await.md`(기다리는 쪽이 큐를
돕는다).

## 배경

`scope |s|:` 블록은 fiber 묶음이 살아 있는 동안을 블록에 묶는다. 스레드는 묶을 수 없다. 지금의 관용구는 스레드를
기다리는 fiber를 하나 두는 것이다(`docs.md` Concurrency Overview 예제).

```cy
fn compute(n int, out &int) -> !void:
    out.* = spawn fib(n).await()

scope |s|:
    s.start(compute, {20, &a})
```

이 관용구에는 빈틈이 있다.

1. 구조가 새어 나간다. 오류나 `timeout`으로 감싼 fiber가 취소되면 cancel pad가 `Future`를 버리고(상태 6), 스레드는 블록
   밖에서 끝까지 돈다. 블록을 나온 뒤에도 그 스레드의 부수 효과(파일 쓰기, 요청)가 일어난다.
2. 스레드를 멈출 길이 없다. `docs.md`는 "A thread can not be stopped from the script"라고 약속한다.
3. spawn마다 감싸는 함수가 하나씩 필요하다.
4. 블록 안의 그냥 `spawn`은 구조 밖에 있고, 그것을 알리는 장치가 없다.

`spawn:` 블록 꼴(`fiber:`의 짝)도 같이 검토했다. 이 꼴에는 풀어야 할 일이 셋 있다.

- 클로저는 Sendable이 아니므로 캡처를 인자로 끌어올려 보내야 한다. (2026-12-31에 바뀜: 클로저를 인자로 보낼 수 있다, `project_closure_send.md`)
- `fiber:`와 캡처 의미가 갈린다(`^T`는 오류, 나머지는 복사).
- 반환 타입 추론이 필요하다.

블록이 끝날 때의 합류와 스레드 취소가 먼저 있어야 블록 꼴이 구조 안에 들어온다. 그래서 이 결정이 먼저다. `spawn:`은 뒤의
"하지 않는 것 · 나중" 절에서 다룬다.

## 다른 언어

| 언어 | 형태 | 블록을 떠날 때 | 스레드 · 작업 취소 | borrow |
|---|---|---|---|---|
| Rust | `std::thread::scope(\|s\| s.spawn(..))` | 남은 스레드를 join, 자식 panic은 scope가 다시 panic | 없음 | 부모 스택을 빌린다(존재 이유) |
| Swift | `withThrowingTaskGroup` · `group.addTask` | 남은 자식을 기다림. 오류로 나가면 자식을 취소한 뒤 기다림 | 협력 취소(`Task.isCancelled`, 취소 지점) | 없음(Sendable 캡처) |
| Java 25 (JEP 505, preview) | `StructuredTaskScope.open()` · `fork` → `Subtask` | `join()` 필수. 실패 정책이면 나머지를 interrupt하고 끝나기를 기다림 | `Thread.interrupt`(협력) | 없음 |
| Kotlin | `coroutineScope { async(Dispatchers.Default) { } }` | 자식이 끝날 때 끝남, 실패하면 형제 취소 | 협력 취소(정지 지점, `isActive`) | 없음 |
| Python Trio | `nursery` + `trio.to_thread.run_sync` | 기다림 | OS 스레드는 못 멈춤. `abandon_on_cancel=True`면 떼어 놓고 떠남 | 없음 |
| Python | `with ThreadPoolExecutor() as ex:` | `shutdown(wait=True)`로 기다림 | `cancel_futures=True`는 시작 전 작업만 | 없음 |
| Nim malebolgia | `m.awaitAll: m.spawn f(x) -> dest` | 기다림 | 실패 시 아직 시작 안 한 작업을 건너뜀 | 블록이 기다리므로 목적지 `dest` 쓰기 허용 |

Rust · Java · Trio는 기억과 공개 문서를 요약한 것이고 이 결정 때 다시 확인하지 않았다(Rust · Swift · Java · Trio의 블록
출구 동작은 `project_coroutines.md` "다른 언어의 블록 안 조기 탈출" 표와 같다).

정리하면, 구조적 동시성을 표방하는 쪽(Rust, Swift, Java, Kotlin, Trio의 기본)은 모두 자식 스레드를 블록 밖으로 넘겨
보내지 않는다. 떼어 놓기는 Trio가 OS 스레드를 멈출 수 없어서 둔 선택지다. 취소는 모두 협력 방식이다.

## 결정

사용자 승인(2026-12-17): 권고안 그대로다. 엄격 합류로 하고, 취소는 별도 단계로 한다.

1. 문법은 메서드 `s.spawn(func, {args}) -> Future[T]`다. `s.start`(fiber)와 짝을 맞춘다. 파서와 tree-sitter는 바뀌지
   않는다. (구현 때 정정: `spawn`이 키워드라 파서가 메서드 이름과 `.` 뒤 이름에서 `spawn`을 받게 했다, 아래 기록.) 새
   블록 키워드나 `spawn:` 꼴은 만들지 않는다.
2. 스레드는 `s.spawn` 호출 때 시작한다. 인자는 지금처럼 그 자리에서 평가해 보낸다. fiber(`s.start`)는 합류 안에서만
   돌지만 스레드는 본문과 병렬로 돈다. 이것이 둘의 의미 차이이고 문서에 적는다.
3. 엄격 합류로 한다. 블록을 떠나는 모든 길(본문 끝, `return` · `break` · `continue`, 본문의 `!` 실패, 멤버의 실패,
   deadline)에서 블록은 `s.spawn`한 스레드가 모두 끝날 때까지 기다린다. 스레드는 블록 밖으로 새지 않는다.
   - 오류로 떠날 때 fiber 멤버는 지금처럼 취소한다. 스레드 멤버는 2단계부터 취소 신호를 보낸 뒤 기다리고, 1단계에서는
     신호 없이 기다린다.
   - 이 대기는 fiber의 "취소할 수 없는 fiber는 끝까지 돈다" 규칙과 같은 성질이다. CPU만 쓰는 스레드가 길면 오류의 탈출도
     그만큼 늦다.
4. 진입 함수가 `E!T`를 돌려주면 그 오류는 `s.start`의 오류처럼 scope를 실패시킨다(나머지 취소, 블록을 `!`처럼 떠남).
   블록의 오류 집합에 진입의 오류 집합을 더한다(`sema_scope_stmt`). `Future`를 `await`하면 같은 `!T` 값을 받는다.
5. 합류는 결과를 받지 않는다. 스레드의 결과는 사용자가 `await`할 때만 부모 힙으로 온다. 합류가 결과를 받아 오면 `NoCopy`
   결과가 옮겨져 나가 사용자의 `await`가 panic한다. 오류 판정은 스레드 쪽에서 한다. 진입 래퍼가 결과가 error인지와 그
   `error` 값(참조 없는 값)을 공유 상태에 적고, 합류는 그것만 읽는다.
6. 스레드 panic은 합류 지점에서 부모를 'Spawned thread panicked: ...'로 panic시킨다. fiber panic과 같은 등급이다.
   사용자가 먼저 `await`했다면 거기서 난다(지금과 같다).
7. 반환된 `Future`는 버려도 된다. scope가 멤버십을 따로 쥐므로 `_ = s.spawn(log, {msg})`도 블록 끝에서 합류한다.
8. borrow 인자는 받지 않는다. 오류 문구는 그냥 `spawn`의 것을 쓴다. `s.start`가 scope borrow를 허용하는 것은, 부모
   스택이 옮겨질 때 그것을 빌린 fiber가 멈춰 있어 포인터를 고칠 수 있다는 전제가 있기 때문이다. 스레드에서는 이 전제가
   서지 않는다. 까닭은 다음과 같다.
   - 스레드는 본문과 병렬로 돈다.
   - 부모 스택은 자라며 옮겨지는데, 돌고 있는 스레드의 포인터는 고칠 수 없다.
   - 관리 값은 읽기만 해도 원자적이지 않은 refcount를 건드린다.
9. `Scope.new()`로 만든 `Scope`에도 같은 메서드가 있다. `@deinit`의 합류도 스레드 멤버를 기다린다.
10. wasm(스레드 없음)에서는 그냥 `spawn`처럼 쓸 수 없다.

## 단계

1단계는 `s.spawn`, 엄격 합류, 오류 · panic 전파다. 취소는 없다.

- `core.cy` `Scope`: 스레드 멤버의 목록(공유 상태 참조)을 fiber 큐와 따로 둔다. `join` · `abort` · `@deinit` · `run`이
  스레드 멤버가 모두 끝날 때까지 기다린다. 대기는 `Fiber.wait_ready` · `zAwait`처럼 큐의 작업을 돕고 progress epoch로
  잠든다. 그냥 잠들면 worker가 0개인 환경에서 교착한다.
- 숨은 fiber로 감싸는 방법(검토안에서 처음 생각한 것)은 쓰지 않는다. 시작 전 fiber의 취소는 인자를 해제하고, 그때 쥔
  `Future`가 버려져 상태 6(떼어 놓기)이 된다. 결정 3을 지키려면 취소 경로마다 예외를 둬야 한다. 멤버 종류를 따로 두는
  쪽이 규칙이 하나로 남는다.
- 스레드 쪽 진입 래퍼(`@thread_entry` 변형)가 오류 여부와 `error` 값을 `FutureSyncState`에 적는다(결정 5).
- 합류의 오류 순서는 fiber와 스레드 중 먼저 실패한 쪽이다. 같은 라운드에서 판단하기 어려우면 "먼저 관찰한 쪽"으로 정하고
  문서에 적는다.
- sema: `Scope.spawn` 호출의 borrow 인자를 거부하고(`checkScopeStartCall`과 같은 자리), 블록 오류 집합을 다룬다.
  `s.spawn`을 쓰는 본문을 "이름을 다른 방식으로 쓴 경우"(오류 집합이 any `error`가 되는 경우)에서 뺀다.
- 시험(`src/test/concurrency/scope_spawn*.cy`)은 다음을 본다. Debug refcount 검사로 누수가 없는지도 확인한다.
  - 본문 끝 합류, 버린 future의 합류, `return` · `break` 합류.
  - 본문 `!` 실패 뒤 스레드가 끝난 다음에 블록이 떠나는지(스레드가 남긴 표시로 확인).
  - `E!T` 오류 전파와 fiber 형제 취소, 스레드 panic.
  - `NoCopy` 결과를 합류 뒤에 `await`하는 경우.
  - `timeout`이 스레드를 기다리는지.
  - 중첩(스레드 안의 `scope`), worker 0개 환경(lib 테스트), wasm 건너뛰기.

2단계는 스레드 협력 취소다.

- 안: spawn된 스레드의 진입을 그 스레드 안의 루트 fiber로 감싼다. scope가 취소하면 스레드의 취소 플래그를 세우고, 그
  스레드의 루프가 루트 fiber를 기존 cancel pad로 취소한다. 스레드 안의 `await`, `time.sleep`, `net` 대기, 중첩 `scope`가
  모두 취소 지점이 되고 `@deinit`도 돈다. 새 언와인드 기계가 필요 없다.
- 제외: interrupt로 멈추고 힙을 panic처럼 쓸어 버리기. 사용자 `@deinit`이 돌지 않아 소켓 · 프로세스가 샌다.
- 따로 검토할 것은 셋이다.
  - 스레드 안의 `await`는 지금 블록하며 큐 작업을 돕는다(F-07). 루트가 fiber가 되면 suspend로 바뀌므로 돕기를 유지해야
    한다.
  - 취소된 스레드의 future 상태(새 상태)와 그것을 블록 밖에서 `await`할 때의 동작(아래 미결정 1).
  - 그냥 `spawn`의 스레드도 같은 경로를 탈지. 취소 신호를 보낼 주체가 없으므로 비용만 든다.

3단계(선택, 별도 결정)는 목적지 꼴 `s.spawn(f, {args}, &out)`(Nim malebolgia), 원소에 참조가 없는 힙 버퍼 span의 borrow,
`s.spawn:` 블록 꼴이다.

## 미결정

1. (정함 2026-12-21) 2단계의 취소된 스레드의 `Future`를 블록 밖에서 `await`하면 panic 'The spawned thread was
   cancelled.'이다. 스레드 panic · 정지의 `await`가 panic하는 것과 같은 규칙이다.
   - 컴파일 시 막기(`scope` lifetime 수식어)는 하지 않는다. 1단계가 문서화한 "블록 뒤의 `await`"를 거두게 된다. 리스트 ·
     필드 · 반환으로 빠져나가는 길을 다 막는 분석은 비싸다(N-16 계열). 그에 비해 닿는 길은 좁다. 형제 실패와 `timeout`은
     오류가 블록을 떠나 `try ... else`로 잡을 때만 닿고, 실제로는 `cancel_after`다.
   - 끝난 스레드의 결과만 모으는 꼴은 지금은 "취소될 수 있으면 블록 안에서 모은다"는 관용구로 둔다. 예제에서 마찰이 나면
     `fut.cancelled()` 같은 검사를 더한다.
2. 힙 버퍼 span의 borrow(3단계)를 할지. 조건은 버퍼가 힙에 있고, 원소에 refcount가 없고, 블록 동안 크기 변경이 막히는
   것이다.
3. 블록 안의 그냥 `spawn`(구조 밖)에 LSP 정보 진단을 낼지.

## 하지 않는 것 · 나중

- 새 블록 키워드(`threads |t|:` 등). `scope` 하나로 fiber와 스레드를 다 묶는다.
- `spawn:` 블록 꼴은 이 결정의 1 · 2단계 뒤에 다시 본다. 낮추는 방법은 "캡처를 인자 튜플로 끌어올려 `@spawn`에
  넘긴다"이다. `fiber:`와 캡처 의미가 갈리는 것(`^T`는 오류, 나머지는 복사, `NoCopy`는 move 또는 오류)과 반환 타입
  추론을 정해야 한다.
- 그냥 `spawn`의 의미는 바꾸지 않는다. 버린 future는 끝까지 돌고, 스크립트에서 멈출 수 없다.

## 반영할 곳 (구현 때)

- `docs.md`: Structured concurrency 절(새 하위 절 "Threads in a scope"), Overview 예제(감싸는 함수 없이 `s.spawn`),
  Threads 절의 "can not be stopped" 문장(2단계).
- `docs/releases/unreleased.md`.
- `docs/api.json` 재생성.
- tars-agent 프롬프트 · 스펙.
- `docs/agent-guide.md`의 동시성 안내.

문법이 바뀌지 않으므로 tree-sitter는 건드리지 않는다.

## 1단계 구현 기록 (2026-12-20)

- 파서: `spawn`은 키워드(`spawn_k`)라 `fn (&Scope) spawn`도 `s.spawn`도 'Expected method name.' · 'Expected ident.'였다.
  이제 `parser.parseOptMemberName`이 메서드 선언 이름과 `.` 뒤 이름에서만 `spawn`을 이름으로 받는다. 다른 자리(변수 ·
  함수 이름)는 전처럼 키워드다. 필드 선언 이름(`spawn int`)도 키워드로 남는다. tree-sitter(`exts/tree-sitter`)는 문맥
  키워드라 문법을 고치지 않고도 두 자리를 이름으로 읽는다(corpus "Spawn as a member name"으로 고정).
- 공유 상태(`sync.FutureSyncState`)에 필드를 더했다.
  - `ended`: producer가 모든 끝 경로에서 참조를 놓기 전에 1로 쓴다.
  - `outcome`: 0 반환, 3 panic, 4 정지. future를 버려 `state`가 6이어도 적힌다.
  - `scoped`, `err_set` · `err_val`.
- 공유 상태의 참조: scope는 세 번째 참조를 쥔다(`@scope_add_thread`가 스레드 시작 전에 `refs`를 3으로). 시작이 실패하면
  `start_thread`가 `ended`를 세워 scope가 기다리지 않는다. 상태 6에서 panic하면 `scoped`일 때 메시지를 남긴다(마지막
  `releaseSharedState`가 해제).
- `fiber_wait.ScopeQueue.threads`는 scope가 끝을 보지 못한 스레드다. `Scope.run`이 라운드마다 `@scope_threads_poll`로
  끝난 것을 걷는다. 오류는 `thread_err`로 넘기고, panic은 그 자리에서 낸다. 루프는 fiber와 스레드가 모두 없을 때
  끝난다(`Scope.members`). 데드라인 검사도 둘을 더해서 본다. 스레드만 남아도 데드라인이 지나면 `error.TimedOut`이고,
  블록은 스레드가 끝난 뒤 떠난다.
- 깨우기: `Thread.scope_threads`(끝나지 않은 scope 스레드 수)가 0이 아니면 `pollShared`가 `pollScopeThreads`를 부른다.
  이것은 끝난 스레드가 있는 큐에 `threads_ended`를 세우고 `@scope_wait`의 waiter를 데드라인처럼 깨운다(`deadlineWakes`가
  둘 다 본다). `scope_wait`은 `t.waits`가 비어도 scope 스레드가 있으면 false를 돌려주지 않고, 루트 문맥은 큐 작업을 돕고
  progress epoch로 잠든다. `Fiber.wait_ready`는 scope 스레드를 기다리는 fiber를 기다리는 것으로 센다.
- 해제: `freeQueue`가 남은 참조를 놓는다(panic sweep). `VM.deinit`은 남은 공유 상태를 해제하기 전에 main thread 큐의
  참조를 먼저 놓는다(`releaseAllScopeThreads`). main thread의 큐는 상태보다 늦게 해제되기 때문이다.
- 정한 것은 다음과 같다.
  - 오류 순서는 "먼저 관찰한 쪽"이다(라운드 첫머리에서 스레드를 먼저 본다).
  - 정지(outcome 4: 인터럽트 · fuel)는 `await`처럼 합류 지점에서 eval을 멈춘다. host 함수는 `RES_INTERRUPT`를 바로
    돌려줄 수 없어(`C.RetInterrupt`는 panic 코드다) `t.c.fuel = -1`로 호출 뒤 VM의 fuel 검사에서 멈추게 한다. fuel은
    스레드마다 세므로 부모의 interrupt가 서 있지 않을 수 있다.
  - `return`으로 떠날 때 스레드의 오류는 fiber처럼 `return` 대신 블록을 떠난다.
  - `Scope.active()`는 스레드도 센다.
- sema: `sema_stmt.semaScopeSpawn`이 맡고, 오류 집합은 `addScopeMember(thread=true)`가 더한다(결과 타입이 아니면 오류
  없음). borrow 인자는 `sema_call.checkThreadParam`(그냥 `spawn`과 같은 문구)이 `semaCallFuncSym`에서 막는다.
  `deny_spawn`도 `Scope.spawn`을 막는다.
- Fable 리뷰 반영:
  - 취소되는 fiber(`Scope.@deinit`의 `@fiber_cancelled()` 경로)는 `@scope_wait`에서 멈추지 않고 루트처럼 스레드째
    기다린다. 멈추면 cancel pad 밖이라 'A fiber that was cancelled stopped where it can not be cancelled.'이다.
  - `Fiber.waiting()`도 `pollScopeThreads`를 부른다.
  - `Thread.scope_threads`는 끝을 본 스레드를 바로 뺀다(`FutureSyncState.scope_seen`). 전에는 걷지 않은 끝난 스레드가
    "깨울 것"으로 남았다. 그래서 호스트 future만 기다리는 대기가 `CL_AWAIT`로 나가지 못하고 10 ms 폴링을 돌았다.
  - 진입이 값으로 `error`를 돌려주면 블록 오류 집합에 넣지 않는다.
- worker 0개 환경은 C API로 만들 수 없다(최소 2개). 그래서 시험은 worker보다 많은 스레드가 저마다 scope를 기다리는
  꼴(`scope_spawn.cy` `fan`)로 대신했다.
- 함께 찾은 기존 결함: `var fut Future[T] = undef` 뒤 `fut = ...`가 정의되지 않은 옛 값을 해제해 Debug에서 'attempt to
  use null value'가 났다(N-120, 2026-12-21 닫힘: 첫 대입 전까지 값 없는 지역 변수).

## 2단계 구현 기록 (2026-12-21)

- 진입: `@scope_thread_entry`가 스레드 위에 `Scope`를 하나 만들고 진입 호출을 그 fiber(`@scope_thread_body`)로 돌린다.
  결과는 상자 `^ScopeThreadOut[T]`의 `?T`에 담고, `Future.await`처럼 바이트를 옮겨 꺼낸다. `@scope_thread_call`이
  1단계의 몸체(`E!T` 오류를 `@thread_set_err`로 알림)다. 그냥 `spawn`은 바뀌지 않는다(취소 주체가 없어 비용만 든다).
- 취소 신호: `FutureSyncState.cancel`은 scope 스레드가 쓰고, `cancelled`는 producer가 `ended` 전에 쓴다.
  `Scope.cancel_all`이 먼저 `@scope_cancel_threads`로 끝나지 않은 스레드의 `cancel`을 세우고 `notifyProgress`로 잠든
  대기를 깨운다. 오류, `timeout`, `cancel_after`, `abort`, 붙든 fiber의 취소가 모두 `cancel_all`을 지나므로 경로가
  하나다.
- 스레드 쪽: `@scope_link_cancel`이 안쪽 scope 큐에 상태를 단다(`ScopeQueue.cancel_src`). `@scope_deadline_due`가 요청을
  `cancel_after`의 마감(모드 2)처럼 한 번 돌려주고(`state.deadline = true`로 검사가 돈다), `@scope_wait`은 요청을 깨울
  일로 본다. 그러면 `Scope.run`의 기존 `cancel_all`이 진입 fiber를 cancel pad로 푼다(`@deinit`이 돈다). 중첩 `scope`와
  그 스레드도 기존 경로(`@fiber_cancelled` → `abort`)로 함께 취소된다.
- 끝: 진입 fiber가 결과 없이 끝나면 `@thread_cancelled`가 `cancelled`를 세우고 panic한다. 사용자 값은 이미 풀렸으므로
  panic의 힙 sweep에는 래퍼 값만 남는다. `run_task`가 상태 7(cancelled)로 적고, scope(`takeEndedThreads`)는 7을 정상
  끝으로 본다(요청한 취소). `await`는 'The spawned thread was cancelled.'(`vm.zAwait`)이다. 취소 전에 돌아온 스레드는
  결과를 지킨다.
- 대기와 돕기(F-07): 스레드 안의 `await`는 fiber에서 suspend하고, 안쪽 scope의 `@scope_wait`이 루트 경로로 막힌다.
  - 처음에는 그 경로가 큐 작업을 도왔는데(`run_queued_task`), Fable 리뷰가 돕기가 취소를 막는다는 것을 찾았다. 돕는
    스레드는 꺼낸 작업을 끝까지 돌린다. 그래서 같은 scope의 잠든 스레드를 꺼내면 소유자는 5초 동안 다른 스레드의 오류를
    보지 못하고 취소도 못 건다(24개 동시 실행에서 절반 실패).
  - 이제 `helpQueue`는 취소에 반응해야 하는 대기에서, worker가 그 작업을 가져갈 수 있는 동안에는 돕지 않는다. 취소에
    반응해야 하는 대기는 이 스레드에 scope 스레드가 있거나 이 스레드가 scope 스레드인 경우다. worker가 가져갈 수 있다는
    것은 idle worker가 있거나 더 띄울 자리가 있다는 뜻이다(`Pool.workersCanTake`). 이때 자기가 worker면
    `enterBlocking`으로 자리를 내줘 풀이 worker를 더 띄운다(`waitProgressYielding`).
  - 풀이 더 자랄 수 없으면(worker 없음, `cpu_workers + MaxBlockedWorkers`가 다 참) 다시 돕는다. 취소는 늦어지지만 서로
    영영 기다리지 않는다. 재검토가 이것 없이는 `s.spawn` 이진 트리 깊이 9(대기 511개)가 영구 교착함을 재현했다.
  - `Fiber.wait_ready`의 루트 대기도 같은 규칙이고, 판정은 `t.scope_threads > 0` 또는 진입
    큐(`ScopeQueue.entry_state`)다.
- 스레드를 막는 호출: 진입이 fiber가 되자 `@in_fiber()`가 참이 되어 `os.cmd` · `http`가 요청을 풀의 다른 스레드로
  넘겼다. 그래서 스레드가 취소된 뒤에도 그 일이 scope 밖에서 계속 돌았다(Fable 리뷰).
  - 이제 `@offload_blocking()`이 진입 fiber(`ScopeQueue.entry_state`)에서는 거짓이라, 1단계처럼 그 스레드에서 돌고 취소
    전에 끝난다.
  - `time.sleep` · 소켓 대기는 `@in_fiber`로 suspend하므로 취소된다.
  - 스레드 안의 중첩 scope fiber와 수동 `fiber`는 메인 스레드의 fiber와 같이 넘기고, 취소 뒤에도 그 호출은 끝까지
    돈다(재검토가 재현, 문서에 한정해 적음).
  - `net`의 이름 조회(`look_up`)는 진입 fiber에서도 풀로 넘긴다. 부수 효과가 없고 `await`가 취소 지점이 되기 때문이다.
- 오류 뒤 `s.spawn`: 취소된 뒤에도 도는 fiber가 연 스레드는 `Scope.run`이 라운드마다 `@scope_cancel_threads`를 다시 불러
  취소한다.
- 남은 한계: 기다리지 않고 계산만 하는 스레드와, 스레드를 막는 호출(`os` 명령, `http`, 파일, C 함수) 중인 스레드는 끝날
  때까지 돈다. fiber와 같은 한계이고 문서에 적었다.
- 그 밖의 한계와 동작:
  - 시작 전에 취소된 스레드는 진입을 돌지 않는다.
  - 소켓만 기다리는 스레드는 진행 알림으로 깨지 않아 취소가 최대 100 ms 늦다(`pollFds`가 wake pipe를 `shared_waits`가
    있을 때만 단다).
  - scope 스레드 안의 C 콜백에서 `await` · `suspend`는 이제 fiber 규칙('Cannot await across a host call.')을 따른다.
- 시험:
  - `concurrency/scope_spawn_cancel.cy`: fiber 실패, 스레드 실패, `cancel_after`, `abort`와 결과 유지, 계산만 하는
    스레드, 중첩 scope의 fiber, 스레드 안의 `await`, 16개 동시, 중첩 scope의 스레드. 표시 파일로 `@deinit`과 대기 뒤
    코드가 돌았는지 확인한다.
  - `scope_spawn_cancel_panic.cy`.
  - 1단계 시험 셋은 "오류 뒤에도 끝까지 기다린다"를 "취소되어 일찍 끝난다"로 바꿨다.

## 조상 취소 체인 (2026-12-21, N-122)

- 문제: 취소 요청은 직계 자식 스레드의 상태에만 쓰였다. 손자는 제 부모가 자기 scope의 `run`에서 요청을 보고 다시 취소할
  때 받았다. 그래서 부모가 계산하거나 큐 작업을 돕는 동안 아래가 계속 돌았다(예제 `tree_size.cy` 리뷰: depth 12 이진
  트리에서 50 ms deadline이 전체 스캔과 같은 1.66 s).
- 체인: `s.spawn`(`@scope_add_thread`)이 자식 상태의 `FutureSyncState.parent`에 지금 스레드의 진입 상태를
  단다(`ScopeQueue.entry_state`, 스레드의 scope 큐 목록에서 찾는 `ScopeQueue.entryState`). `cancelRequested`는 조상 체인
  중 하나라도 `cancel`이면 참이다(`fiber_wait.cancelChainRequested`). 깨우기는 풀 전체 진행 알림이라 손자도 깬다. 조상은
  자식을 합류한 뒤에야 끝나므로 링크가 상태보다 오래 살지 않는다. `Thread`에 필드를 두려 했으나 Zig가 필드를 다시 배치해
  `ZThread` 패딩과 어긋나므로 큐에 두었다.
- 새 경쟁: 자식이 부모보다 먼저 취소될 수 있다. 앞 결과로 깨어난 부모 fiber가 다음 `await`에서 이미 취소된(상태 7)
  future를 만나면 멈추지 않고 'The spawned thread was cancelled.'로 panic했다. 이것이 'Spawned thread panicked: ...'로
  위로 번졌다(30회 중 여러 번). 이제 `AWAIT`는 그 future가 상태 7이고 자기 스레드도 체인으로 취소
  중이면(`vm.zAwaitWaitsForCancel`) `suspend`처럼 그 명령에서 내주고, scope가 그 자리의 cancel pad로 fiber를 푼다.
- Fable 리뷰 반영:
  - 해제된 부모 상태를 읽음: 부모가 panic으로 끝나면 `freeQueue`는 자식을 기다리지 않는다. 이제 자식이 부모 상태의 use를
    하나 쥐고(`refs`를 `u32`로 넓히고 atomic으로 더함) 끝날 때 놓는다(`VM.releaseProducer`, 스레드 시작 실패 경로 포함).
  - 무한 루프: 중첩 scope의 fiber가 `AWAIT`에서 내준 뒤 그 scope가 다시 resume했다. 이제 스레드 안에서 만든 큐는 진입
    상태를 `cancel_src`로 달고(`fiber_wait.newQueue`), `Scope.new`가 그때 마감 검사를 켠다(`@scope_queue_stops`). 그
    scope의 `run`이 위쪽 취소를 모드 3으로 받아 `cancel_all`한다. `AWAIT`의 내주기는 scope 소속이고 취소 중이 아닌
    fiber만 한다. 수동 fiber는 전처럼 panic한다(내주면 그 resume 쪽이 끝없이 다시 돌린다).
  - 취소된 스레드가 정리(`@deinit`)로 띄운 스레드까지 취소됨: 취소를 가져간 뒤에는 `entryState`가 null이라 잇지 않는다.
  - 자식이 체인으로 취소됐는데 부모가 성공 결과를 돌려줌(기다리지 않고 계산한 뒤 블록을 떠남): 모드 3을 받은 `run`은
    끝에서 한 번 `suspend`한다. 그 블록을 기다린 fiber가 바깥 scope의 취소 지점에서 풀리게 하려는
    것이다(`@fiber_cancelled`면 하지 않는다).
  - 재검토: 중첩 scope가 자기 `timeout` · `cancel_after`를 가져가며 `state.deadline`을 내리면 위쪽 취소를 더 보지
    않았다. 그래서 다음 `join`에서 내준 fiber를 끝없이 다시 돌리거나(`c1`) 스레드를 기다리며 바쁘게 돌았다(`a1`). 이제
    내릴 때 `@scope_queue_stops`로 다시 정한다.
  - 한계: 대기 없이 `resume`만 도는 수동 fiber 안의 scope는 끝의 `suspend`가 resumer에게 돌아갈 뿐이라 블록 뒤 코드가
    돈다(`Fiber.wait_ready`를 쓰는 루프는 취소된다).
  - 의미: Trio의 cancel scope, Kotlin의 부모 job 취소처럼 아래 전체가 한 번에 취소된다. 그래서 취소 중의 `@deinit`이 그
    전에 띄운 스레드를 `await`하면 panic이다(재검토 `t6`). 정리에는 새 스레드를 띄운다. docs.md에 적었다.
- 결과(ReleaseSafe): depth 12 fan 2의 50 ms deadline이 0.11 s, `tree_size.cy -split=20 -timeout=50ms /Library`가 0.35
  s다(전체 1.33 s). 계산 중인 중간 스레드는 여전히 끝까지 돈다.
- 시험 `concurrency/scope_spawn_cancel_deep.cy`는 다음을 본다. 고치기 전 코드에서는 아래 첫 경우가 세 번 모두 실패했다.
  - 중간 스레드가 1.5 s 계산하는 동안 잎이 deadline에 멈춘다.
  - depth 4 fan 3을 다섯 번 돌린다.
  - 중첩 scope fiber의 `await`.
  - 블록 끝에서 멈춘다.
  - 정리용 스레드는 끝까지 돈다.
