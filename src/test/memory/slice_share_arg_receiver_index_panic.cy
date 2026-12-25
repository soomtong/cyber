-- The index of a receiver runs code. The arguments are still checked.
type It:
    s str

fn make(s str) -> It:
    return It{s: s.concat('!')}

fn show(o &It, a &&It) -> int:
    a.* = make('new')
    print(o.s)
    return 0

fn zero() -> int:
    return 0

fn (&&It) add(n int):
    self.s = 'n'

fn main():
    xs := []It{make('a'), make('b')}
    ys := xs
    zs := []It{make('c')}
    zs[zero()].add(show(&ys[0], &&xs[0]))

--cytest: panic
--panic: Cannot pass an exclusive borrow of `xs[0]` together with a borrow of `ys[0]`, which shares its memory, because the function could free what the borrow points to.
--
--[trace]
--@MainPath():23:33 main:
--    zs[zero()].add(show(&ys[0], &&xs[0]))
--                                ^
--@MainPath(): main
