# `os.cmd`: 명령을 값으로 (2026-11-24)

## 배경

외부 프로그램을 돌리는 길은 `os.exec(args) -> ExecResult{out, err, code}` 하나였다. 인자 목록을 받아 shell 없이 실행하는
것은 옳았지만 나머지가 없었다.

- stdin을 줄 수 없고, 파이프로 이을 수 없고, 작업 디렉터리와 환경 변수를 정할 수 없다. 파이프가 필요하면
  `os.exec({'/bin/bash', '-c', '... | ...'})`로 shell에 문자열을 넘겨야 했다. 인용과 주입 문제가 그대로 돌아온다.
- 0이 아닌 종료 코드는 `code` 필드에만 담긴다. 확인을 빼먹으면 조용히 지나간다.
- 시작하지 못한 프로그램(없는 이름)은 오류 값이 아니라 `panic: FileNotFound`였다. 스크립트가 받을 수 없다.

Julia 검토(`docs/study/11-design-principles-review.md` 3.3.4 · 3.4 A)가 Julia의 `Cmd` · `pipeline`에서 원칙 넷을 뽑았다.

- 명령은 문자열이 아니라 값이다.
- shell을 거치지 않는다.
- 파이프와 리다이렉션은 값의 조립이다.
- 실패한 종료는 기본이 오류다.

## 결정 (사용자, 2026-11-24: "A의 os.cmd도 넣자")

검토 3.7의 1번이 두 가지를 남겼다. 실패한 종료를 기본 오류로 할지와, 파이프의 어느 쪽 실패를 올릴지다. 둘 다 검토의
권고대로 정했다. 사용자가 따로 고르지 않은 항목이라 아래 "정한 것"에 이유와 함께 적는다. 바꾸려면 여기부터 고친다.

### API (`src/std/os.cy`)

~~~cy
use os

branch := os.cmd({'git', 'rev-parse', '--abbrev-ref', 'HEAD'}).read()!.trim()
top := os.cmd({'du', '-sk', dir}).pipe(os.cmd({'sort', '-rn'})).read()!
os.cmd({'make', 'test'}).dir('build').env('CI', '1').run()!
res := os.cmd({'grep', '-c', 'TODO'}).stdin(text).run_status()!
if res.code != 0:
    eprint(res.err)
~~~

| 함수 | 뜻 |
| --- | --- |
| `os.cmd(args AsSpan[str]) -> Cmd` | `args[0]`을 나머지 인자로 실행하는 명령. 아무것도 시작하지 않는다 |
| `Cmd.pipe(next Cmd) -> Cmd` | 이 명령의 stdout을 `next`의 stdin에 잇는다 |
| `Cmd.dir(path str) -> Cmd` | 지금까지의 모든 단계의 작업 디렉터리 |
| `Cmd.env(name str, value str) -> Cmd` | 지금까지의 모든 단계에 환경 변수 하나. 나머지는 이 프로세스의 환경 |
| `Cmd.stdin(text str) -> Cmd` | 첫 단계의 stdin으로 줄 글 |
| `Cmd.run() -> !void` | 실행하고 기다린다. stdout · stderr는 이 프로세스의 것 |
| `Cmd.read() -> !str` | 마지막 단계의 stdout을 돌려준다. stderr는 이 프로세스의 것 |
| `Cmd.run_status() -> !ExecResult` | stdout, 모든 단계의 stderr, 종료 코드. 0이 아닌 코드는 오류가 아니다 |

### 정한 것

1. `Cmd`는 복사되는 값이다(`NoCopy`가 아니다). 명령은 자원이 아니라 설명이기 때문이다. 메서드는 새 `Cmd`를 돌려주고 받는
   쪽을 바꾸지 않는다. 같은 `Cmd`를 여러 번 실행할 수 있다. 필드는 모듈 밖에서 보이지 않는다(`-stages`, `-in_io`, `-in`,
   `-out_io`, `-out`, `-limit_ms`).
2. 실패한 종료는 `run` · `read`에서 `error.ExitStatus`다. Julia는 예외를 던지지만 사이버에서는 `!T`라서 호출마다 `!`가
   보인다. 종료 코드나 stderr가 필요하면 `run_status`를 쓴다. `error`에 payload가
   없으므로(`project_planned_features.md`) 코드를 오류에 실어 보내지 않는다.
3. 파이프라인은 어느 단계든 실패하면 실패다(bash `pipefail`). `run_status`의 `code`는 실패한 단계 가운데 마지막 것의
   코드이고, 모두 성공이면 0이다. 신호로 끝난 단계의 코드는 128 + 신호 번호다(shell의 관례. `kill -9`는 137).
4. 마지막이 아닌 단계가 `SIGPIPE`로 끝나면 성공으로 본다. `yes | head -1`의 `yes`는 할 일을 다 한 것이다. 이 규칙으로
   `pipefail`의 잘 알려진 불편을 피한다. Julia도 `SIGPIPE`로 끝난 프로세스를 성공으로 본다(일반 지식, 이번에 원문을
   확인하지 않았다).
5. 표준 스트림:

   | | stdin (첫 단계) | stdout (마지막 단계) | stderr (모든 단계) |
   | --- | --- | --- | --- |
   | `run` | 이 프로세스의 것 | 이 프로세스의 것 | 이 프로세스의 것 |
   | `read` | 빈 입력 | 잡는다 | 이 프로세스의 것 |
   | `run_status` | 빈 입력 | 잡는다 | 잡는다(단계 순서로 이어 붙임) |

   `stdin(text)`를 주면 어느 것이든 그 글이 입력이다. `run`은 Rust의 `status()`, `run_status`는 `output()`과 같은
   기본값이다. `read`가 stderr를 잡지 않는 것은 Julia의 `read(cmd, String)`과 같다. 실패한 이유가 사용자에게 바로
   보인다.
6. 시작하지 못한 프로그램은 오류 값이다. 이름은 OS 오류의 표준 어휘(`project_os_error_names.md`)다. 어느 단계가 시작하지
   못하면 이미 시작한 단계는 끝낸다.
   - `error.NotFound`: 없는 프로그램, 없는 작업 디렉터리.
   - `error.InvalidArgument`: 빈 인자 목록, 빈 프로그램 이름, NUL이 든 인자, `=`이 든 환경 변수 이름, 17단계 이상.
   - 그 밖에 `error.PermissionDenied` · `error.NotADirectory` · `error.IsADirectory` · `error.TooManyOpenFiles` ·
     `error.OutOfMemory` · `error.Unknown`이 있다.
7. 잡는 출력은 stdout 10 MiB, stderr(모든 단계 합) 10 MiB까지다. 넘으면 `error.TooBig`이고 프로그램은 끝낸다.
   `os.exec`의 한도와 같다. `yes`처럼 끝없이 쓰는 프로그램이 메모리를 채우지 못하게 한다.
8. 단계는 16개까지다. 넘으면 `error.InvalidArgument`다.
9. 자식은 실행 시점의 이 프로세스 환경을 받는다. `os.set_env`로 바꾼 것도 보인다(아래 "함께 고친 결함").
10. 잡은 출력은 UTF-8을 검증하지 않고 `str`로 돌려준다(`os.exec` · `str(bytes)`와 같다, `project_str_from_utf8.md`).
11. `os.exec`는 그대로 둔다. 반환 타입(`ExecResult`, 결과가 아님)과 시작 실패가 panic인 것을 바꾸면 기존 스크립트가
    깨진다. 문서 주석의 "Runs a shell command"는 사실과 달라 고쳤다. 새 코드는 `os.cmd`를 쓴다.

    2026-11-25에 반환 타입과 panic은 그대로 두고 구현을 `os.cmd(args).launch(2)`(`run_status`)로 옮겼다(사용자: "4번").
    이제 `cl_vm_interrupt`가 닿는다. 호스트 함수 `_exec`를 지웠다. 깨지는 변경이 둘 있다.
    - 신호로 끝난 프로그램의 `code`가 -1에서 128 + 신호 번호로 바뀌었다.
    - 시작 실패의 panic 문구가 Zig 오류 이름(`FileNotFound`)에서 OS 오류 표준 이름(`error.NotFound`)으로 바뀌었다.

### 가져오지 않은 것

- 백틱 문법과 보간. 사이버의 백틱은 raw 문자열이다. 인자 목록은 slice 연산으로 만든다(`[]str{'grep', pat} + files`).
- 단계별 stdin 글. 파이프 뒤 단계의 stdin은 파이프라 뜻이 없다.

처음에 가져오지 않았다가 2026-11-25에 넣은 것도 있다.

- 파일 리다이렉션, 실행 중 중단, 시간 제한(아래 "시간 제한 · 중단 · 파일 리다이렉션").
- 줄 단위 스트리밍(아래 "줄 단위 스트리밍").
- stderr를 stdout에 합치기(`2>&1`)와 detach(아래 "`2>&1` · detach · pid").

## 구현

- `os.cy`: 타입은 `Cmd{-stages []CmdStage, -in_io, -in, -out_io, -out, -limit_ms}`와 비공개
  `CmdStage{args, dir, env, err_io, err}`다. 실행 메서드는 `launch(mode)`에서 단계들을 평평한 span 일곱(`args`,
  `counts`, `dirs`, `envs`, `errs`, `texts`, `opts`)과 `mode`로 풀어 `#[bind] _cmd_run`에 넘긴다. 호스트는
  `CmdRaw{out, err, code, fail}`을 돌려주고 `cmd_error`가 `fail`을 오류 이름으로 바꾼다. Zig 오류는 `zErrFunc`가
  panic으로 바꾸므로 값으로 돌려줄 길이 이것뿐이다.
- `os.zig` `cmdRun` · `cmdRunPipeline`:
  - `std.process.spawn`을 단계마다 부른다. 앞 단계의 stdout은 `.pipe`이고 다음 단계의 stdin은
    `.{ .file = 앞 단계.stdout }`이다. 넘긴 뒤에는 부모 쪽 읽는 끝을 닫는다. 닫지 않으면 앞 단계가 `SIGPIPE`를 받지
    못한다.
  - 잡는 스트림은 `std.Io.File.MultiReader` 하나로 함께 읽는다. 스트림 0은 마지막 stdout이고 1부터는 각 단계의 stderr다.
    `Buffer(17)`을 잡고 `Streams.len`을 실제 개수로 줄여 쓴다. `Streams`는 `len`에서 두 배열의 자리를 계산하므로
    안전하다.
  - stdin 글은 따로 띄운 스레드(`cmdFeedInput`)가 쓰고 닫는다. 단계가 입력을 읽기 전에 출력을 읽어 줘야 하고, 파이프의
    용량은 정해져 있기 때문이다.
  - 그 스레드에서 `SIGPIPE`를 막는다. 막지 않으면 사이버 프로세스가 신호로 죽는다. 막으면 입력을 읽지 않고 끝나는
    프로그램에 쓸 때 신호 대신 쓰기 오류로 끝나고, 막힌 신호는 스레드와 함께 사라진다.
  - `defer`의 `child.kill`이 오류 경로에서 시작한 단계들을 끝낸다. `wait` 뒤에는 아무 일도 하지 않는다.
  - wasm에서는 `Unsupported.` panic이다(`os.exec`와 같다).
- `stdx.processEnvironBlock`을 pub으로 바꿨다.

## 함께 고친 결함

자식이 `os.set_env`로 정한 변수를 받지 못했다(F-198). `os.set_env('X', '1')` 뒤 `os.exec({'sh', '-c', 'echo $X'})`가 빈
줄이었다. `stdx.io()`의 `Threaded`는 처음 만들어질 때 읽은 환경 블록을 기억하고, 환경을 물려주는 spawn은 그 블록을 쓴다.
그런데 libc의 `setenv`는 `environ`을 새 배열로 옮기므로 옛 블록에는 새 변수가 없다. 그래서 `os.exec`와 `os.cmd` 모두
실행 시점의 환경으로 만든 map(`currentEnvMap`)을 `environ_map`으로 넘기게 했다.

## PR 리뷰에서 고친 것 (2026-11-24, soomtong/cyber#12)

- 입력 글이 있는 명령이 시작 뒤에 실패하면 끝나지 않았다. `os.cmd({'cat'}).stdin('x'.repeat(12000000)).read()`가
  `error.TooBig` 대신 멈췄다. `cmdRunPipeline`에서 입력 스레드를 기다리는 `defer`가 단계들을 끝내는 `defer`보다 먼저
  돌았고, 스레드는 아무도 읽지 않는 단계에 쓰느라 막혀 있었다. `feeder`의 선언과 join을 단계들의 kill 앞에 두어 kill이
  먼저 돌게 했다.
- Windows에서는 환경 map을 만들지 않는다(`inherits_current_env`). 낡은 환경은 libc `setenv`가 `environ`을 옮기는 데서
  오는 문제라 Windows에는 없고, 환경을 주지 않은 자식이 지금의 환경을 받는다. `os.exec`의 Windows 경로가 0.4.19와
  같아진다. `env()`를 준 단계만 Windows에서도 map을 만든다.
- `a.pipe(b)`가 `b`의 입력 글을 쓰지 않는다는 것을 문서 주석과 매뉴얼에 적었다.
- 테스트의 `pwd`를 `pwd -P`로 바꿨다. `os.cwd()`는 심볼릭 링크를 푼 경로다.
- PR의 CI에서 macOS 두 job이 `modules/os_cmd.cy`로 실패했다. `os.cmd({'yes'}).pipe(os.cmd({'head', '-1'})).read()`가
  `error.ExitStatus`였고 로그에 `yes: stdout: Broken pipe`가 찍혔다. `yes`가 `SIGPIPE`로 끝나지 않고 쓰기 오류로 종료
  코드 1을 낸 것이다. "정한 것" 4번의 규칙은 신호가 단계에 닿아야 성립하는데, 닿지 않는 길이 둘 있었다.
  1. 무시된 `SIGPIPE`(`SIG_IGN`)는 exec를 넘어 자식에게 간다. 처음에는 이것이 원인이라고 보고 고쳤다. Linux에서
     `sh -c 'trap "" PIPE; exec cyber x.cy'`로 재현되는 실제 경우다.
     - 고침: 단계가 둘 이상인 파이프라인을 시작하기 전에, 이 프로세스의 처리가 무시이면 아무 일도 하지 않는 핸들러로
       바꾼다(`cmdLetStagesGetSigpipe`). 핸들러는 exec에서 기본 동작으로 돌아가므로 단계들은 신호를 받는다.
       `std.Io.Threaded.init`이 하는 것과 같은 방법이다.
     - 이 프로세스에는 차이가 없다. 닫힌 파이프에 쓰면 전처럼 신호 없이 오류가 난다. 기본 동작이나 호스트가 건 핸들러는
       건드리지 않는다.
     - 한 번 바꾸면 되돌리지 않는다. 호스트가 `SIGPIPE`의 처리를 다시 물으면 무시 대신 핸들러가 보인다.
  2. 그 수정 뒤에도 macOS는 같은 줄에서 실패했다. 신호 mask도 exec를 넘어 자식에게 간다. 입력 스레드(`cmdFeedInput`)가
     `SIGPIPE`를 막으려고 `std.posix.sigprocmask`를 불렀는데, Darwin의 `sigprocmask`는 부른 스레드가 아니라 프로세스의
     모든 스레드의 mask를 바꾼다(XNU의 `block_procsigmask`. 기억에 기댄 것이고 이번에 소스를 다시 읽지 않았다). 그래서
     `stdin()`을 한 번 쓴 뒤로는 어느 스레드가 띄우는 단계든 `SIGPIPE`가 막힌 채 시작했다. Linux에서는 스레드 하나의
     mask라 드러나지 않았다.
     - 고침: Darwin에서는 mask를 건드리지 않고 그 파이프에만 `fcntl(F_SETNOSIGPIPE)`를 건다. 다른 POSIX에서는
       `pthread_sigmask`(libc가 없으면 시스템 호출)로 그 스레드만 막는다. 호스트의 mask를 바꾸던 것도 함께 없어졌다.

  남는 경우가 있다. 파이프라인을 시작하는 스레드가 스스로 `SIGPIPE`를 mask로 막고 있으면 앞 단계는 신호를 받지 못한다.
  다루지 않았다.

  자동 테스트는 2번에만 있다. `modules/os_cmd.cy`의 순서(`stdin()` 뒤의 `yes | head -1`)가 macOS CI에서 잡는다. 1번은
  behavior 테스트가 자기 프로세스의 신호 처리를 바꿀 길이 없어 테스트가 없다.

## 확인

- macOS는 CI가 돌린다. behavior 테스트 `modules/os_cmd.cy`가 다음을 본다.
  - 파이프, 디렉터리, 환경.
  - stdin: 파이프 용량보다 큰 글을 다 읽는 프로그램, 일부만 읽는 프로그램, 안 읽는 프로그램.
  - 실패 종류, 출력 한도, 단계 한도.
  - spawn한 스레드에서의 실행.
- Windows는 실행하지 못했다. 테스트는 POSIX 프로그램(`sh`, `sort`, `tr` 등)을 쓰므로 Windows에서는 본문을 건너뛴다.
  Windows의 파이프 · 인자 인용은 Zig 표준 라이브러리에 맡겼다. 교차 컴파일(x86_64-windows-gnu 등)만 했다.

## 시간 제한 · 중단 · 파일 리다이렉션 (2026-11-25)

사용자: "os.cmd 이어서 진행". 위 "가져오지 않은 것"의 다음 단계 셋 가운데 둘(시간 제한과 중단, 파일 리다이렉션)을
넣었다. API 꼴은 사용자가 따로 고르지 않아 아래 비교로 정했다. 바꾸려면 여기부터 고친다.

### 다른 언어

| | 시간 제한 | 파일로 보내기 |
| --- | --- | --- |
| Python `subprocess.run` | `timeout=` 초(float). 지나면 자식을 kill하고 `TimeoutExpired`(그때까지의 출력을 실음) | `stdout=open(...)` 파일 객체 |
| Rust `std::process::Command` | 없음(`wait-timeout` crate, tokio의 `timeout`) | `Stdio::from(File)` |
| Nim `osproc` | `waitForExit(p, timeout: int = -1)` 밀리초 | `startProcess`의 파일 핸들 |
| Zig `std.process` | 없음(`Child.wait`는 기다리기만) | `StdIo.file` |
| Julia | `timedwait`와 `kill` 조합 | `pipeline(cmd, stdout="f", append=true)` |

### API

| 메서드 | 뜻 |
| --- | --- |
| `Cmd.timeout_ms(ms int) -> Cmd` | 명령 전체의 기한. 지나면 단계들을 끝내고 `error.TimedOut` |
| `Cmd.stdin_file(path str) -> Cmd` | 첫 단계의 stdin. `stdin(text)`와 나중에 부른 쪽이 이긴다 |
| `Cmd.stdout_file(path)` · `stdout_append(path)` | 마지막 단계의 stdout을 파일로(비우거나 덧붙임) |
| `Cmd.stderr_file(path)` · `stderr_append(path)` | 지금까지의 모든 단계의 stderr를 파일로 |

### 정한 것

1. 기한은 밀리초 정수다(`timeout_ms`). `time.Duration`을 받으려면 `os`가 `time`을 가져와야 하는데, 그러면 `use os`만
   하는 스크립트의 시작이 10.3 → 14.1 ms(+37%)가 된다(ReleaseFast, hyperfine 20회). 단위를 이름에 넣어 `timeout(5)`를
   초로 읽는 실수를 막는다. Nim이 같은 꼴이다. 0 이하는 조용히 "기한 없음"으로 읽지 않고, 실행할 때
   `error.InvalidArgument`를 낸다.
2. 기한이 지나면 단계들을 `SIGKILL`(Windows `TerminateProcess`)로 끝낸다.
   - SIGTERM을 보내고 기다리는 단계는 두지 않았다. Python과 같다. 기다릴 시간도 기한이 되어 버린다.
   - 단계가 스스로 띄운 프로그램(손자)은 끝내지 않는다. 프로세스 그룹으로 묶으면 끝낼 수 있지만, 그러면 터미널의
     Ctrl-C가 `run`의 단계에 닿지 않는다. Python `subprocess.run`도 자식만 끝낸다.
3. 결과는 `error.TimedOut`(OS 오류 표준 어휘, `project_os_error_names.md`)이다. `run_status`도 오류를 낸다. 끝까지 가지
   않은 명령의 `code`는 뜻이 없기 때문이다. 그때까지의 출력은 버린다(`error`에 payload가 없다).
4. `a.pipe(b)`의 기한은 둘 중 짧은 것이다. 입력(앞 명령의 것)이나 stdout 파일(뒤 명령의 것)과 달리 기한은 두 쪽 다 뜻이
   있다.
5. 명령이 도는 동안 `cl_vm_interrupt`가 오면 단계들을 끝내고 VM이 멈춘다. 호스트 함수는 `CmdFail.interrupted`(11)를
   돌려준다. `os.cy`의 `start`가 호출을 반복문 안에 두어 그 반복의 검사점이 VM을 멈추게 한다(regex · peg와 같은 길).
   스크립트는 이 결과를 보지 못한다.
6. stdout 파일은 명령의 속성이다. 마지막 단계의 것만 뜻이 있으므로 `pipe`는 뒤 명령의 것을 쓴다. stderr 파일은 `dir` ·
   `env`처럼 그때까지의 단계마다 붙는다. 같은 경로와 같은 방식을 쓰는 단계들은 파일을 한 번 열어 함께 쓴다. 따로 열면
   서로 덮어쓴다.
7. 파일은 실행할 때, 어느 단계도 시작하기 전에 연다. 열 수 없으면 아무것도 시작하지 않고 OS 오류를 낸다. 상대 경로는 이
   프로세스의 작업 디렉터리가 기준이다(`dir`은 단계의 것). Python · Rust도 부모가 연다.
8. 덧붙이기는 POSIX에서 `O_APPEND`로 연다. 다른 프로세스가 그사이 덧붙여도 끝에 쓴다. Zig `Dir.createFile`에 그 선택지가
   없어 `posix.openat`을 쓴다. Windows는 끝으로 옮긴 뒤 넘긴다(`FILE_APPEND_DATA`가 아니라서 동시 쓰기에는 약하다).
9. stdout을 파일로 보낸 명령의 `read`는 `error.InvalidArgument`다. 돌려줄 것이 없는데 빈 문자열을 주면 실수가 숨는다.
   `run_status`는 `out`이 빈 문자열이다(종료 코드와 stderr에는 여전히 뜻이 있다).

### 구현

- 감시 스레드(`os.zig` `CmdWatch`)는 모든 단계가 시작된 뒤 띄운다. 20ms마다(또는 기한에) 깨어 중단 요청과 기한을 보고,
  걸리면 아직 끝나지 않은 단계를 끝낸다. 실행하는 스레드는 그동안 읽기나 대기에 막혀 있다. 명령을 실행할 때마다 스레드가
  하나 늘어서 `true` 한 번에 약 0.05~0.08ms(4~6%)가 는다(macOS ReleaseFast, 200회 반복).
- 감시 스레드가 재사용된 pid의 다른 프로세스를 끝내지 않게 했다. 실행하는 스레드가 단계를 회수(`wait`)한 뒤에는 그 pid가
  다른 프로세스일 수 있다. 그래서 다음 순서를 지킨다.
  - 회수하지 않고 끝을 기다린 다음(`waitid(WEXITED | WNOWAIT)`, Windows는 `NtWaitForSingleObject`) 잠금 아래 "끝남"으로
    표시한다.
  - 감시 스레드는 같은 잠금 아래에서, 표시되지 않은 단계만 끝낸다.
  - 감시 스레드를 join한 뒤에 회수한다.

  Darwin의 `waitid`는 `std.c`에 없어 선언했다. Linux · Darwin · Windows 밖에서는 기다리는 동안 단계를 끝내지 못한다(빌드
  대상이 아니다).
- 손자가 파이프를 쥐고 있으면 단계를 끝내도 읽기가 끝나지 않는다. 그래서 읽기를 50ms 기한으로 돌며 감시 스레드가
  멈췄는지 본다.
- `cl_thread_interrupted(t)`를 공개 C API로 더했다. `os.zig`는 `cyber.zig`를 가져올 수 없다(CLI 실행 파일에서
  `build_config`가 다르다). 임베더의 오래 막히는 호스트 함수에도 같은 길이 필요해 공개로 했다.
- 중단 반복을 처음에는 `while: pass`로 썼다가 VM이 멈추지 않는 것을 찾았다(F-208, `project_vm_interrupt.md` 끝).

### 확인

- behavior 테스트 `modules/os_cmd.cy`가 다음을 본다.
  - 기한: 단일 명령, 파이프, 입력 글, 손자가 쥔 파이프, 짧은 쪽, 잘못된 값.
  - 파일: 비우기, 덧붙이기, `dir`과 상대 경로, `stdin`과의 순서, `pipe`, 결과에서 빠짐, `read` 거절, 같은 파일의 stderr,
    열 수 없는 파일.
- cli 테스트 `cl_vm_interrupt stops a running os.cmd and its programs.`(`cli.zig`)는 `sleep 30 | cat`을 중단한다. 10초
  안에 `CL_ERROR_INTERRUPT`가 나고 다음 eval은 정상이어야 한다.
  - `os`는 CLI의 모듈이라 lib 테스트에 두지 못한다. `os.zig`를 가져오면 `cli.zig`의 linenoise까지 분석된다. 필터를 건
    lib 테스트에서는 이 문제가 드러나지 않았다.
  - 컴파일 중에 온 요청은 eval 시작에서 지워지므로, 테스트는 eval이 끝날 때까지 100ms마다 다시 요청한다.
- 교차 컴파일은 x86_64-windows-gnu, x86_64-linux-gnu, aarch64-linux-gnu, x86_64-macos로 했다. 실행은 aarch64 macOS에서만
  했다. Windows의 `TerminateProcess` · `SetFilePointerEx` 경로는 실행해 보지 못했다.

## 줄 단위 스트리밍 (2026-11-25)

사용자: 계획(아래)에 "agree. explain the plan" 뒤 "LGTM go implementation and make some examples into @examples/".

### 다른 언어

| | 시작 | 줄 읽기 | 놓을 때 |
| --- | --- | --- | --- |
| Python | `Popen(stdout=PIPE)` | `for line in p.stdout` | 그대로 둔다(`ResourceWarning`) |
| Rust | `Command::spawn` | `BufReader::new(child.stdout).lines()` | 그대로 둔다(기다리지도 않는다) |
| Nim | `startProcess` | `outputStream.lines` | `close`가 끝낸다 |
| Zig | `std.process.spawn` | `File.Reader` | 직접 `kill` · `wait` |
| Julia | `open(cmd)` | `eachline(cmd)` | 블록 꼴의 `open`이 닫는다 |

호스트 함수가 스크립트 함수를 다시 부를 길이 없어서 `each_line(f)` 같은 콜백 꼴은 안 된다. 그래서 살아 있는 프로세스를
값으로 든다.

### API

`Cmd.start() -> !Process`, `Process.read_line() -> !?str`, `read_all() -> !str`, `wait() -> !void`,
`wait_code() -> !int`, `kill()`.

### 정한 것

1. 값이 사라지면(`@deinit`) 단계들을 끝내고 회수한다. Rust · Python과 다르다. 에이전트가 쓴 스크립트에서 잊힌
   `tail -f`가 남는 쪽이 더 위험하다. 끝난 뒤에도 돌아야 하는 프로그램(detach)은 다루지 않는다.
2. `wait`는 읽지 않은 stdout을 끝까지 읽어 버린다. 읽지 않으면 가득 찬 파이프에 단계가 멈춘다(교착). 파이프를 닫으면
   단계가 `SIGPIPE`로 끝나 거짓 실패가 된다.
3. `kill` 뒤의 `wait`는 `error.ExitStatus`(신호로 끝남)이고 `wait_code`는 137이다. 다시 기다리면 같은 결과다.
4. `read_line`은 `\n`에서 자르고 앞의 `\r`도 뗀다(Windows 프로그램). 끝에 줄바꿈 없는 조각도 한 줄이다. 10 MiB를 넘는
   줄은 `error.TooBig`이다.
5. 시간 제한은 `start`부터 잰다. 감시 스레드가 값과 함께 산다. 기한이 지나면 그 뒤의 `read_line` · `read_all` · `wait`가
   `error.TimedOut`이다. 끝까지 읽은 뒤에도 감시가 단계를 멈췄으면 `none` 대신 `error.TimedOut`이다. 잘린 출력을 끝으로
   읽지 않게 하려는 것이다.
6. stdin은 `stdin` · `stdin_file`로 준 것이고, 주지 않으면 빈 입력이다. stderr는 이 프로세스의 것이다(`read`와 같음).
   stdout을 파일로 보낸 명령의 `start`는 `error.InvalidArgument`다.
7. `for p.lines()`는 처음에 넣지 않았다. `for`의 반복자 `next`가 `!?T`를 돌려주면 'Expected `Option` type.' 컴파일
   오류였다. 같은 날 `for`의 `else |err|:` 블록을 넣고(`project_for_fallible_iter.md`) `lines()`를 더했다.
   `ProcessLines`는 id만 담아 `Process`가 사라진 뒤에는 `error.InvalidArgument`다.

### 구현

- `os.zig` `CmdProc`는 단계들, 입력 스레드, 감시 스레드, stdout 읽기(`MultiReader` 하나)를 힙에 묶는다. 함수는 `start` ·
  `finish` · `destroy` · `kill` · `readLine` · `readAll` · `drain`이다. `_cmd_run`의 `run` · `read` · `run_status`도
  같은 `start` · `finish` · `destroy`를 쓴다(호출 안에서 만들고 놓는다). 입력 글은 `start`에서만 복사한다. 호출 뒤에도
  쓰기 때문이다.
- 감시 스레드는 시작한 스레드가 아니라 VM의 main 스레드로 중단 요청을 본다. 모든 스레드가 main의 플래그를 가리키고, main
  스레드는 VM만큼 산다. 값은 시작한 스레드보다 오래 살 수 있다.
- 값은 포인터가 아니라 id(`-id int`)를 든다. 호스트의 표(`proc_table`, 잠금 아래)가 id로 `CmdProc`를 찾는다. 정리 함수가
  먼저 돈 뒤에 값이 남아도 해제된 메모리를 가리키지 않는다(없는 id는 `error.InvalidArgument`).
- `Process.op`는 `launch`처럼 호출을 반복 안에 둔다. 중단이면 호스트가 `CmdFail.interrupted`를 돌려주고 반복의 검사점이
  VM을 멈춘다.
- 정리: panic 스윕(`freeHeapPages`)은 메모리만 놓고 `@deinit`도 호스트 finalizer도 부르지 않는다(`os.File`도 panic 때
  fd가 샌다). 그래서 공개 C API `cl_vm_add_cleanup(vm, fn, ctx) -> id` · `cl_vm_remove_cleanup(vm, id)`를 더했다.
  - VM은 등록된 것을 새것부터 부르고 잊는다. 부르는 때는 main 스레드의 panic · 중단 unwind가 힙을 쓸어낸
    뒤(`thread.panic`)와 `VM.deinit`(스윕 전)이다. `start`가 등록하고 `@deinit`이 지운다.
  - CLI는 최상위 지역 변수의 `@deinit`을 부르지 않지만(single_run) VM 해제의 정리가 프로그램을 끝낸다(Debug ·
    ReleaseFast에서 확인).
  - 목록은 `VM` 필드가 아니라 `VM.data`의 "cleanups"에 둔다. `VM`에 필드를 더하면 `vm.h`가 빌드마다 패딩으로 맞추는
    `VM.c`의 오프셋이 바뀌어 빌드가 실패한다(`ZVM padding`).
  - 잠금은 spin이다. 호스트 함수가 어느 스레드에서든 부를 수 있고, wasm에서도 쓴다.
  - 같은 길을 `os.File` · `os.Dir`도 쓴다(2026-11-25, F-210). `open_file` · `create_file` · `open_dir`가 `_fd_guard`로
    핸들을 닫는 정리를 등록하고 `close`가 지운다. 값의 `-guard` 필드에 id를 둔다. 표준 스트림은 등록하지 않는다. 지울
    때는 id로 이진 탐색한다(2026-12-29).
  - spawn한 스레드의 값(2026-12-21, N-59): 처음에는 spawn 스레드의 panic에서 정리를 부르지 않았다. 그래서 future를
    기다리지 않으면 그 스레드의 `Trap` · `Process` 등이 프로그램 끝까지 남았다. 이제 정리마다 등록한 스레드(`owner`)를
    기록한다.
    - `cl_thread_add_cleanup(t, fn, ctx)`가 `t`를 owner로 등록한다. 표준 모듈은 모두 이것을 쓴다.
      `cl_vm_add_cleanup`으로 등록한 것은 owner가 없다.
    - spawn 스레드의 panic은 그 스레드가 owner인 것만 부른다(`VM.runThreadCleanups`). main의 스윕과 VM 해제는 전처럼
      전부 부른다. 그 전에 `await`하지 않은 결과를 먼저 destruct한다(`Pool.dropUnclaimedResults`, 2026-12-29). 순서가
      반대이면 정리가 닫은 핸들을 결과의 `@deinit`이 다시 닫는다.
    - 스레드 해제(`Thread.deinit`)는 남은 것을 owner 없음으로 넘긴다(`disownThreadCleanups`). 그 스레드 주소에 다음에
      놓이는 스레드의 panic이 부르지 않게 하려는 것이다.
    - 결과를 drop하기 직전에도 owner 없음으로 넘긴다(`Pool.dropThreadResult`). 전에는 본문은 정상으로 끝났는데 결과의
      `@deinit`이 panic하면, 그 panic이 `@send`로 내준 파일을 닫았다(세 번째 리뷰).
    - 대가가 있다(네 번째 리뷰). 본문이 만들어 결과가 쥔 `Trap` · `Process`도 그 `@deinit`의 panic으로 정리되지 않고
      프로그램 끝까지 남는다. 결과가 쥔 것과 `@send`로 내준 것을 가를 길이 없어(N-126), 다른 스레드의 fd를 닫는 쪽보다
      누수를 택했다. 둘 다 결과 `@deinit`이 panic하는 드문 꼴이다.
  - 버린 두 안(Fable 리뷰 두 번):
    - 스레드를 해제할 때도 부르기. 사용자 구조체의 `@send(dst)`는 보내는 스레드에서 돌며 파일을 다시 열거나 `os.trap`을
      만들 수 있다. 보내는 spawn 스레드가 정상으로 끝나며 그 정리를 부르면, 받는 쪽의 fd가 닫히고 번호가 재사용되어 다른
      파일에 쓰였고, 기다리는 Trap이 해제됐다(use-after-free).
    - `@send`가 도는 동안 등록한 것을 전부 `dst`의 것으로 하기(`@send_enter` · `@send_leave`, 스레드 → 대상 표). 문제가
      넷 있었고, 보내는 `str`마다 호스트 호출 둘이 더 붙었다.
      - 보내는 쪽에 남는 것(전역 변수의 로그 파일)까지 `dst`의 것이 되었다.
      - `@send`가 멈춘 사이 같은 스레드의 다른 fiber가 만든 것도 `dst`의 것이 되었다.
      - 취소된 fiber는 표를 남겼다.
      - 시작되지 않은 `dst`는 정리를 영영 부르지 않았다.
  - `File.@send`(2026-12-22, 사용자 결정, N-126): 핸들을 복제하고(`F_DUPFD_CLOEXEC` · `DuplicateHandle`) 정리를 `dst`의
    것으로 등록한다(`_fd_guard_for`).
    - `spawn`이 `NoCopy` 인자를 move하고 원본을 닫으므로, 쓰는 쪽은 Swift의 `sending`(SE-0430)처럼 넘기기만 하면 된다.
      Swift는 힙을 공유하고 panic이 프로세스를 끝내므로 소유 스레드를 기록할 일이 없다.
    - 원본의 정리를 옮기지 않고 복제한 까닭은 둘이다. `@send`가 `&self`를 받고, 사용자 `@send` 안의
      `self.f.@send(dst)`에서는 원본이 남는다.
    - 복제에 실패하면(핸들 한도) panic이다.
    - `Trap`은 복제할 핸들이 없어 넣지 않았다. 아래 제약은 `Trap`과, `f.@send(dst)`를 부르지 않은 파일에 남는다.
  - 남은 제약: `@send`가 만든 자원은 보내는 스레드의 것이다. 보내는 스레드가 그 뒤 panic하면 받는 쪽이 쥔 것도 정리되고,
    받는 쪽의 panic은 정리하지 않는다(N-126). 근본 해결은 자원 타입에 명시적 `@send`를 두어 정리의 owner를 `dst`로
    옮기는 것이다(net의 `Conn`처럼 `dup`).
  - 감시 스레드는 중단 요청에는 바로 단계들을 끝낸다.

### 확인

- behavior 테스트 `modules/os_cmd.cy`가 다음을 본다.
  - 줄 읽기(`\r\n`, 빈 줄, 끝 조각), `read_all`, 파이프와 입력 글.
  - 두 번 기다리기, `kill`(두 번), 137, 읽지 않은 300 KB 뒤 `wait_code`.
  - 시간 제한, 시작 실패, 파일 stdout 거절, 값이 사라진 뒤 pid가 없음.
- lib 테스트 `cl_vm_add_cleanup runs when the heap is swept without the values' destructors.`는 정상으로 끝날 때 정리를
  부르지 않고, panic · 중단 · VM 해제에서 한 번씩 부르고, 지운 것은 부르지 않는지 본다.
- cli 테스트 `cl_vm_interrupt stops a running os.cmd and its programs.`는 `read_line`에 막힌 중에 중단하고, 그
  프로그램의 pid가 없는지 본다.
- 예제는 `examples/stream_lines.cy` · `examples/commands.cy`다(behavior 테스트가 컴파일한다, wasm 제외).

## `2>&1` · detach · pid (2026-11-25)

사용자: "이어서 os.cmd 보강"(리뷰 수정 뒤). 미뤄 둔 것 중 셋을 넣었다. 단계별 stdin 글은 뜻이 없어 넣지 않았다.

다른 언어와 비교했다(일반 지식, 이번에 원문을 다시 확인하지 않았다).

- Rust `Command`는 `Stdio::from(stdout)`로 같은 파이프를 넘겨 `2>&1`을 한다. `spawn`한 `Child`를 버려도 프로세스는
  남는다(detach가 기본).
- Python `subprocess`는 `stderr=STDOUT`과 `Popen(..., start_new_session=True)`를 쓴다.
- Nim `startProcess`는 `poStdErrToStdOut` · `poDaemon`을 쓴다.
- Julia는 `run(pipeline(cmd, stderr=stdout))`와 `run(cmd; wait=false)`를 쓴다.
- Zig 표준 라이브러리에는 둘 다 없다.

### 정한 것

1. `stderr_to_stdout()`은 `stderr_file`처럼 지금까지의 단계에 붙는다. 나중에 부른 stderr 메서드가 이긴다. `run_status`의
   `err`에는 들어가지 않는다.
   - stdout이 파이프면 파이프 하나를 직접 만든다. 쓰기 끝을 stdout · stderr에 같이 주고, 읽기 끝을 `.pipe`가 줬을 stdout
     자리에 둔다(`cmdMakePipe`, Windows는 `std.process.spawn`과 같은 named pipe).
   - stdout이 파일 · 상속 · 버림이면 stderr도 같다.
2. detach는 별도 메서드 `detach() -> !int`다. `start()`의 `Process`는 값이 사라지면 프로그램을 끝낸다는 규칙(앞의 결정
   1)을 그대로 두기 위해서다. 돌려주는 값은 마지막 단계의 pid다.
   - 기본 입출력은 버림(`.ignore`)이다. 백그라운드 프로그램이 이 프로세스의 터미널에 쓰지 않게 하려는 것이고, 남길 것은
     파일로 보낸다.
   - POSIX에서는 `pgid = 0`으로 프로세스 그룹을 따로 둬 터미널의 Ctrl-C가 닿지 않게 한다.
   - 시간 제한을 주면 `error.InvalidArgument`다(멈출 주체가 없다).
3. 끝난 자식이 좀비로 남지 않게, 모든 단계를 기다리는 스레드를 하나 띄워 떼어 둔다(`CmdProc.reapDetached`). 그 명령은
   VM이 아니라 `smp_allocator`로 만든다(VM보다 오래 살 수 있다). 입력 글은 복사하고 그 스레드가 놓는다.
4. `Process.pid()`는 시작할 때 기록한 마지막 단계의 pid다. 회수한 뒤에도 같은 값이다(그 번호는 다른 프로세스일 수 있다).

### 확인

- behavior 테스트 `modules/os_cmd.cy`가 다음을 본다.
  - 합치기: 합친 순서, `run_status`의 `err`, 파이프로 합치기, 단계 범위, 파일로 합치기, `start`로 합친 줄 읽기.
  - `pid`.
  - detach: detach 뒤에 생기는 파일, 입력 글과 파일 출력, 시간 제한 거절, 시작 실패.
- Windows는 실행하지 못했다(파이프 · `GetProcessId`). 크로스 컴파일만 했다.

## Windows의 출력 재지정과 `detach` (2026-12-23, N-176)

- Zig 0.17.1의 `std.process.spawn`은 Windows에서 `.file` 핸들을 물려주지 않고 다시 연다. 파이프는 열지 못하고, 파일은
  위치 0부터 쓴다.
- 그래서 Windows에서는 이 프로세스의 스레드(`CmdRelay`)가 데이터를 옮긴다. 대상은 단계 사이, 덧붙이는 파일, 두 스트림이
  나눠 쓰는 파일, `2>&1`이다.
- 사용자 결정: `detach`와 `stdout_append`를 함께 쓰면 오류다(`error.Unsupported`). 이 프로세스가 끝나면 로그를 이어 쓸
  수 없고, 조용히 덮어쓰는 것보다 낫다. 같은 까닭으로 `stderr_append`와 두 스트림이 나눠 쓰는 파일도 막았다. 여러 단계의
  `detach`는 막지 않고, 이 프로세스가 끝나면 끊긴다고 적었다.
- 버린 안은 둘이다.
  - 자식의 표준 핸들을 PEB에서 잠깐 바꿔 물려주기. 다른 스레드의 `print`가 엉뚱한 곳에 써진다.
  - `spawn`을 직접 구현하기. PATH · `.bat` 인용까지 옮겨야 한다.

## `os.which`와 `PATH` 찾기 (2027-01-01)

계획 `docs/specs/2026-12-31-std-node-bun-plan.md` 3.2.

### 비교

| | 이름 | 없을 때 | 빈 `PATH` 항목 | Windows 현재 디렉터리 | Windows 확장자 |
| --- | --- | --- | --- | --- | --- |
| Bun | `Bun.which(cmd, {PATH, cwd})` | `null` | 문서에 없음 | 문서에 없음 | 문서에 없음 |
| Python | `shutil.which(cmd, mode, path)` | `None` | 현재 디렉터리 | 3.12부터 `NoDefaultCurrentDirectoryInExePath`가 없으면 먼저 봄 | `PATHEXT` |
| Go | `exec.LookPath(file)` | `ErrNotFound` | 현재 디렉터리(1.19부터 상대 결과는 `ErrDot`) | 1.19부터 보지 않음 | `PATHEXT` |
| Rust `which` crate | `which(name)`, `which_in(name, paths, cwd)` | `Err` | 확인 안 함 | 보지 않음 | `PATHEXT` |
| Nim | `findExe(exe)` | `""` | 확인 안 함 | 모든 OS에서 먼저 봄 | `ExeExts` |
| Zig `std.process.spawn` | 없음(내부 찾기) | `FileNotFound` | 건너뜀 | `CreateProcess`처럼 먼저 봄 | `PATHEXT` 가운데 `.com` · `.exe` · `.bat` · `.cmd` |

### 정한 것

1. `os.which(name str) -> ?str`. 옵션(`PATH` · `cwd` 지정)은 두지 않았다. 다른 `PATH`로 찾고 싶으면 `set_env`를 쓴다.
2. 빈 항목은 건너뛰고 현재 디렉터리는 `PATH`가 `.`로 가리킬 때만 본다. Windows도 현재 디렉터리를 먼저 보지 않는다
   (Go 1.19 · Rust `which`와 같다). 작업 디렉터리에 놓인 `git.exe`가 돌지 않게 하려는 것이다.
3. 후보는 링크를 따라간 뒤 일반 파일이고 실행 권한이 있어야 한다(`access(X_OK)`). 디렉터리와 권한 없는 파일은 건너뛰고
   다음 항목을 본다(`execvp`와 같다). 읽을 수 없는 디렉터리 · 파일도 건너뛰므로 전에 'error.PermissionDenied'이던 경우가
   'error.NotFound'가 된다(셸과 같다). 검사는 real uid로 한다(`AT_EACCESS` 없음). setuid로 돈 cyber에서는 `execve`의
   effective uid 판정과 어긋날 수 있다. 검사를 통과한 파일을 `execve`가 거절하면(SELinux, 경합) 다음 항목으로 넘어가지
   않고 그 자리에서 실패한다. Windows는 Zig `spawn`이 돌릴 수 있는 네 확장자만 `PATHEXT` 순서로 붙여 본다. 이름에
   이미 그 확장자가 있으면 `PATHEXT`와 상관없이 그대로 먼저 본다. 확장자 없는 PE 파일은 찾지 않는다(전의 `CreateProcess`는
   돌렸다).
4. 구분자가 든 이름은 경로다. 찾지 않고, 실행할 수 있는 파일이면 그대로 돌려준다.
5. `os.cmd`도 같은 함수로 찾는다. Zig의 POSIX `spawn`은 `Io` 인스턴스가 처음 spawn할 때 읽어 둔 `PATH`를 써서
   `os.set_env('PATH', ...)`가 먹지 않았다. 이제 `CmdProc.start`가 모든 단계의 프로그램을 현재 `PATH`로 먼저 찾고
   `.exe = .explicit`으로 넘긴다. argv[0]은 그대로다. 못 찾으면 어느 단계도 시작하기 전에 `error.NotFound`, 권한 없는
   파일만 있으면 `error.PermissionDenied`다. 단계의 `env('PATH', ...)`는 찾기에 쓰지 않는다(`execvp`, Zig와 같다).
6. 상대 항목은 `dir`로 준 디렉터리에서 본다(Zig와 같다). POSIX는 자식이 `chdir`한 뒤 `execve`하므로 상대 경로를
   그대로 넘기고, Windows는 `.explicit`이 부모의 현재 디렉터리를 쓰므로 `dir`을 앞에 붙인다.

### 확인

- `modules/os_cmd.cy`: `which`의 결과, 빈 항목, 첫 항목 우선, 같은 이름의 디렉터리 · 권한 없는 파일 건너뛰기, 상대 항목과
  `dir`, `set_env` 뒤의 `cmd`.
- `use os` 스크립트의 시작 시간은 5.6 ms → 5.7 ms(잡음 안쪽, ReleaseSafe, hyperfine 40회).
- Windows PC(Windows 11, 2027-01-01)에서 `run_windows()`를 돌렸다. 기본 `PATHEXT`가 대문자(`.COM;.EXE;...`)라
  `which('cmd')`가 `cmd.EXE`를 돌려 `which('cmd.exe')`와 달랐다. Go처럼 붙이는 확장자를 소문자로 바꿔 통과한다.
  이름에 적어 준 확장자는 적은 대로 둔다(`which('cmd.EXE')`는 `cmd.EXE`).
