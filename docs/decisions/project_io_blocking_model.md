# 기다리는 API의 모델: 동기 꼴 하나, 동시성은 부르는 쪽이

2026-12-07. Cyber는 blocking API와 non-blocking API를 둘 다 갖추는가? 동기 API와 비동기 API가 섞이는가? 이 물음에 답하는
문서다. I/O API는 비동기 꼴이 흔히 선호된다(성능, Node.js의 영향).

## 비교

비동기 꼴이 선호되는 까닭은 한 번의 호출이 빨라서가 아니라, 기다리는 쪽을 싸게 많이 두기 위해서다(동시성 밀도). 스레드
하나가 수 MiB 스택과 커널 문맥을 쓰니, 연결 만 개를 스레드 만 개로 기다릴 수 없다. 언어들은 이 문제를 어떻게 푸느냐로
나뉜다.

| 언어 | 꼴 | 까닭 |
| --- | --- | --- |
| Node.js | 콜백 → Promise → `async`/`await`, 동기 짝(`readFileSync`) | JS가 스레드 하나라 기다리면 모두 멈춘다 |
| Python | `def`와 `async def`가 갈림, `asyncio` 짝 라이브러리 | GIL, 스레드가 비싸다. 함수 색이 퍼진다 |
| Rust | `async fn` + 런타임(tokio), `spawn_blocking` | 런타임 없는 언어라 상태 기계를 컴파일러가 만든다 |
| Go | 동기 꼴 하나, goroutine이 기다림을 숨긴다 | 런타임이 netpoller로 goroutine만 재운다 |
| Java Loom | 동기 꼴 하나, 가상 스레드 | 옛 API를 그대로 두고 밑을 바꿨다 |
| Zig 0.15+ `std.Io` | 동기 꼴 하나, `Io` 구현이 스레드 · 이벤트 루프를 고른다 | 함수 색 없이 고르게 |

함수 색이 갈린 언어(Node · Python · Rust)에서는 같은 일에 두 API가 생기고 `async`가 호출 사슬 위로 퍼진다. Cyber의 fiber
설계(`docs/specs/2026-11-03-generator-and-fiber-coexistence.md`)는 이미 Go와 Loom 쪽이다. `await`와 `time.sleep`은 fiber
안에서 그 fiber만 멈춘다.

## 결정: 다섯 규칙

1. 일 하나에 동기 꼴 함수를 하나만 둔다. `async` 키워드, `_async` 짝, 콜백 API를 두지 않는다. `net.connect`, `http.get`,
   `os.read_file`은 값을 돌려줄 때까지 기다리는 함수다.
2. 동시성은 부르는 쪽이 고른다. `spawn f()`(스레드), `scope` · `fiber`(한 스레드의 fiber), `Future`(`await`,
   `Future.await_all`, `Future.wait_any`, `time.await_timeout`) 가운데서 고른다. 함수 쪽에는 표시가 없다.
3. 기다림의 길은 하나이고, 맥락에 따라 다르게 동작한다.
   - 스레드: OS 대기를 100 ms씩 끊어 interrupt를 본다(`project_net_stop_waits.md`, 됨).
   - fiber: 그 fiber만 멈추고, 스레드의 poller가 준비된 fd에서 깨운다(할 일). 길목은 `net.cy`의 `wait_until` ·
     `win_wait_until` 하나다. 소켓이 모두 non-blocking이라 EAGAIN에서 fiber를 내려놓으면 된다.
   - 호스트가 돌리는 루트: `CL_AWAIT`로 호스트에 돌려준다.
4. 멈출 수 없는 호출(getaddrinfo, `os.cmd`의 기다림, 파일 읽기, FFI)은 fiber 안에서 워커 풀로 넘긴다(할 일). 표시는 이미
   있는 `c.blocking_begin` · `end`다. Go의 entersyscall, tokio의 `spawn_blocking`과 같다.
5. 이름은 다음과 같이 짓는다.
   - 기다리는 것은 맨 동사로 쓴다: `recv`, `accept`, `wait`, `await`.
   - 기다리지 않는 것은 `try_` 접두사를 붙이고 `?T`를 돌려준다: `try_wait() -> ?Signal`. 없으면 `none`이고 오류가
     아니다.
   - 시간 제한은 `Duration`으로 받는다: `wait(timeout)` 겹침, `set_timeout(d)`, 옵션의 `timeout` 필드. 넘으면
     `error.TimedOut`이나 `none`(기다린 결과가 옵션인 꼴)을 준다. `_ms` 정수 함수를 두지 않는다.

## 섞이는 경우

규칙 1 · 2를 지키면 API는 섞이지 않는다. 섞이는 것은 맥락이다.

| 부르는 곳 | `time.sleep` · `await` | `net` 소켓 | `http` · DNS · `os.cmd` 실행 | stdin | `Process` · 파일 · C |
| --- | --- | --- | --- | --- | --- |
| 메인 스레드 | 스레드가 잔다 | 스레드(100 ms씩) | 스레드 | 스레드 | 스레드 |
| spawn 스레드 | 스레드가 잔다 | 스레드(100 ms씩) | 스레드 | 스레드 | 스레드 |
| fiber | fiber만 | fiber만(규칙 3) | fiber만, 워커가 돈다(규칙 4) | fiber만(POSIX) | 스레드 |

2026-12-08 처음에는 fiber 안의 `net`이 스레드를 막았다. 남은 칸(마지막 열)은 같은 코드를 fiber로 옮겨도 틀리지 않고 느릴
뿐이다. 함수 색이 없어 고칠 때 부르는 쪽이 바뀌지 않는다.

## 이번에 고친 것

- `os.Trap.caught()`를 `try_wait()`로, `Trap.wait_ms(ms)`를 `wait(timeout Duration)`으로 바꿨다(규칙 5). 뒤의 것은
  `wait()`와 겹친다. 시간은 밀리초로 올림하고, 0 이하는 기다리지 않는다.
- `Duration`을 core로 옮겼다. `os`가 `Duration`을 받으려고 `time`을 실으면 시작이 1.6 ms 늘기 때문이다(`use os` 8.6 ms →
  10.2 ms, ReleaseSafe, hyperfine). `time.Duration`은 `type Duration = core.Duration` 별칭이라 쓰는 쪽은 그대로다.
  - 메서드(`secs` · `millis` · 연산자 · `round` · `format` 등)는 core에 두고, 만드는 함수(`time.seconds` 등)와
    `parse_duration`은 `time`에 둔다. `time`은 비공개 필드 대신 `_duration(sec, nsec)` · `d._sec()` · `d._nsec()`을
    쓴다(`_` 이름은 `docs/api.json`에 나오지 않는다).
  - `Display`가 vtable로 `format`에 닿아, core의 lazy body에서도 그 본문이 모든 스크립트마다 검사됐다(`print(1)` +0.4
    ms, +0.4 MiB). `format`의 본문을 Zig(`core.zig`의 `durFormat`)로 옮겨 +0.2 ms로 줄였다. 출력은 같다.
  - `Scope.timeout`과 `cancel_after`가 `%D`와 `type.name(D) != 'Duration'` 검사 대신 `Duration`을 받는다. 오류가 core 안
    대신 부르는 줄을 가리킨다.

- 2026-12-08에 `os.Cmd.timeout_ms(ms)`를 `timeout(d Duration)`으로 바꿨다(규칙 5, 사용자 승인).

## 규칙 3 구현 (2026-12-08)

- `net.cy`의 `wait_until` · `win_wait_until`은 fiber 안이면 `time._await_socket(fd, events, end)`로 간다. 이 함수는
  `Future(void)`를 core `@fd_wait`로 스레드의 `fd_waits`(future → fd, events)에 걸고 `await`한다(시간 제한은
  `await_timeout`). `net`은 builtin 모듈이 아니라 `@` 함수를 부르지 못한다. 그래서 `net`이 이미 싣는 builtin인 `time`에
  `_` 이름으로 두었다.
- `fiber_wait.zig`:
  - 소켓 future는 타이머처럼 스레드가 스스로 완료한다(`isTimer`가 둘 다 센다). 호스트에 넘기지 않는다.
  - 소켓이 있으면 다음 깨움은 100 ms 안이다.
  - 자는 자리(`waitTimer`, 새 `waitProgress`)가 futex 대신 `poll`(Windows `WSAPoll`)을 한다.
  - 돌 fiber가 있는 스레드는 `fireTimers`에서 1 ms마다 `poll(0)`으로 본다. 바쁜 fiber가 소켓 fiber를 굶기지 않게 하기
    위해서다.
  - spawn이 끝나면 `poll`을 바로 깨운다. spawn한 스레드를 기다리는 fiber가 있을 때(`Thread.shared_waits`)만 그렇다.
    POSIX는 스레드마다 wake pipe를 두고 `notifyProgress`가 쓴다(`wakePollers`, 등록은 poll하는 동안만). Windows는 pipe를
    `WSAPoll`할 수 없어, spawn을 기다리는 동안 poll을 1 ms로 끊는다. `cl_vm_interrupt`는 신호 처리기에서 불릴 수 있어
    pipe에 쓰지 않는다(전처럼 100 ms 안).
  - `poll`이 실패하면 그 시간을 자고 모든 소켓 fiber를 깨운다. 그러면 각자의 호출이 다시 기다리거나 오류를 받는다.
  - `net`이 소켓을 닫으면 같은 fd를 기다리는 fiber를 깨운다(`@fd_wake`). 번호가 새 소켓에 다시 쓰이기 전에 깨운다.
  - fiber가 소켓을 기다리는 동안 대기 루프가 큐의 spawn 작업을 그 스레드에서 직접 돌리지 않는다. 직접 돌리면 그 작업이
    끝날 때까지 소켓을 못 본다.
- CLI처럼 스스로 완료할 future가 없는 호스트는 `CL_AWAIT` 뒤 자는 대신 `cl_vm_wait(vm, ns)`를 부른다. 소켓이 준비되거나
  spawn이 끝나면 바로 돌아온다. 제 이벤트 루프가 있는 호스트는 `cl_vm_next_timer`(소켓이 있으면 100 ms 이하)로 다시
  부른다.
- 한계:
  - `poll` 배열을 대기마다 새로 만든다(O(n)). 1만 연결이면 kqueue나 epoll이 필요하다(`project_c10k_server_todo.md`).
  - 다른 스레드가 같은 fd를 닫으면 그 스레드는 이 스레드의 대기를 깨우지 못한다(다음 poll의 `POLLNVAL`로 깬다).
  - `scope` 본문의 fiber는 본문이 끝난 뒤 돈다. 그래서 이 블록으로는 같은 listener에서 `accept`하는 fiber N개로
    쓴다. 연결마다 fiber를 더하려면 `s := ^Scope.new()`를 accept하는 fiber에 넘겨 `s.start(f, {move conn})`를 부른다(2026-12-29
    정정, `docs/specs/2026-12-28-networking-plan.md` 2절).

## 규칙 4 구현 (2026-12-08)

- 다음 일은 워커로 넘긴다. fiber 안이면 `(spawn f(args)).await()`로 그 fiber만 기다린다. 인자와 결과가 `str` · `int` ·
  `[]T`라 보낼 수 있다.
  - `http`의 `fetch_raw`(요청 하나 통째로)
  - `net.lookup`: 이름일 때만 넘긴다. 주소는 `parse_ip`로 거르고 스레드에서 바로 한다.
  - `os.Cmd`의 `run` · `read` · `run_status`(`cmd_run`)
- 넘긴 일은 fiber가 취소돼도 끝까지 돈다(Go · tokio `spawn_blocking`과 같다). 시간 제한(`timeout`)이 끝을 정한다.
  프로그램이 끝나면 다른 spawn 스레드처럼 멈춘다.
- stdin(POSIX)은 넘기지 않는다. 워커가 줄을 읽고 fiber가 취소되면 그 줄을 잃기 때문이다. 대신 `_stdin_op`이 기다리지
  않는 모드(op + 16)에서 `CmdFail.would_block`(13)을 주고, fiber는 `@await_fd(0, POLLIN)`으로 기다린 뒤 다시 부른다.
  `read_password`는 터미널 echo를 끈 채 기다려야 해 스레드로 읽는다. Windows 콘솔은 `WSAPoll`할 수 없어 스레드로 읽는다.
- `Trap.wait`는 fiber 안이면 `try_wait`와 `@fiber_sleep(20 ms)`를 되풀이한다. 신호는 20 ms 안에 본다.
- 다음은 넘기지 않았다.
  - 실행 중인 `os.Process`의 메서드: 취소된 fiber의 `Process`가 사라지는데 워커가 그 `CmdProc`을 읽으면 해제 뒤
    사용이다. 파이프 fd를 poll하는 길이 맞고 할 일로 남긴다.
  - 파일: 로컬 디스크 읽기는 짧아 스레드를 건너는 비용이 더 크다(Go는 넘기고 tokio는 `spawn_blocking`). 필요하면
    스크립트가 `spawn`한다.
  - C 함수: 무엇이 막히는지 VM이 모른다.
- `os`는 `time`을 싣지 않아(시작 +1.6 ms) core의 `@in_fiber` · `@await_fd` · `@fiber_sleep` · `@mono_ns`를 부른다. `@`
  함수는 builtin 모듈만 부를 수 있으므로, 새 C API `cl_mod_std(mod)`로 CLI의 `os`를 표준 모듈로 표시한다. `net`과
  `http`는 `time`을 이미 싣고 `time._in_fiber` · `_await_socket`을 쓴다.
- `deny_spawn` 호스트에서 `spawn`은 컴파일 때 막힌다. 하지만 `os` · `net` · `http`는 CLI의 로더만 싣는다. 임베딩
  호스트에는 없다.
- 리뷰(Fable)에서 고친 것:
  - 취소된 fiber의 `@deinit`이 정리로 명령을 돌리면 `await`에서 끝나 정리가 잘렸다(회귀). 취소된 fiber는 기다리지 않기
    때문이다. 이제 `@in_fiber`가 취소된 fiber에서 false를 줘 스레드로 끝까지 기다린다. `time._in_fiber`도 같다.
  - 기다리는 스레드가 큐의 작업(넘긴 명령)을 직접 돌려, 그 작업이 끝날 때까지 다른 fiber가 멈췄다. 이제 fiber 하나만
    기다리고 타이머 · 소켓 대기가 없을 때만 직접 돌린다.
  - `cmd_run`이 워커를 blocking으로 표시하지 않아 동시 명령이 CPU 수 - 1개로 묶였다. 표시한 뒤 fiber 60개의
    `sleep 0.5`가 3.7초에서 0.7초로 줄었다.
  - stdin의 nowait 호출이 다른 스레드가 쥔 잠금을 스레드째 기다렸다. 이제 `tryLock`하고, 실패하면
    `CmdFail.stdin_busy`(14)를 주며 fiber가 10 ms 잔다.
- 남긴 것:
  - 시작 비용이 늘었다. 넘김 경로의 `spawn` 인스턴스는 fiber를 쓰지 않는 스크립트에도 컴파일된다. `os.cmd(...).run()`
    10.7 → 11.3 ms, `http.get` 12.0 → 12.6 ms, `net.connect` 12.6 → 13.2 ms다(ReleaseSafe, hyperfine). `use os`만은
    그대로다. 줄이려면 워커 제출을 Zig 호스트 함수로 옮긴다.
  - fiber 안의 `Trap.wait()`는 다른 fiber가 없어도 초당 50번 깬다. 신호 self-pipe를 `@await_fd`로 기다리면
    없어진다(`Trap`의 `Future`화와 함께).
  - `os`를 표준 모듈로 표시하면 컴파일러가 `os` 호출을 "스크립트를 돌리지 않음"으로 보아 borrow 인자의 런타임 표시를
    뺀다. 그런데 fiber를 멈추는 `os` 호출 동안 다른 fiber의 스크립트가 돈다. `time.sleep`과 `Future.await`에도 있던
    구조이고 메모리 오류는 재현되지 않았다. 멈출 수 있는 builtin 호출을 "스크립트를 돌릴 수 있음"으로 보는 것을 할 일로
    둔다. → 2026-12-08 고침(아래 "빌림 기록").

## 빌림 기록: `#[runs_script]` (2026-12-08, 사용자: "빌림 검사 빈틈부터 진행합시다")

- 재현: 전역 변수 `[]Future[int]`의 `G[0].await()` 도중 다른 fiber가 `G = {}`를 하면 segfault가 났다. 이제 'Cannot
  change `G` while a call or a loop up the stack borrows `G[0]`, ...'로 panic한다.
- 표준 모듈 함수에 `#[runs_script]`를 붙이면, 호출부가 그 호출을 스크립트를 돌리는 호출로 보아 borrow 인자를
  기록한다(`sema_call.funcRunsScript`). fiber를 멈추는 호출과 fiber를 이어 돌리는 호출(`Fiber.resume` · `cancel`)에 모두
  붙인다.
- 표시는 손으로 하되 컴파일러가 맞춘다(`sema_call.checkScriptSite`). 표준 모듈 본문에 `await`, `suspend`, 표시된 함수의
  호출이 있으면 둘러싼 함수도 표시해야 한다.
  - 뿌리는 `@await_`(IR `await_`), `suspend`, 호스트 함수 `@await_any` · `@fibers_wait` · `@scope_wait` ·
    `@fiber_resume`다.
  - 람다와 `@destruct` 인스턴스는 면제한다.
  - 인스턴스화되지 않는 템플릿 본문은 검사되지 않아 이름으로 훑었다(리뷰가 다시 훑음).
  - 스크립트에는 쓸 수 없다.
- 효과 분석(호출 그래프 위 전파)은 택하지 않았다. 표준 모듈 본문은 닿을 때 검사하므로(`lazy_bodies`), 호출부를 검사할 때
  callee 본문이 아직 없다. 선언에 적으면 순서와 무관하다.
- `Scope` 메서드의 receiver를 `&&Scope`에서 `&Scope`로 바꿨다. `join`이 배타 기록을 남기면 fiber가 같은 `^Scope`에
  `start`하는 패턴(`concurrency/scope.cy`)이 막힌다. 상태는 `Ptr` · `^ScopeState`에 있어 공유 borrow로 충분하고, scope
  교체는 panic이 된다. `@scope_join(s &&Scope)`는 `&&`로 둬 `scope |s|` 본문의 `&s` 넘기기를 막는다.
- 곁에 고친 것: `join` 안 fiber가 취소되면 `running`이 남았다(HEAD에도 있음). 이제 `ScopeRunning`의 `@deinit`이
  되돌린다.
- 비용: `File.read`를 `^H` 필드로 300만 번 부르면 +8.7%(호출당 약 35 ns), 지역 변수면 +1.8%다(ReleaseSafe, 리뷰 측정).
  `read_file_bytes`와 `copy_file`은 stdin이 아니라 `File.read_plain`을 써 표시가 퍼지지 않게 했다.
- 남은 구멍이던 findings N-5 · N-6은 2026-12-08에 막았다(사용자 결정, 권장안).
  - N-5는 내장 템플릿 타입 인스턴스의 메서드가 스크립트를 돌리지 않는 호출로 보이던 구멍이다. 이제 타입 인자에 다음 중
    하나가 있을 때만 그 메서드를 스크립트 호출로 본다(`sema_call.instanceRunsScript`). `List[int]` 같은 흔한 호출은
    비용이 없다.
    - 함수 값이나 trait
    - 훅(연산자 · `@` 함수 · `text` · `hash`)을 가진 프로그램의 타입. 필드, choice payload, 중첩 인스턴스 안까지 보고,
      순환 타입은 경로로 끊는다.
  - N-5의 조건은 처음에 프로그램의 타입이면 모두로 했다가, `[2]C`의 `H.arr[1].inc()`(`@index_addr`)가 거짓 panic이라
    좁혔다.
  - N-5의 리뷰는 훅 있는 타입의 `G[0].name = 'z'`도 panic하는 것을 찾았다. borrow를 돌려주는 호출의 기록이 문장 끝까지
    남아 같은 문장의 대입과 충돌했다. 그래서 `scope` 반환 메서드는 기록하지 않는다. 필드 이름 `text` · `hash`를 훅으로
    보던 것(함수 sym만 본다)과, 사용자 템플릿 인스턴스(`Box[str]`)의 자기 훅을 놓치던 것도 고쳤다. 비용 면에서 훅 있는
    `[]K`의 `G[i].n` 읽기는 기록이 붙지 않는다.
  - `M[k]` · `M.get_or_put(k, v)`가 부르는 키의 `hash` · `==`가 `M`을 바꾸는 경우(N-142)는 2026-12-23에 막았다. 기록을
    남기되 맵이 자리를 찾는 동안만 유효하다(`sema_alias.markMapEntry`, `core.cy` `@mark_map_scan`이 크기 0인 기록을
    넣는다). 맵이 버리는 키와 값의 `@deinit`도 그 안에서 돌고, `HashMap`에 준 프로그램의 해시 · 비교 함수도 본다.
  - N-142에는 한계가 남는다. `hash` 안에서 suspend한 fiber가 있으면 다른 맵의 문장도 '찾는 중'으로 보여 거짓 panic이 날
    수 있다(어느 맵의 찾기인지 구분하지 않는다). 결과를 숨은 지역 변수에 담아 기록을 일찍 끝내는 방식은 버렸다.
    `h.m[k].append(f())`가 `f` 앞에서 자리를 찾게 되어 새 구멍이 된다.
  - N-6: `scope` 호출이 돌려준 값을 인자로 넘기면 그 borrow가 기록되지 않던 구멍이다. 이제 그 receiver 자리를 바깥 호출
    동안 기록한다(`sema_alias.scopeReceiver`). 남은 꼴은 구조체 · option · `if` 식에 감싼 span,
    `&G.span()[0]`(`anchorOf`가 호출을 따라가지 않음), `for G.span() |x|`(`markLoop`)다.
  - 곁에 고친 것: `endCallMarks`가 void 결과에 `ir`를 비워 두어, 기록이 붙은 `@set_index`에서 `semaAssignToIndexStmt`가
    segfault를 냈다.

## 할 일

- fiber 안의 `os.Process` 읽기와 기다리기: 파이프 fd를 `@await_fd`로 기다린다(POSIX). Windows는 워커로 넘긴다.
- `Trap`을 `Future`로 만들기(`wait_any`에 신호를 섞기, `project_future_timeout.md`).
- 넘김 경로의 시작 비용(+0.6 ms) 줄이기: 워커 제출을 Zig 호스트 함수로 옮긴다.
