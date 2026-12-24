-- A fiber suspended in `Future.wait_any(box.span())` borrows the list of `box ^[]Future[int]` until the call returns.
-- Changing it through `box` panics (N-11: the receiver of `box.span()` is checked like `box.*.span()`).
fn any_boxed(box ^[]Future[int], out ^int):
    out.* = Future.wait_any(box.span())

re := FutureResolver.new(int)
rf := FutureResolver.new(int)
box := ^[]Future[int]{re.future(), rf.future()}
out := ^-1
f := fiber any_boxed(box, out)
_ = f.resume()
box.* = []Future[int]{}

--cytest: panic
--panic: Cannot change `box.*` while a call or a loop up the stack borrows `box.span()`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():12:1 main:
--box.* = []Future[int]{}
--^
