# `os.Cmd.start_pty`: 의사 터미널로 프로그램 띄우기

2027-01-02. 계획 `docs/specs/2026-12-31-std-node-bun-plan.md` 4.7. 사용자 결정: PTY 실행은 std `os`에 내장, `expect` 같은
대화 자동화 · VT 화면 에뮬레이션 · 녹화는 나중에 공식 패키지로.

## 비교

| | 위치 | 모양 |
| --- | --- | --- |
| Python | stdlib `pty`(Unix만), `os.openpty` | `pty.fork()` · `pty.spawn(argv)`, 창 크기는 `fcntl.ioctl(TIOCSWINSZ)`. `pexpect`(서드파티)가 `spawn(cmd, dimensions=)` · `expect` · `setwinsize` |
| Node | 코어에 없음, `node-pty` 네이티브 애드온 | `spawn(file, args, {name, cols, rows, cwd, env})`, `onData` · `write` · `resize` · `kill` · `onExit`, Windows는 ConPTY |
| Bun | `Bun.spawn`의 `terminal` 옵션(기억 기준) | `{cols, rows, data(term, bytes)}` 콜백, `terminal.write` · `resize` |
| Rust | `portable-pty`(wezterm) | `openpty(PtySize)` → `slave.spawn_command(CommandBuilder)`, `try_clone_reader` · `take_writer` · `resize`, `child.wait` · `kill` |
| Go | `creack/pty` | `pty.Start(cmd)` · `StartWithSize` · `Setsize`, 돌려받는 것은 `*os.File` |
| Zig · Nim | std에 없음 | `openpty` · `forkpty`를 직접 부른다 |
| Perl | `IO::Pty` · `Expect`(CPAN) | `Expect->spawn`, `expect(timeout, pattern)` |

공통점: 띄우기 · 읽기 · 쓰기 · 창 크기 · 기다리기 · 죽이기가 한 묶음이고, `expect`는 그 위의 별도 층이다. 다들 바깥에 두는
이유는 플랫폼별 네이티브 코드인데, Cyber는 프로세스 생성이 이미 std `os` 안(`os.zig`)에 있어 그 비용이 작다.

## 결정

1. 입구는 `Cmd`의 시작 메서드다: `os.cmd(args).dir(d).env(k, v).timeout(t).start_pty({cols: 100, rows: 30})` →
   `os.Pty`. `start` · `detach`와 같은 줄에 놓여 `dir` · `env` · `timeout`을 그대로 쓴다. 이름을 `pty`가 아니라
   `start_pty`로 한 것은 `pipe` · `dir` 같은 빌더 메서드와 구별하려고다. 인자 없는 `start_pty()`는 80x24.
2. 단계는 하나만 받는다. `pipe`로 이은 명령, `stdin` · `stdin_file`, `stdout_file` · `stdout_append`, `stderr_file` ·
   `stderr_append` · `stderr_to_stdout`은 `error.InvalidArgument`: 터미널이 stdin · stdout · stderr 셋을 다 맡는다.
3. 터미널 기본값은 손대지 않는다. 입력은 되울리고(echo) 출력의 `\n`은 `\r\n`이 된다. stdout과 stderr는 한 흐름이다.
   문서에 적고, 시험도 그대로 기대한다.
4. `TERM`은 `xterm-256color`로 준다. 이 프로세스의 `TERM`이 아니라 이 PTY가 자식의 터미널이기 때문이다(`node-pty`의
   `name`, wezterm과 같은 생각). `env('TERM', ...)`로 바꾼다. 나머지 환경은 `os.cmd`처럼 지금 이 프로세스의 것.
5. `read()`는 줄이 아니라 온 만큼(최대 64 KiB)을 준다. 프롬프트는 줄바꿈 없이 오기 때문이다. 끝이면 `none`: Linux의
   `EIO`와 macOS의 0바이트를 같게 본다. Linux는 자손이 slave를 쥐고 있으면 그것까지 닫혀야 끝이고(파이프와 같다),
   macOS는 세션 리더가 끝나면 터미널을 회수해 바로 끝난다(리뷰가 확인).
   `read(d)`는 `d` 동안 아무것도 안 오면 `''`을 준다. `expect`를 패키지로 짜는 데 필요한 최소한이다. `read_all()`은
   끝까지 모으고 10 MiB를 넘으면 `error.TooBig`(`Process`와 같다).
6. `write(text)`는 다 쓸 때까지 기다린다. 자리를 기다리는 동안 master를 읽어 `Pty` 안 대기 버퍼(10 MiB, 넘으면
   `error.TooBig`)에 쌓고 다음 `read`가 그것부터 준다. 안 그러면 echo와 출력이 터미널을 채워 macOS에서는 1~2 KiB
   입력에도 영원히 멈춘다(리뷰 재현). 자식이 끝난 뒤의 쓰기는 `error.BrokenPipe`. 입력 끝은 메서드를 두지 않고
   `'\x04'`(Ctrl-D, 정규 모드의 줄 머리에서)를 쓰라고 적는다. 터미널에는 파이프의 반쪽 닫기가 없다.
7. `resize(cols, rows)`: `TIOCSWINSZ`, 커널이 전경 프로세스 그룹에 `SIGWINCH`를 보낸다. 1..65535 밖은
   `error.InvalidArgument`.
8. `wait()` · `wait_code()`는 `Process`처럼 읽지 않은 출력을 읽어 버리며 기다린다. 자식이 꽉 찬 터미널 버퍼에 막히지
   않게 하려는 것이다. 출력이 끝났는데 자손이 slave를 쥐고 있어도 직속 자식이 끝나면 돌아온다. 코드는 종료 코드,
   신호면 128 + 번호. `wait`는 0이 아니면 `error.ExitStatus`.
9. 정리: `kill()`은 프로세스 그룹에 `SIGKILL`(자식은 `setsid`로 새 세션 · 그룹의 우두머리다). 값이 사라질 때(패닉 ·
   VM 끝 · `cl_vm_interrupt` 포함, `C.thread_add_cleanup`) 아직 돌면 master를 닫아 hangup을 보내고, 그룹에
   `SIGKILL`을 보내고, 거둔다. 세션의 다른 그룹(셸의 작업 제어)은 hangup의 `SIGHUP`이 맡는다. `Process`의 "값이 사라지면
   멈춘다"와 같은 약속이다.
10. 시간 제한: `timeout(d)`는 `start_pty`부터 센다. 넘으면 다음 `read` · `write` · `wait`가 자식을 죽이고
    `error.TimedOut`을 낸다(`Process`와 같다).
11. fiber: 기다림은 `net`처럼 fiber만 멈춘다(`@fd_wait`). fiber 밖에서는 100 ms 조각으로 기다려 VM 정지 요청을 본다.
12. 자식은 모든 신호를 막은 채 disposition을 `SIG_DFL`로 되돌리고 마스크를 비운다. 백그라운드 셸 작업(SIGINT
    무시)이나 `nohup`(SIGHUP 무시)에서 띄워도 Ctrl-C · hangup이 먹게 하려는 것이다(node-pty와 같다). slave와 errno
    파이프는 0..2면 3 이상으로 옮긴다(stdio를 닫은 임베딩 호스트). Linux는 errno 파이프를 `pipe2(O_CLOEXEC)`로 연다.
    다른 대기자가 먼저 거두면(`ECHILD`) `wait`는 `error.Unknown`이고 pid에 신호를 보내지 않는다.
13. 보안 리뷰 뒤: 신호는 `stopProgram`을 거친다. 아직 거두지 않은 자식이면(끝났어도 좀비가 pid와 그룹 id를 잡고 있어
    재사용될 수 없다) `waitid(WNOWAIT)`로 거두지 않고 보고, `ECHILD`면 `lost`로 두고 신호를 보내지 않으며, 아니면
    그룹에 `SIGKILL`을 보낸다. 끝난 프로그램이 그룹에 남긴 자손도 멈추고, 코드는 나중에 거둘 때 얻는다. 시간 제한은 프로그램이 거둬졌어도
    출력이 끝나기 전에는 살아 있다(남은 자손의 출력). `wait_code`의 마지막 버리기는 10 MiB까지. 대기 버퍼는 drain마다
    읽은 앞부분을 지워 목록 길이가 상한을 넘지 않는다.
14. 구현: `std.process.spawn`에는 `setsid` · `TIOCSCTTY` 훅이 없어 `os_pty.zig`가 직접 fork · exec한다. fork 전에
    argv · envp · 경로를 다 만들고(자식은 async-signal-safe 호출만), `/dev/ptmx`와 slave를 `O_CLOEXEC`로 부모에서
    연다. 자식은 신호 마스크를 비우고 `setsid` → `ioctl(TIOCSCTTY)` → `dup2` 0 · 1 · 2 → `chdir` → `execve`, 실패하면
    `O_CLOEXEC` 파이프로 errno를 알린다. 프로그램 찾기는 `os.cmd`의 `findProgram`(지금의 `PATH`)을 같이 쓴다.
15. Windows는 ConPTY(`os_pty_windows.zig`, 2027-01-02). `CreatePseudoConsole` · `ResizePseudoConsole` ·
    `ClosePseudoConsole`은 `GetProcAddress`로 찾아 1809 전 Windows는 `error.Unsupported`. 익명 파이프는 기다릴 수 없어
    읽기 스레드가 출력을 버퍼(10 MiB에서 멈춤)에 쌓고, 이벤트로 읽기를 깨운다. 출력 파이프는 프로그램이 끝나도 콘솔
    호스트가 쥐고 있어서, 프로그램이 끝나고 버퍼가 비면 `ClosePseudoConsole`로 닫아 끝을 만든다(옛 Windows는 출력이
    읽힐 때까지 닫기가 기다리므로 읽기 스레드가 도는 동안 닫는다). 표준 핸들은 넘기지 않는다(`STARTF_USESTDHANDLES`에
    빈 핸들: 리디렉션된 이 프로세스의 핸들을 자식이 잡지 않게). 명령줄은 Zig `spawn`과 같은 규칙으로 만들고, 배치
    파일은 `cmd.exe`의 분해 규칙 때문에 거절한다(`error.InvalidArgument`). `kill`은 `TerminateProcess(1)`, 크기는
    `COORD` 한도 32767. fiber에는 기다릴 fd가 없어 10 ms마다 본다. 쓰기는 한 번에 4 KiB로 사이마다 시간 제한 · 정지
    요청을 본다. 콘솔 호스트는 입력을 늘 읽고, 막히는 것은 출력 버퍼(10 MiB)가 찼을 때뿐이라 그때의 쓰기는
    `error.TooBig`(보안 리뷰 지적). Fable 리뷰 반영: 닫는 중에는
    읽기 스레드가 상한에서 기다리지 않고 넘치는 것을 버린다(아니면 옛 Windows의 `ClosePseudoConsole`이나 join이 영구
    대기). 0바이트 읽기는 끝이 아니고, 메모리 부족은 청크를 버리고 계속 읽는다. 끝난 뒤 쓰기는 `error.BrokenPipe`.
    확장자 없는 경로는 `PATHEXT`로 찾고 상대 경로는 `dir` 기준(POSIX와 같게).
    Windows PC에서 확인(2027-01-02): PowerShell · `cmd` · cyber REPL의 프롬프트와 입력, 한글 입출력, `resize`가
    `$Host.UI.RawUI.WindowSize`에 닿음, `Pty`가 사라지거나 시간 제한 · `kill` 때 손자 프로세스(`cmd` 아래 `ping`)까지
    끝남, fiber에서 그 fiber만 기다림. 고친 것: Ctrl-C를 무시하게 띄워진 프로세스(`ConsoleFlags` 비트 0, 새 프로세스
    그룹이나 `SetConsoleCtrlHandler(NULL, TRUE)` 아래)의 자식은 그 플래그를 물려받아 `'\x03'`이 닿지 않았다. POSIX가
    자식의 시그널을 기본값으로 되돌리듯, `CreateProcessW` 동안만 `SetConsoleCtrlHandler(NULL, FALSE)`로 끄고 다시 켠다(락
    아래; 그 사이 이 프로세스가 띄우는 다른 프로그램도 플래그 없이 뜬다). 그 사이 이 프로세스에 온 Ctrl-C는 먼저 건
    핸들러가 삼킨다(Fable 리뷰: 안 그러면 cyber가 꺼지거나 `os.trap`이 interrupt를 센다; 핸들러는 물려지지 않는다).
16. 패키지로 미룬 것: `expect(pattern)` · `sendline` 같은 대화 자동화, VT 파서와 화면 버퍼, 녹화(asciicast), raw 모드
    토글(`termios`).
