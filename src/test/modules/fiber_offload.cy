use t 'test'
use meta
use net
use http
use os
use time

-- A fiber that makes a call that can not be polled (a request of `http`, a command of `os`, a name of `net`)
-- waits for it alone: the call runs on a thread of the worker pool (`docs/decisions/project_io_blocking_model.md`
-- 규칙 4). Each case runs the call beside a fiber that ticks, and the call ends only after the ticks: a call that held
-- the thread would keep the ticks from running, and end at its time limit. No case depends on how fast the machine is.

fn tick(n int, log ^ArrayStore[str]) -> !void:
    for 0..n |i|:
        time.sleep(time.millis(10))
        log << 'tick'

-- Ticks, then lets the server answer.
fn tick_then_connect(n int, port int, log ^ArrayStore[str]) -> !void:
    tick(n, log)!
    _ = net.connect('127.0.0.1', port)!

-- Ticks, then makes the file that the command waits for.
fn tick_then_write(n int, path str, log ^ArrayStore[str]) -> !void:
    tick(n, log)!
    os.write_file(path, '')!

-- An HTTP server on its own thread that answers after something connected to `gate`.
fn gated_server(l net.Listener, gate net.Listener) -> !void:
    conn := l.accept()!
    buf := [1024]byte(0)
    _ = conn.read(buf[..])!
    gate.set_timeout(time.seconds(20))!
    _ = gate.accept()!
    conn.write('HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok')!

fn get(port int, log ^ArrayStore[str]) -> !void:
    res := http.get('http://127.0.0.1:%{port}/')!
    log << 'got %{res.text()!}'

-- `log` has every tick before `last`.
fn ticks_before(log ^ArrayStore[str], ticks int, last str) -> bool:
    if log.len() != ticks + 1:
        return false
    return log[ticks] == last

-- A command that ends once `path` is there.
fn run_wait(path str, log ^ArrayStore[str]) -> !void:
    out := os.cmd({'sh', '-c', 'while [ ! -e "$0" ]; do sleep 0.02; done; echo done', path}).timeout(time.seconds(20)).read()!
    log << out.trim('\n')

-- A `Trap` in a fiber: the wait looks for the signal while the other fibers run.
fn wait_signal(trap &os.Trap, log ^ArrayStore[str]) -> !void:
    t.eq(true, trap.wait(time.millis(30)) == none)
    sig := trap.wait(time.seconds(5)).?
    log << '%{sig}'

fn tick_then_signal(n int, log ^ArrayStore[str]) -> !void:
    tick(n, log)!
    -- After the first wait of `wait_signal`, which has to end without a signal.
    time.sleep(time.millis(60))
    os.send_signal(os.pid(), .user1)!

-- A command that a value of a cancelled fiber runs in its `@deinit` to clean up runs to its end: a cancelled fiber
-- does not wait, so the call waits with the thread.
type Cleanup:
    log ^ArrayStore[str]

fn (&Cleanup) @deinit():
    os.cmd({'sh', '-c', 'sleep 0.05'}).run() !else:
        self.log << 'failed'
        return
    self.log << 'cleaned'

fn cancelled(log ^ArrayStore[str]) -> !void:
    c := Cleanup{log: log}
    time.sleep(time.seconds(5))
    log << 'not cancelled'

-- Two fibers that wait for commands: the thread does not run one of the commands itself, which would hold the other
-- fiber until it ends.
fn run_for(secs str, start time.Duration, log ^ArrayStore[str]) -> !void:
    _ = os.cmd({'sleep', secs}).read()!
    log << '%{secs} %{time.monotonic() - start < time.millis(900)}'

l := net.listen('127.0.0.1', 0)!
port := l.port()
gate := net.listen('127.0.0.1', 0)!
gate_port := gate.port()
_ = spawn gated_server(move l, move gate)
log := ^ArrayStore[str]{}
scope |s|:
    s.start(get, {port, log})
    s.start(tick_then_connect, {5, gate_port, log})
t.eq(true, ticks_before(log, 5, 'got ok'))

-- A name is looked up on a worker thread. An address is not.
fn connect_name(port int, log ^ArrayStore[str]) -> !void:
    _ = net.connect('localhost', port)!
    log << 'connected'

l2 := net.listen('127.0.0.1', 0)!
log2 := ^ArrayStore[str]{}
scope |s|:
    s.start(connect_name, {l2.port(), log2})
t.eq('connected', log2[0])

-- POSIX: `sh` and `user1`.
if meta.system() == .macos or meta.system() == .linux:
    dir := os.make_temp_dir('cy-offload')!
    log3 := ^ArrayStore[str]{}
    scope |s|:
        s.start(run_wait, {dir + '/go', log3})
        s.start(tick_then_write, {5, dir + '/go', log3})
    t.eq(true, ticks_before(log3, 5, 'done'))
    os.remove_dir_all(dir)!

    trap := os.trap({.user1})
    log4 := ^ArrayStore[str]{}
    scope |s|:
        s.start(wait_signal, {&trap, log4})
        s.start(tick_then_signal, {3, log4})
    t.eq(true, ticks_before(log4, 3, 'Signal.user1'))

    log5 := ^ArrayStore[str]{}
    scope |s|:
        s.cancel_after(time.millis(50))
        s.start(cancelled, {log5})
    t.eq(1, log5.len())
    t.eq('cleaned', log5[0])

    log6 := ^ArrayStore[str]{}
    start := time.monotonic()
    scope |s|:
        s.start(run_for, {'1', start, log6})
        s.start(run_for, {'0.1', start, log6})
    t.eq('0.1 true', log6[0])

--cytest: pass
