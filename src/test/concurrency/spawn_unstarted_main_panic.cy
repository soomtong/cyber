use time

-- The main thread panics while another thread is in the `@send` of a `spawn`: the thread that was made for it is
-- freed (N-125).

type Slow:
    with NoCopy
    n int

fn (&Slow) @send(dst Thread) -> Slow:
    n := 0
    while true:
        n += 1
    return Slow{n: n}

fn take_slow(s Slow) -> int:
    return s.n

fn keep_spawning() -> int:
    n := 0
    while true:
        _ = spawn take_slow(Slow{n: n})
        n += 1
    return n

_ = spawn keep_spawning()
time.sleep(time.millis(50))
panic('main')

--cytest: panic
--panic: main
--
--[trace]
--@MainPath():28:1 main:
--panic('main')
--^
