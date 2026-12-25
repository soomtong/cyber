-- N-223: an argument that a call returns as a borrow runs after a later argument, when the call marks a borrow.
-- Prints `second` before `first`. Arguments are evaluated from left to right.
type It:
    s str

fn (&&It) join(b &It, n int):
    self.s = b.s.concat('%{n}')

fn first(scope o &It) -> scope &It:
    print('first')
    return o

fn second() -> int:
    print('second')
    return 2

xs := []It{It{s: 'a'}, It{s: 'b'}}
other := It{s: 'c'}
xs[1].join(first(&other), second())
