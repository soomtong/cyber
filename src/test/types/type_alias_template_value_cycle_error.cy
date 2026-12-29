-- A template alias of a struct that holds the alias by value is an error and not a crash (N-278).
type Node[K Any]:
    v    K
    next L[K]
type L[K Any] = ?Node[K]

fn main():
    var x L[int] = none
    print(x == none)

--cytest: error
--CompileError: The type alias is used before its target is known: the target uses the alias, directly or through a field of a type that it makes. Write the target type in its place.
--
--@MainPath():4:10:
--    next L[K]
--         ^~~~
--@MainPath():5:18:
--type L[K Any] = ?Node[K]
--                 ^~~~~~~
--@MainPath():5:1:
--type L[K Any] = ?Node[K]
--^~~~~~~~~~~~~~~~~~~~~~~~
--While specializing `L[int]` here:
--@MainPath():8:11:
--    var x L[int] = none
--          ^~~~~~
--
