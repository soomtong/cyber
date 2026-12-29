-- `sink` is part of the type of a lambda, as for a declared function (N-265).
var h fn(int) -> int = fn(sink x int) => x
print(h(1))

--cytest: error
--CompileError: Expected type `fn(int) -> int`, found `fn(sink int) -> int`.
--
--@MainPath():2:39:
--var h fn(int) -> int = fn(sink x int) => x
--                                      ^~~~
--
