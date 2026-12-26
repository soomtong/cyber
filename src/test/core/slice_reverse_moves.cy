-- `reverse` moves elements of every size and kind as bytes (N-228).
use test

-- A `@copy` of the program is not called by `reverse`, also for a type without managed fields.
global copies int = 0

type U:
    id int

fn (&U) @copy() -> Self:
    copies += 1
    return {id: self.id + 100}
type Row:
    name str
    n int
    tags []str
type Odd:
    a byte
    b byte
    c byte
type Box:
    n int
type Shape trait:
    fn area() -> int
type Sq:
    with Shape
    s int
fn (&Sq) area() -> int:
    return self.s * self.s

fn main():
    a := []int{1, 2, 3, 4, 5}
    a.reverse()
    test.eq(a, {5, 4, 3, 2, 1})
    s := []str{'a', 'bb', 'c'.repeat(40)}
    s.reverse()
    test.eq(s[0], 'c'.repeat(40))
    test.eq(s[2], 'a')
    r := []Row{{name: 'x', n: 1, tags: {'t'}}, {name: 'y', n: 2, tags: {}}, {name: 'z', n: 3, tags: {'u', 'v'}}}
    r.reverse()
    test.eq(r[0].name, 'z')
    test.eq(r[0].tags.len(), 2)
    test.eq(r[2].n, 1)
    o := []Odd{{a: 1, b: 2, c: 3}, {a: 4, b: 5, c: 6}}
    o.reverse()
    test.eq(o[0].a, 4)
    bx := []^Box{^Box{n: 1}, ^Box{n: 2}}
    bx.reverse()
    test.eq(bx[0].n, 2)
    fs := []Func[fn(int) -> int]{fn(x int) -> int => x + 1, fn(x int) -> int => x * 10}
    fs.reverse()
    test.eq(fs[0](2), 20)
    sh := []^Dyn[Shape]{^Sq{s: 2}, ^Sq{s: 3}}
    sh.reverse()
    test.eq(sh[0].area(), 9)
    op := []?^Box{^Box{n: 7}, none, ^Box{n: 9}}
    op.reverse()
    test.eq(op[0].?.n, 9)
    ns := [][]int{{1}, {2, 3}}
    ns.reverse()
    test.eq(ns[0].len(), 2)
    us := []U{{id: 1}, {id: 2}, {id: 3}}
    copies = 0
    us.reverse()
    test.eq(copies, 0)
    test.eq(us[0].id, 3)
    test.eq(us[2].id, 1)
    print('ok')

--cytest: pass
