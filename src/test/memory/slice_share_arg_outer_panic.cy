-- An argument of an outer call changes the length that the index of an exclusive borrow reads. The check runs before that
-- argument, so it covers the whole list (N-218).
type It:
    s str

global n []int = {0, 0, 0, 0, 0}

fn pick(scope o &It) -> scope &It:
    n = {0}
    return o

fn put(a &&It) -> int:
    a.* = It{s: 'ne'.concat('w')}
    return 1

fn eat(o &It, r int):
    _ = r

fn main():
    xs := []It{It{s: 'a'.concat('!')}, It{s: 'b'.concat('!')}}
    ys := xs
    other := It{s: 'c'}
    o := &ys[1]
    eat(pick(&other), put(&&xs[n.len()]))
    print(o.s)

--cytest: panic
--panic: Cannot change `xs[n.len()]` while a local borrows `ys[1]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():24:27 main:
--    eat(pick(&other), put(&&xs[n.len()]))
--                          ^
--@MainPath(): main
