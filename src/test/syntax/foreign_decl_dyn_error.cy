-- `dyn` of older Cyber, and `dyn` as a name still works (src/test/concurrency/scope.cy).
dyn x = 1

--cytest: error
--ParseError: Cyber has no `dyn`. Declare a variable with `x := 1`, or `var x int = 1` for a type.
--
--@MainPath():2:1:
--dyn x = 1
--^
--
