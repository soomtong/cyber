-- A `@send` that puts the original box into the value instead of a copy panics at `spawn`.
type Node:
    v int

type B:
    n ^Node

fn (&B) @send(dst Thread) -> B:
    return B{n: self.n}

fn (&B) @deinit():
    pass

fn f(b B) -> int:
    return b.n.v

print(spawn f(B{n: ^Node{v: 3}}).await())

--cytest: panic
--panic: A `@send` put a value of this thread into the value that it returns. Send each part with `dst.send`.
--
--[trace]
--core:8459:9 @send_args[<FuncSig>]:
--        @send_verify_end()
--        ^
--core:8476:20 @spawn[<FuncSig>]:
--    thread_args := @send_args(thread, &args)
--                   ^
--@MainPath():17:7 main:
--print(spawn f(B{n: ^Node{v: 3}}).await())
--      ^
