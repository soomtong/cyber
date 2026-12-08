use time

-- `await` suspends the fiber while it borrows `G[0]`: another fiber that changes `G` meanwhile would free what the
-- call reads when it resumes.
global G []Future[int] = {}

fn slow() -> int:
    time.sleep(time.millis(100))
    return 7

fn waiter() -> !void:
    v := G[0].await()
    print(v)

fn clearer() -> !void:
    time.sleep(time.millis(20))
    G = {}

G << spawn slow()
scope |s|:
    s.start(waiter, {})
    s.start(clearer, {})

--cytest: panic
--panic: Cannot change `G` while a call or a loop up the stack borrows `G[0]`, which shares its memory: the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():17:5 clearer:
--    G = {}
--    ^
--core:6807:13 @scope_entry[<FuncSig>]:
--            @call(func, &args)!
--            ^
--core:6769:34 Scope.run:
--        if @bitCast(FiberStatus, @fiber_resume(child)) == .done:
--                                 ^
--core:6675:5 Scope.join:
--    self.run()
--    ^
--core:6728:12 @scope_join:
--    return s.join()
--           ^
--@MainPath():20:1 main:
--scope |s|:
--^
