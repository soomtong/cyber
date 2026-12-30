-- A `@send` of an argument that keeps a copy outside of the value that it returns panics at `spawn`: the copy belongs
-- to the new thread, so this thread cannot keep it (N-298).
type Node:
    v int

global kept ?^Node = none

type B:
    n ^Node

fn (&B) @send(dst Thread) -> B:
    kept = dst.send(&self.n)
    return B{n: dst.send(&self.n)}

fn (&B) @deinit():
    pass

fn f(b B) -> int:
    return b.n.v

print(spawn f(B{n: ^Node{v: 3}}).await())

--cytest: panic
--panic: A `@send` kept a copy that it made for the new thread outside of the value that it returns.
--
--[trace]
--core:8422:9 @send_args[<FuncSig>]:
--        @send_verify_end()
--        ^
--core:8439:20 @spawn[<FuncSig>]:
--    thread_args := @send_args(thread, &args)
--                   ^
--@MainPath():21:7 main:
--print(spawn f(B{n: ^Node{v: 3}}).await())
--      ^
