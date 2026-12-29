-- A template alias of a type is a member of the type, so its name cannot be another member's (N-197).
type P:
    a int
type P::Two = int
type P::Two[K Any] = [3]K
print(1)

--cytest: error
--CompileError: `Two` has already been declared as a `type_alias`.
--
--@MainPath():5:1:
--type P::Two[K Any] = [3]K
--^~~~~~~~~~~~~~~~~~~~~~~~~
--First declared at:
--@MainPath():4:1:
--type P::Two = int
--^~~~~~~~~~~~~~~~~
--
