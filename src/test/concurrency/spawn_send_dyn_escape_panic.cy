-- A copy inside the object of a trait object is counted too: one that a `@send` keeps elsewhere panics at `spawn`.
type Shape trait:
    fn area() -> int

type Node:
    v int

global kept ?^Node = none

type Holder:
    with Shape
    with NoCopy
    n ^Node

fn (&Holder) @send(dst Thread) -> Holder:
    kept = dst.send(&self.n)
    return Holder{n: dst.send(&self.n)}

fn (&Holder) @deinit():
    pass

fn (&Holder) area() -> int:
    return self.n.v

fn g(x ^Dyn[Shape]) -> int:
    return x.area()

_ = spawn g(^Holder{n: ^Node{v: 1}})

--cytest: panic
--panic: A `@send` kept a copy that it made for the new thread outside of the value that it returns.
--
--[trace]
--core:8505:9 @send_args[<FuncSig>]:
--        @send_verify_end()
--        ^
--core:8522:20 @spawn[<FuncSig>]:
--    thread_args := @send_args(thread, &args)
--                   ^
--@MainPath():28:5 main:
--_ = spawn g(^Holder{n: ^Node{v: 1}})
--    ^
