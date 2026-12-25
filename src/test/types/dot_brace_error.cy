type P:
    a int

fn f() -> P:
    return .{a: 1}

print(f().a)

--cytest: error
--CompileError: Expected a name after `.`, such as `.name` for a case of the target type. A struct literal takes no `.`: `{a: 1}`.
--
--@MainPath():5:12:
--    return .{a: 1}
--           ^
--
