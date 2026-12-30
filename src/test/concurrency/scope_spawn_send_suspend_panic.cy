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
--core:4812:24 @send[W]:
--                return src.@send(dst)
--                       ^
--core:7795:58 Scope.spawn:
--        @ptr_init(*meta.access(thread_args, param_name), @send(thread, *meta.access(args, param_name)))
--                                                         ^
--@MainPath():13:14 member:
--        f := s.spawn(take, {W{n: 1}})
--             ^
--core:7997:9 @scope_entry[<FuncSig>]:
--        @call(func, args) !else |err|:
--        ^
--core:7942:34 Scope.run:
--        if @bitCast(FiberStatus, @fiber_resume(child)) == .done:
--                                 ^
--core:7832:5 Scope.join:
--    self.run()
--    ^
--core:7887:12 @scope_join:
--    return s.join()
--           ^
--@MainPath():16:5 run:
--    scope |s|:
--    ^
--@MainPath():18:1 main:
--run()!
--^
