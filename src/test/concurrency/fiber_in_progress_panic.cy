-- A fiber that is running can not be dropped. Dropping the last reference to it inside its own function panics:
-- `resume` borrows the fiber while its function runs.
type Box:
    f ?Fiber

fn entry(b ^Box):
    b.f = none

b := ^Box{f: none}
b.f = fiber entry(b)
_ = b.f.?.resume()

--cytest: panic
--panic: Cannot change `b.f` while a call or a loop up the stack borrows `b.f.?`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():7:5 entry:
--    b.f = none
--    ^
--core:7296:5 @fiber_entry[<FuncSig>]:
--    @call(func, &args)
--    ^
--core:7235:34 Fiber.resume:
--    return @bitCast(FiberStatus, @fiber_resume(self.state))
--                                 ^
--@MainPath():11:5 main:
--_ = b.f.?.resume()
--    ^
