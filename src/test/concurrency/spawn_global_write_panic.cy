global g []str = {}

fn writer() -> int:
    g = {'x', 'y'}
    return 1

f := spawn writer()
print(f.await())

--cytest: panic
--panic: Spawned thread panicked: A spawned thread cannot use the global `g`: a global that holds heap values belongs to the main thread. Pass the value as an argument of `spawn`, and send the result back through the future.
--
--[trace]
--@MainPath():8:7 main:
--print(f.await())
--      ^
