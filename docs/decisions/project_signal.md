# 신호 처리: `os.trap`

2026-12-07. API 빈틈 검토 2순위의 신호 처리기. 지금 CLI는 SIGPIPE만 무시하고, Ctrl-C(SIGINT) · SIGTERM은 기본 동작으로
프로세스를 바로 끝낸다. Cyber에는 `defer` · `try`가 없어 스크립트가 끝나기 전에 임시 파일을 지우거나 상태를 저장할 길이
없다. 서버 루프를 깔끔히 멈추는 것도 같다.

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

콜백을 신호 처리기 안에서 부르는 꼴(Nim, Zig)은 할 수 있는 일이 없다(async-signal-safe). 콜백을 바이트코드 사이에
부르는 꼴(Python)은 VM이 아무 문장 사이에 다른 코드를 끼워 넣어야 하고, 빌림 검사가 보지 못한 별칭이 생긴다.
남는 것은 Go · signal-hook처럼 신호를 "적어 두고 스크립트가 받으러 오는" 꼴이다.

## 결정

- `os.trap(signals) -> Trap`. `Trap`이 살아 있는 동안 그 신호들은 프로세스를 끝내지 않고 적힌다. `Trap`은 `NoCopy`이고,
  버려지면(`@deinit`, panic · 인터럽트의 sweep도) 앞의 동작으로 되돌린다. 셸 `trap`과 이름이 같다.
- 받기:
  - `trap.caught() -> ?Signal`: 기다리지 않고 묻는다. 작업 루프의 한 바퀴마다 부른다.
  - `trap.wait() -> Signal`: 올 때까지 기다린다(`cl_vm_interrupt`에 멈춘다).
  - `trap.wait(timeout Duration) -> ?Signal`: 그 시간까지. "N초마다 일하고 신호면 멈춘다"는 `time.sleep` 대신 이것으로 잔다.
- 신호마다 받은 횟수를 원자 카운터로 센다(처리기는 더하기만 한다). `Trap`은 본 횟수를 기억해 같은 신호를 건 `Trap`이
  여럿이어도 저마다 받는다(Go의 채널 여럿처럼). 처리기는 신호마다 첫 `Trap`이 걸고 마지막이 풀며 앞의 sigaction으로 되돌린다.
- `Signal` enum: `interrupt`(SIGINT), `terminate`(SIGTERM), `hangup`(SIGHUP), `quit`(SIGQUIT), `user1` · `user2`(SIGUSR1 · 2),
  `window_change`(SIGWINCH). SIGKILL · SIGSTOP은 잡을 수 없어 없고, SIGPIPE는 CLI가 이미 무시한다. 이름은 Go `syscall`
  상수의 뜻을 낱말로(`Signal.int`는 정수 타입과 헷갈린다).
- `os.pid() -> int`와 `os.send_signal(pid, signal)`을 더한다(Python `os.getpid` · `os.kill`, Go `Process.Signal`). 테스트가
  자기에게 신호를 보내고, 스크립트가 자식에게 SIGTERM을 보낸다.
- Windows: `interrupt`는 Ctrl-C와 Ctrl-Break(`SetConsoleCtrlHandler`). 나머지 신호는 걸어도 오지 않는다(Go처럼 오류 아님).
  `send_signal`은 `terminate`만 `TerminateProcess`로, 나머지는 `error.Unsupported`. wasm은 신호가 없어 오지 않는다.
- 기본 동작은 그대로다: `Trap`이 없으면 Ctrl-C가 바로 끝낸다. Python식으로 Ctrl-C를 VM 인터럽트로 바꾸는 것은 정리 코드를
  돌릴 `defer`가 없어 얻는 것이 적다.

## 한계

- `Trap`을 건 동안의 `time.sleep` · `net` 받기 · `os.cmd` 기다림은 신호에 깨지 않는다. 신호를 기다리며 자려면 `wait(timeout)`.
- 터미널의 Ctrl-C는 같은 프로세스 그룹의 자식(`os.cmd(...).run()`)에도 간다. 자식은 끝나고 `run`은 `error.ExitStatus`다.
- `Future`와 엮기(`await_any(work, trap)`)는 `Future` 조합기 작업에서 본다.
