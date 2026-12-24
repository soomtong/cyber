# 신호 처리: `os.trap`

2026-12-07. API 빈틈 검토 2순위의 신호 처리기다. 지금 CLI는 SIGPIPE만 무시하고, Ctrl-C(SIGINT)와 SIGTERM은 기본 동작으로
프로세스를 바로 끝낸다. 그러면 `@deinit`도 돌지 않아, 스크립트가 끝나기 전에 임시 파일을 지우거나 상태를 저장할 길이
없다. 서버 루프를 깔끔히 멈출 길도 없다.

정리는 `@deinit`이 맡는다. `@deinit`은 정상 반환과 `!`로 나가는 길에서 돈다. panic에서는 돌지 않고, 타입에 묶이지 않은
`defer` 문은 없다.

## 비교

| | 받는 꼴 | 처리기가 도는 곳 | 기본 동작 되돌리기 |
| --- | --- | --- | --- |
| Python `signal.signal(SIGINT, f)` | 콜백, SIGINT는 기본이 `KeyboardInterrupt` 예외 | 주 스레드, 바이트코드 사이 | `signal.SIG_DFL`을 다시 건다 |
| Go `signal.Notify(ch, os.Interrupt)` | 채널에 신호 값 | 받는 고루틴(`select`로 타이머 · 작업과 함께) | `signal.Stop(ch)` · `Reset` |
| Node `process.on('SIGINT', f)` | 이벤트 처리기 | 이벤트 루프 | `process.off` |
| Deno `Deno.addSignalListener` | 같음 | 같음 | `removeSignalListener` |
| Rust `ctrlc::set_handler(f)` | 콜백(한 번만 걸 수 있음) | 따로 띄운 스레드 | 없음 |
| Rust `signal-hook` | 원자 플래그 등록 · 반복자 | 고르는 쪽 | `unregister` |
| Nim `setControlCHook(proc)` | 콜백(SIGINT만) | 신호 처리기 안 | 없음 |
| Zig std | `posix.sigaction`만 | 신호 처리기 안 | 직접 |
| 셸 `trap 'cmd' INT TERM` | 명령 | 다음 명령 사이 | `trap - INT` |

콜백을 신호 처리기 안에서 부르는 꼴(Nim, Zig)은 할 수 있는 일이 없다(async-signal-safe). 콜백을 바이트코드 사이에 부르는
꼴(Python)은 VM이 아무 문장 사이에나 다른 코드를 끼워 넣어야 하고, borrow 검사가 보지 못한 별칭이 생긴다. 남는 것은 Go와
signal-hook처럼 신호를 "적어 두고 스크립트가 받으러 오는" 꼴이다.

## 결정

- `os.trap(signals) -> Trap`을 둔다. `Trap`이 살아 있는 동안 그 신호들은 프로세스를 끝내지 않고 적힌다. `Trap`은
  `NoCopy`이고, 버려지면 앞의 동작으로 되돌린다. `@deinit`뿐 아니라 panic과 인터럽트의 sweep으로 버려질 때도 그렇다.
  이름은 셸 `trap`과 같다.
- 받기:
  - `trap.try_wait() -> ?Signal`: 기다리지 않고 묻는다. 작업 루프의 한 바퀴마다 부른다. 처음 이름은 `caught()`였다.
  - `trap.wait() -> Signal`: 올 때까지 기다린다(`cl_vm_interrupt`에 멈춘다).
  - `trap.wait(timeout Duration) -> ?Signal`: 그 시간까지 기다린다. "N초마다 일하고 신호면 멈춘다"는 스크립트는
    `time.sleep` 대신 이것으로 잔다. 처음에는 `os`가 `time`을 싣지 않으려고 `wait_ms(ms)`로 두었고, `Duration`을 core로
    옮긴 뒤 바꿨다(`project_io_blocking_model.md`의 이름 규칙).
  - 여러 신호가 와 있으면 case 순서(`interrupt` 먼저)로 준다. 도착 순서는 원자 카운터로 알 수 없다.
- 신호마다 받은 횟수를 원자 카운터로 센다. 처리기는 더하기만 한다. `Trap`은 본 횟수를 기억하므로, 같은 신호를 건
  `Trap`이 여럿이어도 저마다 받는다(Go의 채널 여럿처럼). 처리기는 신호마다 첫 `Trap`이 걸고, 마지막 `Trap`이 풀며 앞의
  sigaction으로 되돌린다.
- `Signal` enum의 case는 `interrupt`(SIGINT), `terminate`(SIGTERM), `hangup`(SIGHUP), `quit`(SIGQUIT), `user1` ·
  `user2`(SIGUSR1 · 2), `window_change`(SIGWINCH)다. SIGKILL과 SIGSTOP은 잡을 수 없어 없고, SIGPIPE는 CLI가 이미
  무시한다. 이름은 Go `syscall` 상수의 뜻을 낱말로 옮겼다(`Signal.int`는 정수 타입과 헷갈린다).
- `os.pid() -> int`와 `os.send_signal(pid, signal)`을 더한다(Python `os.getpid` · `os.kill`, Go `Process.Signal`).
  테스트가 자기에게 신호를 보내고, 스크립트가 자식에게 SIGTERM을 보내는 데 쓴다.
- Windows에서 `interrupt`는 Ctrl-C와 Ctrl-Break다(`SetConsoleCtrlHandler`). 나머지 신호는 걸어도 오지 않는다(Go처럼 오류
  아님). `send_signal`은 `terminate`만 `TerminateProcess`로 처리하고, 나머지는 `error.Unsupported`다. wasm은 신호가 없어
  오지 않는다.
- 기본 동작은 그대로다. `Trap`이 없으면 Ctrl-C가 바로 끝낸다. Python식으로 Ctrl-C를 VM 인터럽트로 바꾸는 것은 얻는 것이
  적다. 인터럽트는 panic처럼 스택을 끊고, 그 길에서는 `@deinit`이 돌지 않으며 `finally`나 `defer`도 없다. `Trap`을 보고
  루프를 정상으로 빠져나가면 `@deinit`이 모두 돈다.
- 처리기는 `SA_RESTART`로 건다. 그래서 신호가 와도 읽기나 기다림이 `EINTR`로 실패하지 않는다. panic이나 인터럽트가
  `@deinit` 없이 `Trap`을 치우면 VM cleanup이 처리기를 푼다.
## 한계

- `Trap`을 건 동안의 `time.sleep`, `net` 받기, stdin 읽기, `os.cmd` 기다림은 신호에 깨지 않는다(`SA_RESTART`). 신호를
  기다리며 자려면 `wait(timeout)`을 쓴다.
- `interrupt`를 건 채 `os.read_password`를 부르면 Ctrl-C가 끝내지 않고, echo는 줄을 다 읽은 뒤 돌아온다. 전에는 비밀번호
  읽기의 처리기가 Trap을 넘어 프로세스를 끝냈다.
- 시작 때 무시되던 신호(`nohup`의 SIGHUP)도 Trap이 받는다. Go와 같고 셸과 다르다.
- spawn 스레드에서 panic한 Trap의 처리기는 VM이 끝날 때까지 남는다. VM cleanup은 main sweep과 VM 끝에만 돈다(`Process`와
  같은 구조).
- `send_signal`은 `pid`가 1 ~ 2^31 - 1일 때만 받는다. POSIX `kill`의 0 · 음수(프로세스 그룹)는 열지 않는다.
- `Trap.wait()`가 `cl_vm_interrupt`에 멈추는 것은 코드로만 확인했다. lib 테스트의 기본 로더에는 `os`가 없다.
- 터미널의 Ctrl-C는 같은 프로세스 그룹의 자식(`os.cmd(...).run()`)에도 간다. 자식은 끝나고 `run`은 `error.ExitStatus`다.
- `Future`와 엮기(`await_any(work, trap)`)는 `Future` 조합기 작업에서 본다.
