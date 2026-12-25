use t 'test'
use os
use time
use meta

-- A spawned thread that panics releases what its values stood for, though nobody awaits its future (N-59: a
-- `Process`, a `Trap`, a `File` or a `Watcher` of the thread stayed until the program ended). Here a running
-- program is stopped and reaped by the thread's panic.

-- Starts a program that runs for 30 seconds and writes its pid to `pid_path`.
fn start_sleep(pid_path str) -> !os.Process:
    p := os.cmd({'sh', '-c', 'echo $$; exec sleep 30'}).start()!
    os.write_file(pid_path + '.tmp', p.read_line()!.?)!
    os.cmd({'mv', pid_path + '.tmp', pid_path}).run()!
    return p

fn start_and_panic(pid_path str) -> !int:
    p := start_sleep(pid_path)!
    panic('stop the thread')
    return 0

fn boom() -> !void:
    panic('in a fiber')

-- The panic of a fiber of the thread.
fn start_and_panic_in_fiber(pid_path str) -> !int:
    p := start_sleep(pid_path)!
    scope |s|:
        s.start(boom, {})
    return 0

-- Whether the process `pid` is there: SIGWINCH does nothing to `sleep`.
fn alive(pid int) -> bool:
    return os.send_signal(pid, .window_change) != error.NotFound

-- Waits for the pid in `pid_path`, then for that process to end. Stops it when it does not.
fn ended(pid_path str) -> !bool:
    text := ''
    for 0..500:
        text = os.read_file(pid_path) !else ''
        if text.len() > 0: break
        time.sleep(time.millis(10))
    pid := int.parse(text.trim())!
    for 0..500:
        if !alive(pid): return true
        time.sleep(time.millis(10))
    _ = os.send_signal(pid, .terminate)
    return false

-- A file that a `@send` opens: the thread that it is sent to writes it after the sending thread ended. The end of
-- the sending thread does not close it.
type Out:
    with NoCopy
    path str
    f ?os.File

fn (&Out) @send(dst Thread) -> Out:
    return {path: self.path.@send(dst), f: os.create_file(self.path, false) !else panic('open failed')}

fn write_later(o Out) -> int:
    time.sleep(time.millis(200))
    res := o.f?.write('from child\n')
    if res |r|:
        return r !else -1
    return -2

fn send_and_end(path str) -> int:
    _ = spawn write_later(Out{path: path, f: none})
    return 1

-- The same when the sending thread's result panics in its `@deinit` where another thread awaits it: the thread's
-- body ended without a panic.
type Bomb:
    with NoCopy
    n int

fn (&Bomb) @send(dst Thread) -> Bomb:
    return {n: self.n + 1}

fn (&Bomb) @deinit():
    if self.n == 1:
        panic('in the result')

fn send_and_bomb(path str) -> Bomb:
    _ = spawn write_later(Out{path: path, f: none})
    return {n: 1}

fn await_bomb(path str) -> int:
    return spawn send_and_bomb(path).await().n

-- Waits for `path` to have something.
fn read_when_written(path str) -> str:
    for 0..500:
        text := os.read_file(path) !else ''
        if text.len() > 0: return text
        time.sleep(time.millis(10))
    return ''

if meta.system() != .windows:
    tmp := os.cmd({'mktemp', '-d'}).read()!.trim()

    _ = spawn start_and_panic(tmp + '/pid1')
    r1 := ended(tmp + '/pid1')!
    _ = spawn start_and_panic_in_fiber(tmp + '/pid2')
    r2 := ended(tmp + '/pid2')!

    out := tmp + '/out.txt'
    t.eq(1, spawn send_and_end(out).await())
    text := read_when_written(out)

    out2 := tmp + '/out2.txt'
    _ = spawn await_bomb(out2)
    -- A file that would take the number of a closed one.
    time.sleep(time.millis(100))
    other := os.create_file(tmp + '/other.txt', false)!
    text2 := read_when_written(out2)
    other.close()

    os.cmd({'rm', '-rf', tmp}).run()!
    t.eq(true, r1)
    t.eq(true, r2)
    t.eq('from child\n', text)
    t.eq('from child\n', text2)

--cytest: pass
