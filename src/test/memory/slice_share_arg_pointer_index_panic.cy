-- The index of a raw pointer argument runs code that changes the index of a later argument.
type It:
    s str

fn make(s str) -> It:
    return It{s: s.concat('!')}

fn show(o &It, a &&It) -> int:
    a.* = make('new')
    print(o.s)
    return 0

fn prev(k &&int) -> int:
    k.* -= 1
    return 0

fn take(p Ptr[It], r int):
    _ = r

fn main():
    xs := []It{make('a'), make('b')}
    ys := xs
    zs := []It{make('c'), make('d')}
    k := 1
    take(*zs[prev(&&k)], show(&ys[k], &&xs[0]))

--cytest: panic
--panic: Cannot pass an exclusive borrow of `xs[0]` together with a borrow of `ys[k]`, which shares its memory, because the function could free what the borrow points to.
--
--[trace]
--@MainPath():25:39 main:
--    take(*zs[prev(&&k)], show(&ys[k], &&xs[0]))
--                                      ^
--@MainPath(): main
