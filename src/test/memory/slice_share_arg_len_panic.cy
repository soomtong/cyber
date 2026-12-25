-- An earlier argument changes the length that the index of an exclusive borrow reads. The check covers the whole list,
-- because it runs before that argument (N-218).
type It:
    s str

global n []int = {0, 0, 0, 0, 0}

fn pick(scope o &It) -> scope &It:
    n = {0}
    return o

fn put(b &It, a &&It):
    a.* = It{s: b.s.concat('!')}

fn main():
    xs := []It{It{s: 'a'.concat('!')}, It{s: 'b'.concat('!')}}
    ys := xs
    other := It{s: 'c'}
    o := &ys[1]
    put(pick(&other), &&xs[n.len()])
    print(o.s)

--cytest: panic
--panic: Cannot change `xs[n.len()]` while a local borrows `ys[1]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():20:23 main:
--    put(pick(&other), &&xs[n.len()])
--                      ^
--@MainPath(): main
