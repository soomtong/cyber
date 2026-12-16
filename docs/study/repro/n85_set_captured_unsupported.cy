fn setcap() -> int:
    n := ^1
    f := fn() -> int:
        n = ^5
        return n.*
    a := f()
    return a * 10 + n.*
print(setcap())
