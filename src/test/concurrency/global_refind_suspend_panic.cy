-- A method that changes an element of a global in place takes the value out, and finds the place once more to move it
-- back. The fiber cannot suspend in that second call: a fiber cancelled there would lose the value (N-249).
type BoxL:
    v [1][]str

global calls int = 0

fn (scope &BoxL) @index_addr(k str) -> scope &[]str:
    calls += 1
    if calls == 2: suspend
    return &self.v[0]

global GL BoxL = BoxL{v: {{'a'}}}

fn work():
    GL['k'].append('b')

f := fiber work()
_ = f.resume()

--cytest: panic
--panic: Cannot suspend while a call finds the place of a global again to put its value back.
--
--[trace]
--@MainPath():16:5 work:
--    GL['k'].append('b')
--    ^
--core:7583:5 @fiber_entry[<FuncSig>]:
--    @call(func, &args)
--    ^
--core:7522:34 Fiber.resume:
--    return @bitCast(FiberStatus, @fiber_resume(self.state))
--                                 ^
--@MainPath():19:5 main:
--_ = f.resume()
--    ^
