use time

-- `await` suspends the fiber while it borrows `G[0]`: another fiber that changes `G` meanwhile would free what the
-- call reads when it resumes.
global G []Future[void] = {}

fn waiter() -> !void:
    G[0].await()
    print('done')

fn clearer() -> !void:
    time.sleep(time.millis(20))
    G = {}

G << time.after(time.millis(100))
scope |s|:
    s.start(waiter, {})
    s.start(clearer, {})

--cytest: panic
--panic: Cannot change `G` while a call or a loop up the stack borrows `G[0]`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():13:5 clearer:
--    G = {}
--    ^
--core:8366:9 @scope_entry[<FuncSig>]:
--        @call(func, args) !else |err|:
--        ^
--core:8311:34 Scope.run:
--        if @bitCast(FiberStatus, @fiber_resume(child)) == .done:
--                                 ^
--core:8201:5 Scope.join:
--    self.run()
--    ^
--core:8256:12 @scope_join:
--    return s.join()
--           ^
--@MainPath():16:1 main:
--scope |s|:
--^
