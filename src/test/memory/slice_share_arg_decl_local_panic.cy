-- The check for a local that borrows an element also runs before the call that gives a new local its first value.
type It:
    s str

fn put(a &&It) -> int:
    a.* = It{s: 'new'.concat('!')}
    print('put')
    return 0

fn main():
    xs := []It{It{s: 'a'.concat('!')}, It{s: 'b'.concat('!')}}
    ys := xs
    o := &ys[0]
    v := put(&&xs[0])
    print(o.s)
    print(v)

--cytest: panic
--panic: Cannot change `xs[0]` while a local borrows `ys[0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():14:14 main:
--    v := put(&&xs[0])
--             ^
--@MainPath(): main
