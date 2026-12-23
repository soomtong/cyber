-- docs/agent-guide.md: Rust's `f()?` is `f()!`.
fn f() -> !int:
    return 1
fn g() -> !int:
    return f()?
print(g()!)

--cytest: error
--ParseError: Expected `else`.
--
--@MainPath():5:16:
--    return f()?
--               ^
--
