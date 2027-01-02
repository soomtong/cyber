-- A `@send` that puts the original closure into the value that it returns panics at `spawn` (N-301).
type W:
    f Func[fn() -> int]

fn (&W) @send(dst Thread) -> W:
    return W{f: self.f}

fn (&W) @deinit():
    pass

fn g(w W) -> int:
    return w.f()

k := 3
_ = spawn g(W{f: fn() -> int => k})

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
--@MainPath():15:5 main:
--_ = spawn g(W{f: fn() -> int => k})
--    ^
