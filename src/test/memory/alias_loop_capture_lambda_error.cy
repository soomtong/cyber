-- A lambda can run after the loop, whose mark is what checks the list behind the reference (N-57).
p := ^[]str{'a%{1}', 'b%{2}'}
for p.* |&x|:
    f := fn() -> int:
        return x.len()
    print(f())

--cytest: error
--CompileError: A lambda can not capture `x`, which borrows a place that a global or a reference holds: the place is checked only until the last use of `x`, and the lambda can run after it. Borrow the place inside the lambda.
--
--@MainPath():5:16:
--        return x.len()
--               ^
--
