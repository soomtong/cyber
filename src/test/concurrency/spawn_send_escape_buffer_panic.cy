-- A list has no reference count: a copy kept in a global is found by the number of buffers that the transfer made
-- (N-301).
global kept Array[int] = {}

type W:
    xs Array[int]

fn (&W) @send(dst Thread) -> W:
    kept = dst.send(&self.xs)
    return W{xs: dst.send(&self.xs)}

fn (&W) @deinit():
    pass

fn f(w W) -> int:
    return w.xs.len()

var xs Array[int] = {}
xs += 1
print(spawn f(W{xs: xs}).await())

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
--@MainPath():20:7 main:
--print(spawn f(W{xs: xs}).await())
--      ^
