use test

fn foo(a int) -> int:
    return a

type Fn1 = fnsym(int) -> int

type Foo[const FN Fn1] struct:
    a int

fn (&Foo[]) foo() -> int:
    return FN(self.a) + 1

f := Foo[foo]{a: 123}
test.eq(f.foo(), 124)

-- The signature written in place (N-27).
type IntMap[K Any, const HASH fnsym(K) -> int] struct:
    slots []int

fn (&IntMap[]) get(key K) -> int:
    return self.slots[HASH(key) % self.slots.len()]

fn my_hash(s str) -> int:
    return s.len()

m := IntMap[str, my_hash]{slots: {10, 20, 30}}
test.eq(m.get('ab'), 30)

--cytest: pass