-- A named argument in a method call.
type Counter:
    total int

fn (&&Counter) add(n int):
    self.total += n

c := Counter{total: 0}
c.add(n: 2)

--cytest: error
--CompileError: Cyber has no named arguments. Pass `n` by position. A function with optional settings takes a struct with default field values, and the call passes `{n: ...}`.
--
--@MainPath():9:7:
--c.add(n: 2)
--      ^~~~
--
