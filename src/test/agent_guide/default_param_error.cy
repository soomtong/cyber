-- docs/agent-guide.md: no default parameter values.
fn f(a int = 1) -> int:
    return a

--cytest: error
--ParseError: Expected `,`.
--
--@MainPath():2:12:
--fn f(a int = 1) -> int:
--           ^
--
