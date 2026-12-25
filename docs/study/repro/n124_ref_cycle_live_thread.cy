use os
use time

-- The panic of a `^T` cycle at the end of the program stops the spawned threads before it frees what they use
-- (N-124). Here the thread of a dropped future waits for a running program.

type Node:
    next ?^Node

fn wait_long(started str) -> !int:
    p := os.cmd({'sleep', '3'}).start()!
    os.write_file(started, 'x')!
    p.wait()!
    return 0

fn leak():
    a := ^Node{next: none}
    b := ^Node{next: a}
    a.next = b

fn main() -> !void:
    dir := os.make_temp_dir('cy-cycle')!
    started := dir + '/started'
    _ = spawn wait_long(started)
    for 0..1000:
        if os.file_exists(started): break
        time.sleep(time.millis(5))
    -- The thread is in `wait` now.
    time.sleep(time.millis(50))
    os.remove_dir_all(dir)!
    leak()

