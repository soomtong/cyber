-- `Thread.send` is only for the `@send` that `spawn` runs: a thread kept from it cannot be used later.
type Node:
    v int

global saved ?Thread = none

type S:
    a ^Node

fn (&S) @send(dst Thread) -> S:
    saved = dst
    return S{a: dst.send(&self.a)}

fn (&S) @deinit():
    pass

fn f(b S) -> int:
    return b.a.v

_ = spawn f(S{a: ^Node{v: 3}}).await()
n := ^Node{v: 9}
m := saved.?.send(&n)

--cytest: panic
--panic: `Thread.send` is called outside of a `@send` that `spawn` runs.
--
--[trace]
--core:8178:5 Thread.send:
--    @send_check(self)
--    ^
--@MainPath():22:6 main:
--m := saved.?.send(&n)
--     ^
