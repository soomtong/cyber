-- `join` borrows the scope while its fibers run. A fiber that replaces the scope meanwhile would free what `join`
-- reads when the fiber suspends.
fn bad(s ^Scope):
    suspend
    s.* = Scope.new()

dyn := ^Scope.new()
dyn.*.start(bad, {dyn})
dyn.*.join()!

--cytest: panic
--panic: Cannot change `s.*` while a call or a loop up the stack borrows `dyn.*`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():5:5 bad:
--    s.* = Scope.new()
--    ^
--core:7581:9 @scope_entry[<FuncSig>]:
--        @call(func, &args)
--        ^
--core:7529:34 Scope.run:
--        if @bitCast(FiberStatus, @fiber_resume(child)) == .done:
--                                 ^
--core:7419:5 Scope.join:
--    self.run()
--    ^
--@MainPath():9:1 main:
--dyn.*.join()!
--^
