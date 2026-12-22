use time

fn nap(ms int) -> int:
    time.sleep(time.millis(ms))
    return ms

-- The scope cancelled the thread: its future has no result.
sc := Scope.new()
f := sc.spawn(nap, {5000})
sc.cancel_after(time.millis(10))
sc.join()!
print(f.await())

--cytest: panic
--panic: The spawned thread was cancelled.
--
--[trace]
--core:6476:5 Future.await:
--    @await_(as[&FutureValue[T]] self.inner)
--    ^
--@MainPath():12:7 main:
--print(f.await())
--      ^
