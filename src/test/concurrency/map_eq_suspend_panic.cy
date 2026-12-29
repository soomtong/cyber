-- The `==` of a map key cannot suspend either (N-245).
type K:
    s str

fn (&K) hash() -> int:
    return 1

fn (&K) `==`(o &K) -> bool:
    suspend
    return self.s == o.s

fn work():
    m := Map[K, int]{}
    m[K{s: 'a'}] = 1
    m[K{s: 'b'}] = 2

f := fiber work()
_ = f.resume()

--cytest: panic
--panic: Cannot suspend while a list or a map runs the `hash`, `==`, `@copy` or `@deinit` of an element, or while `await` runs the `@send` of a result.
--
--[trace]
--@MainPath():15:5 work:
--    m[K{s: 'b'}] = 2
--    ^
--core:7636:5 @fiber_entry[<FuncSig>]:
--    @call(func, args)
--    ^
--core:7574:34 Fiber.resume:
--    return @bitCast(FiberStatus, @fiber_resume(self.state))
--                                 ^
--@MainPath():18:5 main:
--_ = f.resume()
--    ^
