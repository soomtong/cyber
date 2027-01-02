-- The elements of a vector are sent with their own `@send`, which the check of `spawn` sees (N-301): one that returns
-- a value of this thread panics.
type R:
    s str

fn (&R) @send(dst Thread) -> R:
    return R{s: self.s}

fn f(xs [2]R) -> int:
    return xs[0].s.len()

print(spawn f([_]R{R{s: 'a%{1}'}, R{s: 'b%{2}'}}).await())

--cytest: panic
--panic: A `@send` put a value of this thread into the value that it returns. Send each part with `dst.send`.
--
--[trace]
--core:8529:9 @send_args[<FuncSig>]:
--        @send_verify_end()
--        ^
--core:8546:20 @spawn[<FuncSig>]:
--    thread_args := @send_args(thread, &args)
--                   ^
--@MainPath():12:7 main:
--print(spawn f([_]R{R{s: 'a%{1}'}, R{s: 'b%{2}'}}).await())
--      ^
