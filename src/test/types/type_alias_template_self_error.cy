-- A template alias cannot name a type built from itself. It crashed the compiler (N-278).
type L[K Any] = ?^L[K]

fn main():
    var x L[int] = none
    print(x == none)

--cytest: error
--CompileError: The type alias is used before its target is known: the target uses the alias, directly or through a field of a type that it makes. Write the target type in its place.
--
--@MainPath():2:19:
--type L[K Any] = ?^L[K]
--                  ^~~~
--@MainPath():2:1:
--type L[K Any] = ?^L[K]
--^~~~~~~~~~~~~~~~~~~~~~
--While specializing `L[int]` here:
--@MainPath():5:11:
--    var x L[int] = none
--          ^~~~~~
--
