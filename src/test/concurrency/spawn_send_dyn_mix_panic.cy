-- A `@send` that puts the original trait object into the value that it returns panics at `spawn` (N-301).
type Shape trait:
    fn area() -> int

type Sq:
    with Shape
    s int

fn (&Sq) area() -> int:
    return self.s

type W:
    x ^Dyn[Shape]

fn (&W) @send(dst Thread) -> W:
    return W{x: self.x}

fn (&W) @deinit():
    pass

fn g(w W) -> int:
    return w.x.area()

_ = spawn g(W{x: ^Sq{s: 2}})

--cytest: panic
--panic: A `@send` put a value of this thread into the value that it returns. Send each part with `dst.send`.
--
--[trace]
--core:8424:9 @send_args[<FuncSig>]:
--        @send_verify_end()
--        ^
--core:8441:20 @spawn[<FuncSig>]:
--    thread_args := @send_args(thread, &args)
--                   ^
--@MainPath():24:5 main:
--_ = spawn g(W{x: ^Sq{s: 2}})
--    ^
