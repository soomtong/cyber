--| The bookkeeping of a connection pool, for a module that lends connections to the fibers of a thread, as `redis`,
--| `postgres` and `mysql` do. The module makes and checks connections; a `Core` counts them, keeps the idle ones, and
--| queues the fibers that wait, first come first.
--|
--| `T` is the handle of one connection, a reference such as `^Wire`: it is copied into the list of idle connections. It
--| needs one method, `drop_connection()`, which closes the connection without writing to it: a pool calls it when a
--| connection was idle too long, is too old, or came back unclean, and it may run in a fiber that is being cancelled.
--|
--| `Options.size` must be at least 1, which the module checks before it makes a `Core`. Each lent connection goes back
--| once, by `give_back`: a second time would count it twice.
--|
--| A lent connection goes back with `give_back`, usually from the `@deinit` of the handle that the module lends:
--|
--| ```cy
--| use pool
--|
--| fn (&Pool) get() -> Error!Conn:
--|     if pool.get(self.core)! |w|:
--|         return Conn{w: w, core: self.core}
--|     -- `none`: the pool counted a new connection, which is made here.
--|     slot := pool.Slot[^Wire]{core: self.core}
--|     w := open_wire()!
--|     slot.kept = true
--|     return Conn{w: w, core: self.core}
--|
--| fn (&Conn) @deinit():
--|     pool.give_back(self.core, self.w, self.w.born, self.w.clean())
--| ```
use time

--| A pool is closed, or all its connections stayed lent for longer than `Options.wait`.
type Error error:
    case Closed
    case Exhausted

--| How a pool lends its connections.
type Options:
    --| The most connections at a time, lent and idle together.
    size         int = 10
    --| How long `get` waits for a connection when all of them are lent, before `error.Exhausted`. `none` waits as long
    --| as it takes. Only a fiber waits: on a thread without fibers nothing could give one back, so `get` fails at once.
    wait         ?time.Duration = time.seconds(5)
    --| An idle connection that waited longer than this is closed instead of lent.
    idle_timeout time.Duration = time.minutes(5)
    --| A connection older than this is closed instead of lent, so that the server can be changed under the pool.
    max_lifetime ?time.Duration = none

--| What a pool holds now, for a health check.
type Stats:
    --| The connections that are lent or idle, and the fibers that wait for one.
    open    int
    idle    int
    waiting int

--| The connections of a pool and the fibers that wait for one. Make it with `^pool.Core[T]{opts: opts}` and share the
--| reference. A `Core` that is sent to another thread is empty there, with the same options: a connection cannot be
--| used by two threads.
type Core[T Any]:
    opts     Options
    idle     []Idle[T] = {}
    -- The connections that are lent or idle, and those being made.
    open     int = 0
    closed   bool = false
    waiters  Waiters = {}
    -- The fibers that were woken for a connection and did not take it yet. The others leave one for each.
    promised int = 0

-type Idle[T Any]:
    conn T
    -- When it came back and when it was made, by the monotonic clock.
    at   time.Duration
    born time.Duration

-- The fibers that wait for a connection, in the order they came.
-type Waiters:
    list []Waiter = {}
    next int = 0

-type Waiter:
    id   int
    wake FutureResolver[void]

-- The queue does not go to another thread: its fibers stay here.
fn (&Waiters) @send(dst Thread) -> Waiters:
    return Waiters{}

-- A `Core` that is sent is a new, empty one with the same options: no connection goes to another thread, and the count
-- of the lent ones stays with the thread that lent them.
fn (&Core[]) @send(dst Thread) -> Core[T]:
    return Core[T]{opts: self.opts}

--| An idle connection, the newest, which is the likeliest to be open, or `none` when the caller is to make a new one:
--| the pool counts it from now, so the caller makes a `Slot` at once, before anything waits. When all connections are
--| lent, `get` waits for one to come back, up to `Options.wait`; the fibers that wait get one in the order they came.
--| A fiber that holds all connections and asks for one more waits for itself.
#[runs_script]
fn get(core ^Core[%T]) -> Error!?T:
    if core.closed:
        return error.Closed
    if core.waiters.list.len() == 0 and free(core) > core.promised:
        return lend(core)
    if !time._in_fiber():
        return error.Exhausted
    var end ?time.Duration = none
    if core.opts.wait |wait|:
        end = time.monotonic() + wait
    turn := Turn[T]{core: core, id: core.waiters.next}
    core.waiters.next += 1
    first := true
    while:
        r := FutureResolver.new(void)
        me := Waiter{id: turn.id, wake: r}
        if first:
            core.waiters.list += me
        else:
            -- Woken, and the connection was gone: it waits at the front again.
            core.waiters.list = []Waiter{me} + core.waiters.list
        first = false
        if end |e|:
            time.await_timeout(r.future(), e - time.monotonic()) !else:
                return error.Exhausted
        else:
            r.future().await()
        if core.closed:
            return error.Closed
        core.promised -= 1
        turn.settled = true
        if free(core) > core.promised:
            return lend(core)
        turn.settled = false

-fn lend(core ^Core[%T]) -> ?T:
    while core.idle.pop() |idle|:
        if too_old(core, idle.born):
            idle.conn.drop_connection()
            core.open -= 1
            continue
        return idle.conn
    core.open += 1
    return none

--| Takes back a lent connection made at `born`, once. A `clean` one is kept for the next `get`, unless the pool is closed,
--| full or the connection too old; any other is closed with `drop_connection()`. It writes nothing and does not wait,
--| so it can run in the `@deinit` of a fiber that is being cancelled.
fn give_back(core ^Core[%T], conn T, born time.Duration, clean bool):
    if clean and !core.closed and core.idle.len() < core.opts.size and !too_old(core, born):
        core.idle += Idle[T]{conn: conn, at: time.monotonic(), born: born}
    else:
        conn.drop_connection()
        core.open -= 1
    wake(core)

-fn forget(core ^Core[%T]):
    core.open -= 1
    wake(core)

--| Whether a connection made at `born` is older than `Options.max_lifetime`.
fn too_old(core ^Core[%T], born time.Duration) -> bool:
    if core.opts.max_lifetime |life|:
        return time.monotonic() - born > life
    return false

--| Closes the pool: `get` is `error.Closed` from now, also for the fibers that wait, and each lent connection is closed
--| when it comes back. Returns the idle connections, which the caller closes, as politely as it likes.
fn close(core ^Core[%T]) -> []T:
    core.closed = true
    var res []T = {}
    for core.idle |&idle|:
        res += idle.conn
    core.open -= core.idle.len()
    core.idle = {}
    wake(core)
    return res

--| The connections that the pool holds now.
fn stats(core ^Core[%T]) -> Stats:
    return {open: core.open, idle: core.idle.len(), waiting: core.waiters.list.len()}

-- The connections that can be lent now: the idle ones and the room for new ones.
-fn free(core ^Core[%T]) -> int:
    -- The idle connections that waited too long are under the newer ones.
    while core.idle.len() > 0 and time.monotonic() - core.idle[0].at > core.opts.idle_timeout:
        core.idle[0].conn.drop_connection()
        core.idle = core.idle[1..]
        core.open -= 1
    return core.idle.len() + core.opts.size - core.open

-- Wakes the fibers that wait, first come first, while there is a connection for each, or all when the pool closed.
-fn wake(core ^Core[%T]):
    while core.waiters.list.len() > 0 and (core.closed or free(core) > core.promised):
        first := core.waiters.list[0]
        core.waiters.list = core.waiters.list[1..]
        core.promised += 1
        first.wake.complete()

-- The place of a fiber in the queue. However `get` ends, also when the fiber is cancelled, the fiber leaves the queue,
-- and a connection that was left for it goes to the next one.
-type Turn[T Any]:
    with NoCopy
    core    ^Core[T]
    id      int
    settled bool = false

fn (&Turn[]) @deinit():
    if self.settled:
        return
    core := self.core
    list := core.waiters.list
    for list |i, w|:
        if w.id == self.id:
            core.waiters.list = list[0..i] + list[i + 1..]
            return
    core.promised -= 1
    wake(core)

--| A new connection that the pool counts while the caller makes it. Set `kept` once it is made; when making it fails
--| or the fiber is cancelled, the pool stops counting it as the `Slot` goes out of scope.
type Slot[T Any]:
    with NoCopy
    core ^Core[T]
    kept bool = false

fn (&Slot[]) @deinit():
    if !self.kept:
        forget(self.core)
