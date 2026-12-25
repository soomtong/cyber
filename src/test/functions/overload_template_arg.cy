use test

-- An overloaded name as a `const` function parameter picks the overload of its signature (N-28).
fn twice(n int) -> int:
    return n * 2
fn twice(s str) -> str:
    return s + s

type Fn1 = fnsym(int) -> int
type Fn2 = fnsym(str) -> str

type Foo[const FN Fn1]:
    a int

fn (&Foo[]) run() -> int:
    return FN(self.a)

type Bar[const FN Fn2]:
    s str

fn (&Bar[]) run() -> str:
    return FN(self.s)

f := Foo[twice]{a: 21}
test.eq(f.run(), 42)
b := Bar[twice]{s: 'ab'}
test.eq(b.run(), 'abab')

--cytest: pass
