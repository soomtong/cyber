-- A `hash` or `==` of a map key cannot suspend. A fiber cancelled there would leave the map half changed: a global map
-- that the assignment took out, or entries that `resize` did not move yet (N-237, N-238, N-245).
type K:
    s str

fn (&K) hash() -> int:
    suspend
    return self.s.len()

fn work():
    m := Map[K, int]{}
    m[K{s: 'a'}] = 1

f := fiber work()
_ = f.resume()

--cytest: panic
--panic: Cannot suspend while a list or a map runs the `hash`, `==`, `@copy` or `@deinit` of an element, or while `spawn` or `await` runs a `@send`.
--
--[trace]
--@MainPath():12:5 work:
--    m[K{s: 'a'}] = 1
--    ^
--core:8113:5 @fiber_entry[<FuncSig>]:
--    @call(func, args)
--    ^
--core:8051:34 Fiber.resume:
--    return @bitCast(FiberStatus, @fiber_resume(self.state))
--                                 ^
--@MainPath():15:5 main:
--_ = f.resume()
--    ^
