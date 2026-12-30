-- A copy put into the payload of the original box escapes too.
type Node:
    v    int
    next ?^Node

type B:
    n ^Node

fn (&B) @send(dst Thread) -> B:
    c := dst.send(&self.n)
    self.n.next = c
    return B{n: c}

fn (&B) @deinit():
    pass

fn f(b B) -> int:
    return b.n.v

print(spawn f(B{n: ^Node{v: 3, next: none}}).await())

--cytest: panic
--panic: A `@send` kept a copy that it made for the new thread outside of the value that it returns.
--
--[trace]
--core:8313:9 @send_args[<FuncSig>]:
--        @send_verify_end()
--        ^
--core:8330:20 @spawn[<FuncSig>]:
--    thread_args := @send_args(thread, &args)
--                   ^
--@MainPath():20:7 main:
--print(spawn f(B{n: ^Node{v: 3, next: none}}).await())
--      ^
