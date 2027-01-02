-- An empty list made on this thread can still have a buffer of this thread.
type W:
    xs Array[str]

fn (&W) @send(dst Thread) -> W:
    var c Array[str] = {}
    c += 'z'.repeat(30)
    _ = c.pop()
    return W{xs: move c}

fn (&W) @deinit():
    pass

fn f(w W) -> int:
    return w.xs.len()

print(spawn f(W{xs: {}}).await())

--cytest: panic
--panic: A `@send` put a value of this thread into the value that it returns. Send each part with `dst.send`.
--
--[trace]
--core:8520:9 @send_args[<FuncSig>]:
--        @send_verify_end()
--        ^
--core:8537:20 @spawn[<FuncSig>]:
--    thread_args := @send_args(thread, &args)
--                   ^
--@MainPath():17:7 main:
--print(spawn f(W{xs: {}}).await())
--      ^
