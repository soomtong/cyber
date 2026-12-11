fn spin(T type, n int) -> int:
    s := 0
    for 0..n |i|:
        s += 1
    return s

fn foo(a int) -> int:
    return a
fn foo(a float) -> float:
    return a
fn foo(a str) -> str:
    return a

-- Matching nested overloaded calls analyzes the inner argument again for each candidate of each level. The step
-- limit gives back the discarded analyses, so the work they take has its own limit.
print(foo(foo(foo(foo(foo(spin(int, 500000)))))))

--cytest: error
--CompileError: Compile-time evaluation takes too many steps. Matching overloaded calls analyzes their arguments again for each candidate, and a compile can take at most 4000000 steps counting those. Move the work to run time, or call it outside the overloaded calls.
--
--@MainPath():3:5:
--    for 0..n |i|:
--    ^~~~~~~~~~~~~
--@MainPath():16:27:
--print(foo(foo(foo(foo(foo(spin(int, 500000)))))))
--                          ^~~~~~~~~~~~~~~~~
--
