-- N-263 (fixed): a `sink` parameter whose type starts with `!` did not parse. Prints 3.
type R:
    m Map[str, str]
fn a(sink x !int) -> int:
    return x !else 0
print(a(3))
