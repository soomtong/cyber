-- A `@send` that keeps a copy of a closure outside of the value that it returns panics at `spawn` (N-301).
global kept ?Func[fn() -> int] = none

type W:
    f Func[fn() -> int]

fn (&W) @send(dst Thread) -> W:
    kept = dst.send(&self.f)
    return W{f: dst.send(&self.f)}

fn (&W) @deinit():
    pass

fn g(w W) -> int:
    return w.f()

k := 3
_ = spawn g(W{f: fn() -> int => k})

--cytest: panic
--panic: A `@send` kept a copy that it made for the new thread outside of the value that it returns.
--
--[trace]
--core:8496:9 @send_args[<FuncSig>]:
--        @send_verify_end()
--        ^
--core:8513:20 @spawn[<FuncSig>]:
--    thread_args := @send_args(thread, &args)
--                   ^
--@MainPath():18:5 main:
--_ = spawn g(W{f: fn() -> int => k})
--    ^
