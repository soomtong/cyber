-- The `@send` of a choice is checked too: one that keeps a copy panics at `spawn` (N-301).
type Node:
    v int

global kept ?^Node = none

type Msg enum:
    case node ^Node
    case none_

fn (&Msg) @send(dst Thread) -> Msg:
    switch self.*:
        case .node |&n|:
            kept = dst.send(n)
            return Msg.node(dst.send(n))
        case .none_:
            return Msg.none_

fn (&Msg) @deinit():
    pass

fn f(m Msg) -> int:
    return 1

print(spawn f(Msg.node(^Node{v: 3})).await())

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
--@MainPath():25:7 main:
--print(spawn f(Msg.node(^Node{v: 3})).await())
--      ^
