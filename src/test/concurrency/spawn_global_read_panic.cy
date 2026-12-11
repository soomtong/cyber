global names Array[str] = {'a', 'b'}

fn reader() -> int:
    total := 0
    for names |&s|:
        total += s.len()
    return total

f := spawn reader()
names << 'c'
print(f.await())

--cytest: panic
--panic: Spawned thread panicked: A spawned thread cannot use the global `names`: a global that holds heap values belongs to the main thread. Pass the value as an argument of `spawn`, and send the result back through the future.
--
--[trace]
--@MainPath():11:7 main:
--print(f.await())
--      ^
