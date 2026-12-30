-- The `@send` of an argument of `spawn` cannot `await` in a fiber, also when the future is done (N-125).

type W:
    with NoCopy
    n int
fn one() -> int:
    return 7
fn (&W) @send(dst Thread) -> W:
    f := spawn one()
    return W{n: self.n + f.await()}
fn take(w W) -> int:
    return w.n
fn go():
    print((spawn take(W{n: 1})).await())
f := fiber go()
while f.resume() != .done:
    pass
print('end')

--cytest: panic
--panic: Cannot await while a list or a map runs the `hash`, `==`, `@copy` or `@deinit` of an element, or while `spawn` or `await` runs a `@send`.
--
--[trace]
--core:7156:5 Future.await:
--    @await_(as[&FutureValue[T]] self.inner)
--    ^
--@MainPath():10:26 W.@send:
--    return W{n: self.n + f.await()}
--                         ^
--core:4812:24 @send[W]:
--                return src.@send(dst)
--                       ^
--core:8036:58 @spawn[<FuncSig>]:
--        @ptr_init(*meta.access(thread_args, param_name), @send(thread, *meta.access(args, param_name)))
--                                                         ^
--@MainPath():14:12 go:
--    print((spawn take(W{n: 1})).await())
--           ^
--core:7707:5 @fiber_entry[<FuncSig>]:
--    @call(func, args)
--    ^
--core:7645:34 Fiber.resume:
--    return @bitCast(FiberStatus, @fiber_resume(self.state))
--                                 ^
--@MainPath():16:7 main:
--while f.resume() != .done:
--      ^
