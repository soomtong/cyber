# pool

The bookkeeping of a connection pool, for a module that lends its own connections to the fibers of a thread: it counts
the connections, keeps the idle ones and queues the fibers that wait for one, first come first. The `redis`,
`postgres` and `mysql` pools are made with it. The module makes and checks the connections; the pool decides which to
lend, keep or drop.

```cy
use pool
use test
use time

type Line:
    id      int
    dropped bool = false

-- Called for a connection that was idle too long, is too old, or came back unclean. It must not write or wait.
fn (&Line) drop_connection():
    self.dropped = true

fn borrow(core ^pool.Core[^Line], next ^int) -> !^Line:
    if pool.get(core)! |line|:
        return line
    -- `none`: the pool counts a new connection from now. The `Slot` stops counting it if making it fails.
    slot := pool.Slot[^Line]{core: core}
    next.* += 1
    line := ^Line{id: next.*}
    slot.kept = true
    return line

core := ^pool.Core[^Line]{opts: {size: 2, wait: time.seconds(1)}}
next := ^0
a := borrow(core, next)!
pool.give_back(core, a, time.monotonic(), true)
test.eq(a.id, borrow(core, next)!.id)
pool.give_back(core, a, time.monotonic(), false)
test.eq(true, a.dropped)
test.eq(0, pool.stats(core).open)
```

## API

| Name | What it does |
| --- | --- |
| `Core[T]` | The connections and the queue. Make it with `^pool.Core[T]{opts: opts}` and share the reference. |
| `Options` | `size` (10), `wait` (5 s), `idle_timeout` (5 min), `max_lifetime` (none). |
| `get(core)` | An idle connection, or `none` when the caller is to make one. Waits in a fiber while all are lent. |
| `Slot[T]` | Counts a connection that is being made; set `kept` once it is made. |
| `give_back(core, conn, born, clean)` | Keeps a clean connection for the next `get`, or drops it. |
| `close(core)` | Closes the pool and returns the idle connections, which the caller closes. |
| `stats(core)`, `too_old(core, born)` | Open and idle connections and the fibers that wait, and whether one made at `born` is past `max_lifetime`. |

`cyber doc --api pool` prints every signature.

## Gotchas

`T` is the handle of a connection, a reference such as `^Wire` (the list of idle connections copies it), with a method
`drop_connection()`. The pool
calls it from `give_back` and `get`, which a cancelled fiber may run in a `@deinit`, so it must close the connection
without writing to it or waiting.

`get` and making the connection must not be separated by a wait: the pool counts the new connection from the moment
`get` returns `none`, and only the `Slot` gives that back when making it fails or the fiber is cancelled.

`Options.size` must be at least 1: check it before making a `Core`. A lent connection goes back once; a second
`give_back` counts it twice.

`give_back` needs the time at which the connection was made, by `time.monotonic()`, for `max_lifetime`. It runs from
the `@deinit` of the handle that the module lends, so a connection goes back however the borrower's scope ends.

Without a fiber, a full pool is `error.Exhausted` at once: nothing could give a connection back while the thread waits.
A `Core` sent to another thread is empty there, with the same options, since a connection cannot be shared between
threads.

## See also

[redis](redis.md), [postgres](postgres.md) and [mysql](mysql.md), whose `Pool` is made with it.
