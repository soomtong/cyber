use t 'test'
use os
use meta
use time

fn twice() -> !int:
    other := os.trap({.user1})
    os.send_signal(os.pid(), .user1)!
    return int(other.wait())

t.eq(true, os.pid() > 0)

if meta.system() != .windows:
    -- Signals are caught while the Trap lives, in the order of their case when several came.
    trap := os.trap({.user1, .user2})
    t.eq(true, trap.try_wait() == none)
    os.send_signal(os.pid(), .user2)!
    os.send_signal(os.pid(), .user1)!
    os.send_signal(os.pid(), .user1)!
    t.eq(os.Signal.user1, trap.wait(time.seconds(1)).?)
    t.eq(os.Signal.user1, trap.try_wait().?)
    t.eq(os.Signal.user2, trap.wait())
    t.eq(true, trap.try_wait() == none)
    t.eq(true, trap.wait(time.millis(10)) == none)

    -- Another Trap of the same signal gets what comes after it was made; both get it.
    t.eq(int(os.Signal.user1), twice()!)
    t.eq(os.Signal.user1, trap.wait(time.seconds(1)).?)

    -- No process; a pid that POSIX reads as a group, or that does not fit.
    t.eq(error.NotFound, os.send_signal(0x7ffffff0, .user1).unwrap_error())
    t.eq(error.InvalidArgument, os.send_signal(0, .user1).unwrap_error())
    t.eq(error.InvalidArgument, os.send_signal(-1, .user1).unwrap_error())
    t.eq(error.InvalidArgument, os.send_signal(1 << 40, .user1).unwrap_error())
else:
    t.eq(error.Unsupported, os.send_signal(os.pid(), .user1).unwrap_error())

--cytest: pass
