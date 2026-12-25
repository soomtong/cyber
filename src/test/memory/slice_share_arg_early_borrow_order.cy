-- An index is read before a later argument changes it through a borrow or a raw pointer that an earlier statement made.
-- The checks of the inner call do not change that order (N-218).
type It:
    s str

type H:
    k &&int

fn turn(b &It, p &&[]It, k &&int) -> int:
    p.*[0].s = b.s
    k.* = 1 - k.*
    return 2

fn turnPtr(b &It, p &&[]It, k Ptr[int]) -> int:
    p.*[0].s = b.s
    k.* = 1 - k.*
    return 2

fn eat(o &It, r int):
    print('%{o.s} %{r}')

fn add(a int, r int):
    print('%{a} %{r}')

fn borrowed(zs &[]It, lists &&[][]It):
    k := 0
    b := &&k
    eat(&zs[k], turn(&zs[0], &&lists[0], b))

fn held(zs &[]It, lists &&[][]It):
    k := 0
    h := H{k: &&k}
    eat(&zs[k], turn(&zs[0], &&lists[0], &&h.k.*))

fn pointer(zs &[]It, lists &&[][]It):
    k := 0
    p := *k
    eat(&zs[k], turnPtr(&zs[0], &&lists[0], p))
    k = 0
    add(k, turnPtr(&zs[0], &&lists[0], p))

type P:
    o &It
    n int

type Box:
    k int

fn eatPair(p P, r int):
    print('%{p.o.s} %{p.n} %{r}')

fn turnShared(b &It, p &&[]It, k &int) -> int:
    p.*[0].s = b.s
    k.* = 1 - k.*
    return 2

-- The value fields of a literal that holds a borrow are read in their order too.
fn literal(zs &[]It, lists &&[][]It):
    k := 0
    eatPair(P{o: &zs[0], n: k}, turn(&zs[0], &&lists[0], &&k))
    box := Box{k: 0}
    eatPair(P{o: &zs[0], n: box.k + 1}, turn(&zs[0], &&lists[0], &&box.k))

fn shared(zs &[]It, lists &&[][]It):
    k := 0
    eat(&zs[k], turnShared(&zs[0], &&lists[0], &k))

fn bump(k &int) -> int:
    k.* = 1 - k.*
    return 2

fn apply(f OpaqueFunc[fn(int) -> int]) -> int:
    return f(1)

-- The borrow is moved, a closure holds it, or a branch uses it.
fn given(zs &[]It, lists &&[][]It):
    k := 0
    b := &&k
    eat(&zs[k], turn(&zs[0], &&lists[0], move b))
    j := 0
    c := &j
    eat(&zs[j], turnShared(&zs[0], &&lists[0], &j) + apply(|x| bump(c)))
    i := 0
    d := &i
    eat(&zs[i], if (zs.len() == 2) bump(d) else 0)

-- An index of the inner call changes the index of the outer one.
fn nested(zs &[]It, lists &&[][]It):
    k := 0
    eat(&zs[k], turn(&zs[bump(&k) - 2], &&lists[0], &&k))

fn main():
    zs := []It{It{s: 'x'}, It{s: 'y'}}
    lists := [][]It{{It{s: 'a'}}, {It{s: 'b'}}}
    borrowed(&zs, &&lists)
    held(&zs, &&lists)
    pointer(&zs, &&lists)
    literal(&zs, &&lists)
    shared(&zs, &&lists)
    given(&zs, &&lists)
    nested(&zs, &&lists)

--cytest: pass
--x 2
--x 2
--x 2
--0 2
--x 0 2
--x 1 2
--x 2
--x 2
--x 4
--x 2
--x 2
