-- The check of the arguments runs before the call that gives a new local its first value.
type It:
    s str

fn make(s str) -> It:
    return It{s: s.concat('!')}

fn show(o &It, a &&It) -> int:
    a.* = make('new')
    print(o.s)
    return 0

fn main():
    xs := []It{make('a'), make('b')}
    ys := xs
    v := show(&ys[0], &&xs[0])
    print(v)

--cytest: panic
--panic: Cannot pass an exclusive borrow of `xs[0]` together with a borrow of `ys[0]`, which shares its memory, because the function could free what the borrow points to.
--
--[trace]
--@MainPath():16:23 main:
--    v := show(&ys[0], &&xs[0])
--                      ^
--@MainPath(): main
