use test

-- A choice whose payloads own no memory runs its `@deinit` and `@copy` like any other choice (N-264). They did not run,
-- and a choice of any kind ignored its `@copy`.
global live int = 0
type Slot enum:
    case id int
    case none
fn (&Slot) @deinit():
    live -= 1
fn (&Slot) @copy() -> Slot:
    live += 1
    switch self.*:
        case .id |n| => return Slot.id(n)
        case .none => return Slot.none
fn mk(n int) -> Slot:
    live += 1
    return Slot.id(n)
fn t(exp int, f Func[fn() -> int]):
    test.eq(exp, f())
    test.eq(0, live)
t(1, fn() -> int:
    s := mk(1)
    return s.!id)
t(2, fn() -> int:
    s := mk(1)
    u := s
    return s.!id + u.!id)
t(3, fn() -> int:
    s := mk(1)
    s = mk(3)
    return s.!id)
t(4, fn() -> int:
    xs := []Slot{mk(4)}
    return xs[0].!id)
t(5, fn() -> int:
    o := ?Slot(mk(5))
    return o.?.!id)
t(6, fn() -> int:
    s := mk(6)
    switch s:
        case .id |n| => return n
        case .none => return 0)

-- A payload that owns memory: the `@copy` of the program runs too.
type Tok enum:
    case word str
    case num int
fn (&Tok) @deinit():
    live -= 1
fn (&Tok) @copy() -> Tok:
    live += 1
    switch self.*:
        case .word |w| => return Tok.word(w)
        case .num |n| => return Tok.num(n)
fn mkTok(s str) -> Tok:
    live += 1
    return Tok.word(s)
t(7, fn() -> int:
    a := mkTok('x' + 'yz')
    b := a
    return a.!word.len() + b.!word.len() + 1)

--cytest: pass
