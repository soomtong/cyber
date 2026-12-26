global log Array[str] = {}

type Res:
    with NoCopy
    id int

fn (&Res) @deinit():
    log << 'drop'

fn (&Res) @send(dst Thread) -> Res:
    return Res{id: self.id * 10}

fn make(n int) -> Res:
    return Res{id: n}

f := spawn make(3)
r := f.await()
print(r.id)

--cytest: panic
--panic: Spawned thread panicked: The result's destructor panicked: A spawned thread cannot use the global `log`. A global that holds heap values belongs to the main thread. Pass the value as an argument of `spawn`, and send the result back through the future.
--
--[trace]
--core:6842:5 Future.@receive:
--    @thread_result_done(self.inner.shared_state)
--    ^
--core:6819:9 Future.await:
--        self.@receive()
--        ^
--@MainPath():17:6 main:
--r := f.await()
--     ^
