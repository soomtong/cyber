-- The `@send` of an argument of `s.spawn` cannot suspend in a fiber either (N-125).

type W:
    with NoCopy
    n int
fn (&W) @send(dst Thread) -> W:
    suspend
    return W{n: self.n}
fn take(w W) -> int:
    return w.n
fn member() -> !void:
    scope |s|:
        f := s.spawn(take, {W{n: 1}})
        print(f.await())
fn run() -> !void:
    scope |s|:
        s.start(member, {})
run()!

--cytest: panic
--panic: Cannot suspend while a list or a map runs the `hash`, `==`, `@copy` or `@deinit` of an element, or while `spawn` or `await` runs a `@send`.
--
--[trace]
--@MainPath():7:5 W.@send:
--    suspend
--    ^
--core:4869:24 @send[W]:
--                return src.@send(dst)
--                       ^
--core:8451:58 @send_args[<FuncSig>]:
--        @ptr_init(*meta.access(thread_args, param_name), @send(thread, *meta.access(*args, param_name)))
--                                                         ^
--core:8196:20 Scope.spawn:
--    thread_args := @send_args(thread, &args)
--                   ^
--@MainPath():13:14 member:
--        f := s.spawn(take, {W{n: 1}})
--             ^
--core:8398:9 @scope_entry[<FuncSig>]:
--        @call(func, args) !else |err|:
--        ^
--core:8343:34 Scope.run:
--        if @bitCast(FiberStatus, @fiber_resume(child)) == .done:
--                                 ^
--core:8233:5 Scope.join:
--    self.run()
--    ^
--core:8288:12 @scope_join:
--    return s.join()
--           ^
--@MainPath():16:5 run:
--    scope |s|:
--    ^
--@MainPath():18:1 main:
--run()!
--^
