-- N-244 (fixed): an `if` expression or a literal in parentheses did not get the literal round of overloads, and the
-- ambiguity check skipped it. Prints `?str` twice. `p(if (c) 1 else 2)` is now 'The call is ambiguous: ...' like `p(1)`.
fn q(a int) -> str:
    return 'int'
fn q(a ?str) -> str:
    return '?str'
c := true
print(q(if (c) 'a' else 'b'))
print(q(('a')))
