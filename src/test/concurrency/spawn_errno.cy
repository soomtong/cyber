use t 'test'
use os
use time

-- A spawned thread reads its own `errno`. `lc.errno` was an extern global bound to one address, the `errno` of the
-- main thread, so the error of a call that failed on a worker was the main thread's last one: here
-- `AlreadyExists` instead of `NotFound`, and `InvalidArgument` for sockets in `net`.
fn missing(path str) -> os.Error:
    return os.open_file(path, .read).unwrap_error()

dir := os.make_temp_dir('cy-errno-')!
t.eq(error.AlreadyExists, os.create_dir(dir).unwrap_error())
var tasks []Future[os.Error] = {}
for 0..8:
    tasks += spawn missing(dir + '/no-such-file')
-- The workers take the tasks: an `await` right away could run one on the main thread.
time.sleep(time.millis(200))
for tasks |task|:
    t.eq(error.NotFound, task.await())
t.eq(error.AlreadyExists, os.create_dir(dir).unwrap_error())
os.remove_dir(dir)!

--cytest: pass
