-- The `@send` of an argument of `spawn` cannot suspend in a fiber: the new thread has not started, and a fiber that
-- stopped there would keep it (N-125).

type W:
    with NoCopy
    n int

fn (&W) @send(dst Thread) -> W:
    suspend
    return W{n: self.n}

fn take(w W) -> int:
    return w.n

fn go() -> void:
    _ = spawn take(W{n: 1})

f := fiber go()
_ = f.resume()

--cytest: panic
--panic: Cannot suspend while a list or a map runs the `hash`, `==`, `@copy` or `@deinit` of an element, or while `spawn` or `await` runs a `@send`.
--
--[trace]
--@MainPath():9:5 W.@send:
--    suspend
--    ^
--core:4859:24 @send[W]:
--                return src.@send(dst)
--                       ^
--core:8429:58 @send_args[<FuncSig>]:
--        @ptr_init(*meta.access(thread_args, param_name), @send(thread, *meta.access(*args, param_name)))
--                                                         ^
--core:8454:20 @spawn[<FuncSig>]:
--    thread_args := @send_args(thread, &args)
--                   ^
--@MainPath():16:9 go:
--    _ = spawn take(W{n: 1})
--        ^
--core:8092:5 @fiber_entry[<FuncSig>]:
--    @call(func, args)
--    ^
--core:8030:34 Fiber.resume:
--    return @bitCast(FiberStatus, @fiber_resume(self.state))
--                                 ^
--@MainPath():19:5 main:
--_ = f.resume()
--    ^
