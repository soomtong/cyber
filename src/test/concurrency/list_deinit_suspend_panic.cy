-- The `@deinit` of an element cannot suspend while a list runs it (`remove`): a fiber cancelled there would leave the
-- element destructed but still in the list (N-238).
type D:
    n int

fn (&D) @deinit():
    suspend
fn (&D) @copy() -> D:
    return D{n: self.n}

global L []D = {}

fn work():
    L.remove(0)

-- `suspend` does nothing outside a fiber, as in the `@deinit` of the temporaries here.
L.append(D{n: 1})
L.append(D{n: 2})
f := fiber work()
_ = f.resume()

--cytest: panic
--panic: Cannot suspend while a list or a map runs the `hash`, `==`, `@copy` or `@deinit` of an element, or while `spawn` or `await` runs a `@send`.
--
--[trace]
--@MainPath():7:5 D.@deinit:
--    suspend
--    ^
--core:5652:9 @destruct[D]:
--        val.@deinit()
--        ^
--core:2304:5 Slice.remove:
--    @destruct(T, self.ptr + idx)
--    ^
--@MainPath():14:5 work:
--    L.remove(0)
--    ^
--core:8174:5 @fiber_entry[<FuncSig>]:
--    @call(func, args)
--    ^
--core:8112:34 Fiber.resume:
--    return @bitCast(FiberStatus, @fiber_resume(self.state))
--                                 ^
--@MainPath():20:5 main:
--_ = f.resume()
--    ^
