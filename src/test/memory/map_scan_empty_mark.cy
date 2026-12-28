-- An empty mark (an empty slice, or a slice in an option that holds no value) is not the mark of a map that looks for
-- an entry (`@mark_map_scan`), so a map change in the statement of an entry stays allowed (N-174).
type K:
    a int
fn (&K) hash() -> int:
    return self.a
type E:
    n int
    xs []int
type G:
    m Map[K, E]
global g ^G = ^G{m: {}}
type T:
    rows ?[][]int
    k int
fn (scope &T) kk() -> scope &int:
    return &self.k
fn size_of_g() -> int:
    g.m[K{a: 9}] = E{n: 0, xs: {}}
    return g.m.size()
fn f():
    t := T{rows: none, k: 5}
    r := t.kk()
    g.m[K{a: 1}] = E{n: 0, xs: {}}
    k := K{a: 1}
    g.m[k].n = 3
    g.m[k].xs.append(size_of_g())
    g.m[K{a: 1}].xs.append(size_of_g())
    g.m[k].n = size_of_g()
    print(g.m[k].xs.len())
    print(r.*)

type T3:
    rows [][]int
    k int
fn (scope &T3) kk() -> scope &int:
    return &self.k
fn h():
    t := T3{rows: {}, k: 6}
    r := t.kk()
    k := K{a: 1}
    g.m[k].xs.append(size_of_g())
    print(r.*)
f()
h()

--cytest: pass
