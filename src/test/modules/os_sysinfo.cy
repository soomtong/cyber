use os
use meta
use t 'test'

t.assert(os.uptime()! > 0)

mem := os.memory()!
t.assert(mem.total > 64 * 1024 * 1024)
t.assert(mem.available > 0)
t.assert(mem.available <= mem.total)

rss := os.process_memory()!
t.assert(rss > 1024 * 1024)
t.assert(rss < mem.total)

-- A directory and a file give the file system that holds them.
disk := os.disk_usage('.')!
t.assert(disk.total > 0)
t.assert(disk.free <= disk.total)
t.assert(disk.available <= disk.free)
t.eq(disk.total, os.disk_usage('src/test/modules/os_sysinfo.cy')!.total)

fn missing() -> os.Error:
    _ = os.disk_usage('no/such/dir') !else |e|:
        return e
    panic('expected an error')

t.eq(error.NotFound, missing())

-- A file on the way is `NotADirectory`, but Windows tells only that the path is not found.
fn under_file() -> os.Error:
    _ = os.disk_usage('src/test/modules/os_sysinfo.cy/x') !else |e|:
        return e
    panic('expected an error')

t.eq(if (meta.system() == .windows) error.NotFound else error.NotADirectory, under_file())

-- A file with a separator at the end is not taken as a directory, on every system.
fn file_as_dir() -> os.Error:
    _ = os.disk_usage('src/test/modules/os_sysinfo.cy/') !else |e|:
        return e
    panic('expected an error')

t.eq(error.NotADirectory, file_as_dir())

-- Windows has no load average and no user ids.
fn check_load_and_ids():
    #if meta.system() == .windows:
        t.assert(os.load_avg() == none)
        t.assert(os.user().uid == none)
    #else:
        load := os.load_avg().?
        t.assert(load.one >= 0.0 and load.five >= 0.0 and load.fifteen >= 0.0)
        u := os.user()
        t.assert(u.uid.? >= 0)
        t.assert(u.gid.? >= 0)

check_load_and_ids()
-- A NUL byte is not cut off.
fn nul() -> os.Error:
    _ = os.disk_usage('.\x00missing') !else |e|:
        return e
    panic('expected an error')

t.eq(error.InvalidArgument, nul())

--cytest: pass
