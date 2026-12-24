global gs []str = {'a'}

-- The value is not used, but the thread may not even take the address of the global.
fn work(n int) -> int:
    p := *gs
    return n + 1

print((spawn work(3)).await())

--cytest: panic
--panic: Spawned thread panicked: A spawned thread cannot use the global `gs`. A global that holds heap values belongs to the main thread. Pass the value as an argument of `spawn`, and send the result back through the future.
--
--[trace]
--@MainPath():8:7 main:
--print((spawn work(3)).await())
--      ^
