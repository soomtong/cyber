-- An empty array is expandable but is not an immutable type.
const a ^int = ^123

--cytest: error
--CompileError: A constant cannot have the type `^int`.
--
--@MainPath():2:9:
--const a ^int = ^123
--        ^~~~
--