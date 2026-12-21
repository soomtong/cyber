use t 'test'
use os
use time
use meta

-- A spawned thread that panics releases what its values stood for, though nobody awaits its future (N-59: a
-- `Process`, a `Trap`, a `File` or a `Watcher` of the thread stayed until the program ended). Here a running
-- program is stopped and reaped by the thread's panic.

fn start_and_panic(pid_path str) -> !int:
    p := os.cmd({'sh', '-c', 'echo $$; exec sleep 30'}).start()!
    os.write_file(pid_path + '.tmp', p.read_line()!.?)!
    os.cmd({'mv', pid_path + '.tmp', pid_path}).run()!
    panic('stop the thread')
    return 0

-- Whether the process `pid` is there: SIGWINCH does nothing to `sleep`.
fn alive(pid int) -> bool:
    return os.send_signal(pid, .window_change) != error.NotFound

if meta.system() != .windows:
    tmp := os.cmd({'mktemp', '-d'}).read()!.trim()
    pid_path := tmp + '/pid'
    _ = spawn start_and_panic(pid_path)

    text := ''
    for 0..500:
        text = os.read_file(pid_path) !else ''
        if text.len() > 0: break
        time.sleep(time.millis(10))
    pid := int.parse(text.trim())!

    gone := false
    for 0..500:
        if !alive(pid):
            gone = true
            break
        time.sleep(time.millis(10))
    if !gone:
        _ = os.send_signal(pid, .terminate)
    t.eq(true, gone)
    os.cmd({'rm', '-rf', tmp}).run()!

--cytest: pass
