-- N-272 (fixed): a compile-time call was not checked for an ambiguous call. Now 'The call is ambiguous: ...' like the
-- call `p(1)` at run time. It printed 2 before.
fn p(a float) -> int:
    return 1
fn p(a ?int) -> int:
    return 2
const E = p(1)
print(E)
