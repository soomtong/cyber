-- A `Map` passes a value on to its `HashMap` with a copy, which runs inside the rule too: a fiber cancelled in the
-- `@copy` would leave the global map that the assignment took out empty (N-238).
type C:
    n int

fn (&C) @copy() -> C:
    suspend
    return C{n: self.n}

global M Map[int, C] = {}

fn work():
    M[3] = C{n: 3}

M[1] = C{n: 1}
f := fiber work()
_ = f.resume()

--cytest: panic
--panic: Cannot suspend while a list or a map runs the `hash`, `==`, `@copy` or `@deinit` of an element, or while `await` runs the `@send` of a result.
--
--[trace]
--@MainPath():13:5 work:
--    M[3] = C{n: 3}
--    ^
--core:7636:5 @fiber_entry[<FuncSig>]:
--    @call(func, args)
--    ^
--core:7574:34 Fiber.resume:
--    return @bitCast(FiberStatus, @fiber_resume(self.state))
--                                 ^
--@MainPath():17:5 main:
--_ = f.resume()
--    ^
