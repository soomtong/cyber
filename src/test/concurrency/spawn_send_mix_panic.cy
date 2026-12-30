-- A `@send` that makes a part on this thread (`self.s + '!'`) instead of sending it panics at `spawn`: the new thread
-- would free a value of this thread.
type W:
    s str

fn (&W) @send(dst Thread) -> W:
    return W{s: self.s + '!'}

fn (&W) @deinit():
    pass

fn f(w W) -> int:
    return w.s.len()

print(spawn f(W{s: 'a'.repeat(40)}).await())

--cytest: panic
--panic: A `@send` put a value of this thread into the value that it returns. Send each part with `dst.send`.
--
--[trace]
--core:8422:9 @send_args[<FuncSig>]:
--        @send_verify_end()
--        ^
--core:8439:20 @spawn[<FuncSig>]:
--    thread_args := @send_args(thread, &args)
--                   ^
--@MainPath():15:7 main:
--print(spawn f(W{s: 'a'.repeat(40)}).await())
--      ^
