-- docs/agent-guide.md: every path returns.
fn f(x int) -> int:
    if x > 0:
        return 1
print(f(1))

--cytest: error
--CompileError: A path through this function ends without a `return`. Return a value on every path.
--
--@MainPath():2:1:
--fn f(x int) -> int:
--^~~~~~~~~~~~~~~~~~~
--
