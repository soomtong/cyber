-- N-310: at run time `k(b3())` is an ambiguous call, but `k((b3()))` and `k(b3() + 1)` take the first overload.
fn b3() -> byte:
    return 3
fn k(a int) -> int:
    return 1
fn k(a ?byte) -> int:
    return 2
print(k((b3())))     -- 1, expected the ambiguity error of `k(b3())`
print(k(b3() + 1))   -- 1
