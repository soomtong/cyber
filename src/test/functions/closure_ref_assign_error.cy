fn setcap() -> int:
    n := ^1
    f := fn() -> int:
        n = ^5
        return n.*
    return f() * 10 + n.*
print(setcap())

--cytest: error
--CompileError: Cannot assign to `n` in the lambda. The lambda keeps its own copy of the reference `n`, so the assignment would not change the local outside. Change the value that both share instead: `n.* = v`.
--
--@MainPath():4:9:
--        n = ^5
--        ^
--
