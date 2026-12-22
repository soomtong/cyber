use test
use os
use time

-- A command of `os` that the entry of a scope's thread runs goes on that thread, not on another thread of the pool:
-- the cancel can not stop the thread during the command, and the command ends before the block. Handed to the pool,
-- it would still run after the block.

fn run(path str) -> !int:
    os.write_file(path + '.start', 'x')!
    -- The path is an argument, not a part of the script: `sh` would drop the `\` of a Windows path.
    os.cmd({'sh', '-c', 'sleep 0.3; echo x > "$1"', 'sh', path + '.cmd'}).run()!
    return 1

fn go(path str) -> !void:
    scope |s|:
        _ = s.spawn(run, {path})
        for 0..2000:
            _ = os.read_file(path + '.start') !else:
                time.sleep(time.millis(5))
                continue
            break
        s.cancel_after(time.millis(1))

dir := os.make_temp_dir('cy-scope-cmd')!
start := time.monotonic()
go(dir + '/a')!
test.eq((time.monotonic() - start).millis() >= 250, true)
-- The command wrote its file before the block ended.
test.eq(os.read_file(dir + '/a.cmd')!, 'x\n')
os.remove_dir_all(dir)!

--cytest: pass
