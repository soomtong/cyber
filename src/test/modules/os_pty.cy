use os
use meta
use time
use t 'test'

-- Reads until `text` came and returns all that came, or fails after 5 s.
fn until(p &os.Pty, text str) -> !str:
    out := ''
    end := time.monotonic() + time.seconds(5)
    while !out.contains(text):
        if time.monotonic() > end:
            return error.TimedOut
        chunk := p.read(time.millis(100))! ?else return error.Closed
        out += chunk
    return out

-- Whether the process `pid` is gone (reaped, not a zombie).
fn gone(pid int) -> bool:
    res := os.cmd({'kill', '-0', '%{pid}'}).stderr_file('/dev/null').run_status() !else |err|: panic('kill: %{err}')
    return res.code != 0

fn run_all() -> !void:
    -- The program sees a terminal of the size given, and `TERM` is that of this terminal. What is written is echoed,
    -- and a line break of the program comes as `\r\n`.
    p := os.cmd({'sh', '-c', 'read x; test -t 0 && test -t 1 && test -t 2 && echo tty; stty size; echo "T=$TERM"; echo "got $x"; exit 3'}).start_pty({cols: 100, rows: 30})!
    t.eq(true, p.pid() > 0)
    p.write('hello\n')!
    t.eq('hello\r\ntty\r\n30 100\r\nT=xterm-256color\r\ngot hello\r\n', p.read_all()!)
    t.eq(3, p.wait_code()!)
    -- Waiting again returns the same, and the output stays at its end.
    t.eq(3, p.wait_code()!)
    t.eq(true, p.read()! == none)

    -- The default size, `env` (with `TERM`) and `dir`.
    q := os.cmd({'sh', '-c', 'stty size; echo "$TERM $CY_X"; pwd'}).env('TERM', 'dumb').env('CY_X', 'x y').dir('/').start_pty()!
    t.eq('24 80\r\ndumb x y\r\n/\r\n', q.read_all()!)
    q.wait()!

    -- read(timeout): '' when nothing came in that time.
    r := os.cmd({'sh', '-c', 'read x; echo "[$x]"'}).start_pty()!
    t.eq('', r.read(time.millis(50))! ?else 'end')
    t.eq('', r.read(time.millis(0))! ?else 'end')
    r.write('a b\n')!
    t.eq(true, until(&r, '[a b]')!.ends_with('[a b]\r\n'))
    r.wait()!

    -- resize(): the program sees the new size.
    s := os.cmd({'sh', '-c', 'read a; stty size; read b; stty size'}).start_pty()!
    s.write('1\n')!
    _ = until(&s, '24 80')!
    s.resize(120, 40)!
    s.write('2\n')!
    _ = until(&s, '40 120')!
    s.wait()!
    t.eq(error.InvalidArgument, s.resize(0, 10).unwrap_error())
    t.eq(error.InvalidArgument, s.resize(10, 65536).unwrap_error())

    -- Ctrl-C is `SIGINT` for the program (128 + 2), and Ctrl-D at the start of a line ends the input of `cat`.
    u := os.cmd({'sleep', '100'}).timeout(time.seconds(10)).start_pty()!
    u.write('\x03')!
    t.eq(130, u.wait_code()!)
    v := os.cmd({'cat'}).timeout(time.seconds(10)).start_pty()!
    v.write('one\n\x04')!
    t.eq(0, v.wait_code()!)

    -- kill(): `SIGKILL`, 128 + 9. wait() then fails.
    k := os.cmd({'sleep', '100'}).start_pty()!
    k.kill()
    t.eq(137, k.wait_code()!)
    t.eq(error.ExitStatus, k.wait().unwrap_error())
    -- A kill after the end does nothing.
    k.kill()
    t.eq(137, k.wait_code()!)

    -- The time limit of the command: the read after it stops the program, and the wait returns the same.
    w := os.cmd({'sleep', '100'}).timeout(time.millis(200)).start_pty()!
    t.eq(error.TimedOut, w.read().unwrap_error())
    t.eq(error.TimedOut, w.wait_code().unwrap_error())
    t.eq(error.TimedOut, w.write('x').unwrap_error())

    -- A program that ended before its time limit stays ended.
    e := os.cmd({'echo', 'hi'}).timeout(time.millis(200)).start_pty()!
    t.eq(0, e.wait_code()!)
    time.sleep(time.millis(300))
    t.eq(0, e.wait_code()!)
    t.eq(true, e.read()! == none)

    -- A write after the end: the terminal was hung up.
    t.eq(error.BrokenPipe, e.write('x\n').unwrap_error())

    -- A long input to a program whose output nobody reads meanwhile: the write keeps that output for the reads.
    line := 'x'.repeat(63) + '\n'
    cw := os.cmd({'cat'}).timeout(time.seconds(20)).start_pty()!
    cw.write(line.repeat(2000))!
    cw.write('\x04')!
    -- A full output queue of macOS can turn a line break into `\r\r\n`.
    got := cw.read_all()!.replace('\r\r\n', '\r\n')
    t.eq(0, cw.wait_code()!)
    -- The output of `cat` is all there. Part of the echo may be dropped by the terminal.
    t.eq(true, got.count(line.trim() + '\r\n') >= 2000)

    -- kill() stops the process group, with what the program started.
    kg := os.cmd({'sh', '-c', 'sleep 100 & echo "bg=$!"; wait'}).start_pty()!
    first := until(&kg, '\n')!
    bg := int.parse(first.trim().split('=')[1])!
    t.eq(false, gone(bg))
    kg.kill()
    t.eq(137, kg.wait_code()!)
    time.sleep(time.millis(50))
    t.eq(true, gone(bg))

    -- wait() returns when the program ends, though a process that it started holds the terminal on.
    start := time.monotonic()
    g := os.cmd({'sh', '-c', 'sleep 5 & echo bg'}).start_pty()!
    t.eq(0, g.wait_code()!)
    t.eq(true, time.monotonic() - start < time.seconds(3))

    -- A process left behind that writes on does not hold wait().
    y := os.cmd({'sh', '-c', 'yes & sleep 0.1'}).timeout(time.seconds(10)).start_pty()!
    t.eq(0, y.wait_code()!)

    -- Many bytes, in chunks of at most 64 KiB.
    big := os.cmd({'sh', '-c', 'head -c 200000 /dev/zero | tr "\\000" a'}).start_pty()!
    all := big.read_all()!
    t.eq(200000, all.len())
    t.eq(true, all.starts_with('aaaa') and all.ends_with('aaaa'))
    big.wait()!

    -- A `Pty` that goes away stops its program and reaps it.
    var pid int = 0
    if true:
        d := os.cmd({'sleep', '100'}).start_pty()!
        pid = d.pid()
        t.eq(false, gone(pid))
    t.eq(true, gone(pid))

    -- Errors before the start.
    t.eq(error.NotFound, os.cmd({'cy-no-such-program'}).start_pty().unwrap_error())
    t.eq(error.InvalidArgument, os.cmd({'echo'}).pipe(os.cmd({'cat'})).start_pty().unwrap_error())
    t.eq(error.InvalidArgument, os.cmd({'cat'}).stdin('x').start_pty().unwrap_error())
    t.eq(error.InvalidArgument, os.cmd({'echo'}).stdout_file('/dev/null').start_pty().unwrap_error())
    t.eq(error.InvalidArgument, os.cmd({'echo'}).stderr_to_stdout().start_pty().unwrap_error())
    t.eq(error.InvalidArgument, os.cmd({'echo'}).start_pty({cols: 0, rows: 24}).unwrap_error())
    t.eq(error.InvalidArgument, os.cmd({'echo'}).start_pty({cols: 80, rows: 65536}).unwrap_error())
    t.eq(error.NotADirectory, os.cmd({'echo'}).dir('/etc/hosts').start_pty().unwrap_error())
    t.eq(error.InvalidArgument, os.cmd({'echo', 'a\x00b'}).start_pty().unwrap_error())
    t.eq(error.InvalidArgument, os.cmd({'echo'}).env('A=B', '1').start_pty().unwrap_error())
    t.eq(error.InvalidArgument, os.cmd({''}).start_pty().unwrap_error())

-- Windows: a pseudo console (ConPTY). It writes escape sequences of its own, so the output is looked into.
fn run_windows() -> !void:
    p := os.cmd({'cmd', '/c', 'echo hello & echo T=%TERM%'}).start_pty({cols: 100, rows: 30})!
    out := p.read_all()!
    t.eq(true, out.contains('hello'))
    t.eq(true, out.contains('T=xterm-256color'))
    t.eq(0, p.wait_code()!)
    t.eq(true, p.read()! == none)
    t.eq(error.BrokenPipe, p.write('x\r').unwrap_error())

    -- The exit code, and input.
    q := os.cmd({'cmd', '/c', 'exit 3'}).start_pty()!
    t.eq(3, q.wait_code()!)
    r := os.cmd({'cmd', '/q', '/k'}).timeout(time.seconds(20)).start_pty()!
    r.write('echo pty-%OS%\r')!
    _ = until(&r, 'pty-Windows_NT')!
    r.resize(120, 40)!
    -- Ctrl-C reaches the program, even when this process was started with Ctrl-C ignored (a CI runner, an editor).
    r.write('ping -t 127.0.0.1\r')!
    _ = until(&r, 'TTL=')!
    r.write('\x03')!
    r.write('echo after-%OS%\r')!
    _ = until(&r, 'after-Windows_NT')!
    r.write('exit 0\r')!
    t.eq(0, r.wait_code()!)

    -- kill(): code 1. The time limit.
    k := os.cmd({'ping', '-n', '100', '127.0.0.1'}).start_pty()!
    k.kill()
    t.eq(1, k.wait_code()!)
    w := os.cmd({'ping', '-n', '100', '127.0.0.1'}).timeout(time.millis(300)).start_pty()!
    t.eq(error.TimedOut, w.wait_code().unwrap_error())

    -- A `Pty` that goes away ends its program.
    var pid int = 0
    if true:
        d := os.cmd({'ping', '-n', '100', '127.0.0.1'}).start_pty()!
        pid = d.pid()
    res := os.cmd({'tasklist', '/fi', 'PID eq %{pid}', '/nh'}).run_status()!
    t.eq(false, res.out.contains('PING'))

    -- Errors before the start. A batch file is refused, since `cmd.exe` would take its arguments apart.
    t.eq(error.NotFound, os.cmd({'cy-no-such-program'}).start_pty().unwrap_error())
    os.write_file('cy-pty.bat', '@echo off\r\necho bat\r\n')!
    t.eq(error.InvalidArgument, os.cmd({'.\\cy-pty.bat'}).start_pty().unwrap_error())
    os.remove_file('cy-pty.bat')!
    t.eq(error.InvalidArgument, os.cmd({'cmd'}).start_pty({cols: 40000, rows: 24}).unwrap_error())
    t.eq(error.InvalidArgument, os.cmd({'cmd'}).stdin('x').start_pty().unwrap_error())

-- In a fiber only the fiber waits for the terminal.
fn late(log ^ArrayStore[str]) -> !void:
    p := os.cmd({'sh', '-c', 'sleep 0.3; echo late'}).start_pty()!
    log << p.read_all()!.trim()
    p.wait()!

fn quick(log ^ArrayStore[str]) -> !void:
    time.sleep(time.millis(20))
    log << 'quick'

if meta.system() != .windows:
    run_all()!
    log := ^ArrayStore[str]{}
    scope |s|:
        s.start(late, {log})
        s.start(quick, {log})
    t.eq(2, log.len())
    t.eq('quick', log[0])
    t.eq('late', log[1])
else:
    run_windows()!

--cytest: pass
