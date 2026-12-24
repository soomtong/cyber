-- A lambda can run after the loop, whose mark is what checks the list behind the reference (N-57).
p := ^[]str{'a%{1}', 'b%{2}'}
for p.* |&x|:
    f := fn() -> int:
        return x.len()
    print(f())

--cytest: error
--CompileError: A lambda cannot capture `x`, which borrows a place that a global or a reference holds. The place is checked only until the last use of `x`, but the lambda can run after it. Borrow the place inside the lambda.
--
--@MainPath():5:16:
--        return x.len()
--               ^
--
