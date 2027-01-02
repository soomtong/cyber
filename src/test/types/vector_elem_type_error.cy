-- An element of a vector literal of another type (`{W{x: 1}, W{x: 1}}` for `[2]V`) is a type error. It was an internal
-- error of the code generator (N-209).
type V:
    x int
type W:
    x int
fn v3(a [2]V) -> int:
    return a[0].x
fn main():
    print(v3({W{x: 1}, W{x: 1}}))

--cytest: error
--CompileError: Expected type `V`, found `W`.
--
--@MainPath():10:15:
--    print(v3({W{x: 1}, W{x: 1}}))
--              ^~~~~~~
--
