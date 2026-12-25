-- Calls whose arguments reach two elements of one buffer, after an argument that runs code. None of them panics.
type It:
    s str

fn make(s str) -> It:
    return It{s: s.concat('!')}

fn show(o &It, a &&It) -> int:
    a.* = make('new')
    print(o.s)
    return 0

type Named:
    p &It
    n int

type Job:
    id int
    o &It
    a &&It

type Two:
    o &It
    a &&It

type DB:
    rows []It

fn five() -> int:
    return 5

fn parse() -> !int:
    return 5

fn next(k &&int) -> int:
    k.* += 1
    return 0

fn same(scope o &It) -> scope &It:
    return o

fn take(p Named, r int):
    _ = r

fn point(p Ptr[It], r int):
    _ = r

fn run(j Job):
    j.a.* = make('new')
    print(j.o.s)

fn both(t Two) -> int:
    t.a.* = make('new')
    print(t.o.s)
    return 0

-- The value of `parse()!` is taken out of its result before the check.
fn (&&DB) sum(snap &[]It) -> !int:
    return parse()! + show(&snap[1], &&self.rows[0])

fn main() -> !void:
    xs := []It{make('a'), make('b')}
    ys := xs
    zs := []It{make('c'), make('d')}
    i := 0
    take(Named{p: &zs[0], n: five()}, show(&ys[i + 1], &&xs[i]))
    run(Job{id: five(), o: &ys[i + 1], a: &&xs[i]})
    db := DB{rows: {make('a'), make('b')}}
    snap := db.rows
    print(db.sum(&snap)!)
    -- The `int` keeps none of the borrows of the arguments.
    r := 1
    r = both(Two{o: same(&zs[0]), a: &&xs[0]})
    r += show(same(&zs[1]), &&xs[0])
    print(r)
    -- The raw pointer reads its index before the next argument.
    point(*zs[next(&&i)], show(&zs[i + 0], &&xs[0]))

--cytest: pass
--b!
--b!
--b!
--5
--c!
--d!
--0
--d!
