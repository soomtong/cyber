-- Two template aliases cannot name each other (N-278).
type A[K Any] = B[K]
type B[K Any] = ?A[K]

fn main():
    var x A[int] = none
    print(x == none)

--cytest: error
--CompileError: The type alias is used before its target is known: the target uses the alias, directly or through a field of a type that it makes. Write the target type in its place.
--
--@MainPath():3:18:
--type B[K Any] = ?A[K]
--                 ^~~~
--@MainPath():3:1:
--type B[K Any] = ?A[K]
--^~~~~~~~~~~~~~~~~~~~~
--@MainPath():2:1:
--type A[K Any] = B[K]
--^~~~~~~~~~~~~~~~~~~~
--While specializing `B[int]` here:
--@MainPath():2:17:
--type A[K Any] = B[K]
--                ^~~~
--While specializing `A[int]` here:
--@MainPath():6:11:
--    var x A[int] = none
--          ^~~~~~
--
