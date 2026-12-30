-- A field of a type that the target of an alias makes cannot use the alias yet: write the target type there. It
-- crashed the compiler (N-278, N-279).
type Node[K Any]:
    v    K
    next L[K]
type L[K Any] = ?^Node[K]

fn main():
    var x L[int] = none
    print(x == none)

--cytest: error
--CompileError: The type alias is used before its target is known: the target uses the alias, directly or through a field of a type that it makes. Write the target type in its place.
--
--@MainPath():5:10:
--    next L[K]
--         ^~~~
--@MainPath():6:19:
--type L[K Any] = ?^Node[K]
--                  ^~~~~~~
--@MainPath():6:1:
--type L[K Any] = ?^Node[K]
--^~~~~~~~~~~~~~~~~~~~~~~~~
--While specializing `L[int]` here:
--@MainPath():9:11:
--    var x L[int] = none
--          ^~~~~~
--
