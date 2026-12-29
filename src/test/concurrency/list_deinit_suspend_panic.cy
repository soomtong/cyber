-- The `@deinit` of an element cannot suspend while a list runs it (`remove`): a fiber cancelled there would leave the
-- element destructed but still in the list (N-238).
type D:
    n int

fn (&D) @deinit():
    suspend

global L []D = {}

fn work():
    L.remove(0)

-- `suspend` does nothing outside a fiber, as in the `@deinit` of the temporaries here.
L.append(D{n: 1})
L.append(D{n: 2})
f := fiber work()
_ = f.resume()

--cytest: panic
--panic: Cannot suspend while a list or a map runs the `hash`, `==`, `@copy` or `@deinit` of an element, or while `await` runs the `@send` of a result.
--
--[trace]
--@MainPath():12:5 work:
--    L.remove(0)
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
