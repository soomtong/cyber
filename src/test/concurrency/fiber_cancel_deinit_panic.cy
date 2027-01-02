-- A `@deinit` that a cancel runs panics (N-143): the frames under it return to their cancel pads, which have no debug
-- symbols of their own in a release build, and the panic was reported as 'unexpected 4' without a message.
type R:
    with NoCopy
    id int

fn (&&R) @deinit():
    panic('deinit %{self.id}')

fn inner():
    r := R{id: 7}
    suspend
    _ = r.id

fn run():
    inner()

f := fiber run()
_ = f.resume()
_ = f.cancel()

--cytest: panic
--panic: deinit 7
--
--[trace]
--@MainPath():8:5 R.@deinit:
--    panic('deinit %{self.id}')
--    ^
--core:5661:9 @destruct[R]:
--        val.@deinit()
--        ^
--@MainPath():10:1 inner:
--fn inner():
--^
--@MainPath():16:5 run:
--    inner()
--    ^
--core:8180:8 @fiber_entry[<FuncSig>]:
--    if @fiber_cancelled():
--       ^
--core:8108:33 fiber_cancel:
--    while @bitCast(FiberStatus, @fiber_resume(state)) != .done:
--                                ^
--core:8098:12 Fiber.cancel:
--    return fiber_cancel(self.state)
--           ^
--@MainPath():20:5 main:
--_ = f.cancel()
--    ^
