# 기다리는 API의 모델: 동기 꼴 하나, 동시성은 부르는 쪽이

2026-12-07. 물음: Cyber는 blocking API와 non-blocking API를 둘 다 갖추는가, 동기 · 비동기 API가 섞이는가. I/O API는
비동기 꼴이 흔히 선호된다(성능, Node.js의 영향).

## 비교

비동기 꼴이 선호되는 까닭은 한 번의 호출이 빨라서가 아니라 기다리는 쪽을 싸게 많이 두기 위해서다(동시성 밀도). 스레드
하나가 수 MiB 스택과 커널 문맥을 쓰니, 연결 만 개를 스레드 만 개로 기다릴 수 없다. 이것을 어떻게 푸느냐로 갈린다.

| 언어 | 꼴 | 까닭 |
| --- | --- | --- |
| Node.js | 콜백 → Promise → `async`/`await`, 동기 짝(`readFileSync`) | JS가 스레드 하나라 기다리면 모두 멈춘다 |
| Python | `def`와 `async def`가 갈림, `asyncio` 짝 라이브러리 | GIL, 스레드가 비싸다. 함수 색이 퍼진다 |
| Rust | `async fn` + 런타임(tokio), `spawn_blocking` | 런타임 없는 언어라 상태 기계를 컴파일러가 만든다 |
| Go | 동기 꼴 하나, goroutine이 기다림을 숨긴다 | 런타임이 netpoller로 goroutine만 재운다 |
| Java Loom | 동기 꼴 하나, 가상 스레드 | 옛 API를 그대로 두고 밑을 바꿨다 |
| Zig 0.15+ `std.Io` | 동기 꼴 하나, `Io` 구현이 스레드 · 이벤트 루프를 고른다 | 함수 색 없이 고르게 |

색이 갈린 언어(Node · Python · Rust)는 같은 일에 두 API가 생기고 `async`가 호출 사슬 위로 퍼진다. Cyber의 fiber 설계
(`docs/specs/2026-11-03-generator-and-fiber-coexistence.md`)는 이미 Go · Loom 쪽이다: `await` · `time.sleep`은 fiber
안에서 fiber만 멈춘다.

## 결정: 다섯 규칙

1. 일 하나에 동기 꼴 함수 하나. `async` 키워드, `_async` 짝, 콜백 API를 두지 않는다. `net.connect`, `http.get`,
   `os.read_file`은 값을 돌려줄 때까지 기다리는 함수다.
2. 동시성은 부르는 쪽이 고른다: `spawn f()`(스레드), `scope` · `fiber`(한 스레드의 fiber), `Future`(`await`,
   `Future.await_all`, `Future.wait_any`, `time.await_timeout`). 함수 쪽에는 표시가 없다.
3. 기다림은 한 길로, 맥락에 따라 다르게 논다.
   - 스레드: OS 대기를 100 ms씩 끊어 interrupt를 본다(`project_net_stop_waits.md`, 됨).
   - fiber: 그 fiber만 멈추고 스레드의 poller가 준비된 fd에서 깨운다(할 일). 길목은 `net.cy`의 `wait_until` ·
     `win_wait_until` 하나다: 소켓이 모두 non-blocking이라 EAGAIN에서 fiber를 내려놓으면 된다.
   - 호스트가 돌리는 루트: `CL_AWAIT`로 호스트에 돌려준다.
4. 멈출 수 없는 호출(getaddrinfo, `os.cmd`의 기다림, 파일 읽기, FFI)은 fiber 안에서 워커 풀로 넘긴다(할 일). 표시는 이미
   있는 `c.blocking_begin` · `end`다. Go의 entersyscall, tokio의 `spawn_blocking`과 같다.
5. 이름.
   - 기다리는 것은 맨 동사: `recv`, `accept`, `wait`, `await`.
   - 기다리지 않는 것은 `try_` 접두사에 `?T`: `try_wait() -> ?Signal`. 없으면 `none`이고 오류가 아니다.
   - 시간 제한은 `Duration`: `wait(timeout)` 겹침, `set_timeout(d)`, 옵션의 `timeout` 필드. 넘으면 `error.TimedOut` 또는
     `none`(기다린 결과가 옵션인 꼴). `_ms` 정수 함수를 두지 않는다.

## 섞이는 경우

규칙 1 · 2로 API는 섞이지 않는다. 섞이는 것은 맥락이다.

| 부르는 곳 | `time.sleep` · `await` | `net` · `http` | `os.cmd` · 파일 · stdin |
| --- | --- | --- | --- |
| 메인 스레드 | 스레드가 잔다 | 스레드가 잔다(100 ms씩) | 스레드가 잔다 |
| spawn 스레드 | 스레드가 잔다 | 스레드가 잔다(100 ms씩) | 스레드가 잔다 |
| fiber | fiber만 | fiber만(규칙 3) | 지금은 스레드 전체(규칙 4 할 일) |

fiber 안의 `net`이 스레드를 막는 것이 남은 구멍이다. 같은 코드를 fiber로 옮겨도 틀리지는 않고 느릴 뿐이다(함수 색이 없어
고칠 때 부르는 쪽이 바뀌지 않는다).

## 이번에 고친 것

- `os.Trap.caught()` → `try_wait()`, `Trap.wait_ms(ms)` → `wait(timeout Duration)`(규칙 5). `wait()`와 겹친다. 밀리초로
  올림, 0 이하는 기다리지 않는다.
- `Duration`을 core로 옮겼다. `os`가 `Duration`을 받으려고 `time`을 실으면 시작이 1.6 ms 늘기 때문이다(`use os` 8.6 ms →
  10.2 ms, ReleaseSafe, hyperfine). `time.Duration`은 `type Duration = core.Duration` 별칭이라 쓰는 쪽은 그대로다.
  - 메서드(`secs` · `millis` · 연산자 · `round` · `format` 등)는 core에, 만드는 함수(`time.seconds` 등)와
    `parse_duration`은 `time`에 둔다. `time`은 비공개 필드 대신 `_duration(sec, nsec)` · `d._sec()` · `d._nsec()`을 쓴다
    (`_` 이름은 `docs/api.json`에 나오지 않는다).
  - `Display`가 vtable로 `format`에 닿아 core의 lazy body에서도 그 본문이 모든 스크립트마다 검사됐다(`print(1)` +0.4 ms,
    +0.4 MiB). `format`의 본문을 Zig(`core.zig`의 `durFormat`)로 옮겨 +0.2 ms로 줄였다. 출력은 같다.
  - `Scope.timeout` · `cancel_after`가 `%D`와 `type.name(D) != 'Duration'` 검사 대신 `Duration`을 받는다. 오류가 core 안
    대신 부르는 줄을 가리킨다.

- 2026-12-08 `os.Cmd.timeout_ms(ms)` → `timeout(d Duration)`(규칙 5, 사용자 승인).

## 규칙 3 구현 (2026-12-08)

- `net.cy`의 `wait_until` · `win_wait_until`이 fiber 안이면 `time._await_socket(fd, events, end)`로 간다. 이것은
  `Future(void)`를 core `@fd_wait`로 스레드의 `fd_waits`(future → fd, events)에 걸고 `await`한다(시간 제한은
  `await_timeout`). `net`은 builtin 모듈이 아니라 `@` 함수를 못 불러 `time`(builtin, `net`이 이미 싣는다)에 `_` 이름으로 뒀다.
- `fiber_wait.zig`:
  - 소켓 future는 타이머처럼 스레드가 스스로 완료한다(`isTimer`가 둘 다 센다). 호스트에 넘기지 않는다.
  - 다음 깨움은 소켓이 있으면 100 ms 안이다.
  - 자는 자리(`waitTimer`, 새 `waitProgress`)가 futex 대신 `poll`(Windows `WSAPoll`)을 한다.
  - 돌 fiber가 있는 스레드는 `fireTimers`에서 1 ms마다 `poll(0)`으로 본다(바쁜 fiber가 소켓 fiber를 굶기지 않게).
  - spawn이 끝나면 `poll`을 바로 깨운다. POSIX는 스레드마다 wake pipe를 두고 `notifyProgress`가 쓴다
    (`wakePollers`, 등록은 poll하는 동안만). Windows는 pipe를 `WSAPoll`할 수 없어 spawn을 기다리는 동안 poll을 1 ms로
    끊는다. `cl_vm_interrupt`는 신호 처리기에서 불릴 수 있어 pipe에 쓰지 않는다(전처럼 100 ms 안).
  - `poll`이 실패하면 그 시간을 자고 모든 소켓 fiber를 깨워 각자의 호출이 다시 기다리거나 오류를 받게 한다.
  - `net`이 소켓을 닫으면 같은 fd를 기다리는 fiber를 깨운다(`@fd_wake`). 번호가 새 소켓에 다시 쓰이기 전에 깨운다.
  - fiber가 소켓을 기다리는 동안 대기 루프가 큐의 spawn 작업을 그 스레드에서 직접 돌리지 않는다. 직접 돌리면 그 작업이
    끝날 때까지 소켓을 못 본다.
- 호스트: CLI처럼 스스로 완료할 future가 없는 호스트는 `CL_AWAIT` 뒤 자는 대신 `cl_vm_wait(vm, ns)`를 부른다. 소켓이
  준비되거나 spawn이 끝나면 바로 돌아온다. 제 이벤트 루프가 있는 호스트는 `cl_vm_next_timer`(소켓이 있으면 100 ms 이하)로
  다시 부른다.
- 한계:
  - `poll` 배열을 대기마다 새로 만든다(O(n)). 1만 연결이면 kqueue · epoll이 필요하다(`project_c10k_server_todo.md`).
  - 다른 스레드가 같은 fd를 닫으면 그 스레드는 이 스레드의 대기를 깨우지 못한다(다음 poll의 `POLLNVAL`로 깬다).
  - `scope` 본문의 fiber는 본문이 끝난 뒤 돌아, 연결마다 fiber를 더하는 서버는 아직 쓸 수 없다. 같은 listener에서
    `accept`하는 fiber N개로 쓴다.

## 할 일

- 규칙 4: fiber 안의 막히는 호출을 워커 풀로. `http`는 이미 `io.concurrent`로 VM 스레드가 따로 기다린다.
- `Trap`을 `Future`로(`wait_any`에 신호를 섞기, `project_future_timeout.md`).
