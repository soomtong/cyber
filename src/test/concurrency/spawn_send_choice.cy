use test

-- A choice is sent with the `@send` of the payload of its case. The arguments and the result follow the same rule.
test.eq('ok site-1', spawn check(1).await().text())
test.eq('fail 404', spawn check(-404).await().text())
test.eq('none', spawn check(0).await().text())
test.eq(5, spawn weight(Outcome.ok('hello')).await())
test.eq(2, spawn weight(Outcome.fail(2)).await())

-- Payloads of a slice, a record, an option and another choice.
test.eq(6, spawn total(Bag.many({1, 2, 3})).await())
test.eq(4, spawn total(Bag.named(Named{name: 'four', n: 4})).await())
test.eq(3, spawn total(Bag.maybe('abc')).await())
test.eq(0, spawn total(Bag.maybe(none)).await())
test.eq(5, spawn total(Bag.inner(Outcome.ok('inner'))).await())

-- A choice that holds itself through a slice.
test.eq(10, spawn sum_tree(make_tree()).await())

-- A choice in a record and in an option.
test.eq('ok r', spawn in_record().await().out.text())
test.eq('ok o', spawn in_option(true).await().?.text())
test.eq(true, spawn in_option(false).await() == none)

-- A case payload with `@send` is sent with that method.
test.eq('box7', spawn boxed(7).await().text())

-- A choice with its own `@send` is sent with that method. Here it counts the trips of `.n`.
test.eq(2, spawn tagged(1).await().count())
test.eq(3, spawn tagged_count(Tagged.n(1)).await())
test.eq(1, spawn tagged_count(Tagged.name('x')).await())
test.eq(Tagged.name('dyn-3'), spawn tagged_name(3).await())
for 0..20 |i|:
    _ = spawn tagged_name(i)

-- Payloads of a `Map`, a result and a generic choice.
test.eq(2, spawn map_size(Table.rows({'a': 1, 'b': 2})).await())
test.eq('err', spawn fallible(false).await().text())
test.eq('ok fine', spawn fallible(true).await().text())
test.eq('k', spawn either_str().await().text())

-- `s.spawn` takes a choice result too.
scope |s|:
    f := s.spawn(check, {2})
    test.eq('ok site-2', f.await().text())

-- A dropped future of a choice result frees the received string.
for 0..20 |i|:
    _ = spawn check(i + 1)

type Outcome enum:
    case ok str
    case fail int
    case none

fn (&Outcome) text() -> str:
    return switch self.*:
        case .ok |s| => 'ok ' + s
        case .fail |code| => 'fail ' + code.fmt()
        case .none => 'none'

fn check(n int) -> Outcome:
    if n > 0:
        return .ok('site-' + n.fmt())
    if n < 0:
        return .fail(-n)
    return .none

fn weight(o Outcome) -> int:
    return switch o:
        case .ok |s| => s.len()
        case .fail |code| => code
        case .none => 0

type Named:
    name str
    n int

type Bag enum:
    case many []int
    case named Named
    case maybe ?str
    case inner Outcome

fn total(b Bag) -> int:
    switch b:
        case .many |xs|:
            sum := 0
            for xs |x|:
                sum += x
            return sum
        case .named |nd|:
            return nd.n
        case .maybe |m|:
            if m |s|:
                return s.len()
            return 0
        case .inner |o|:
            return weight(o)

type Tree enum:
    case leaf int
    case node []Tree

fn make_tree() -> Tree:
    return .node({Tree.leaf(1), Tree.node({Tree.leaf(2), Tree.leaf(3)}), Tree.leaf(4)})

fn sum_tree(t Tree) -> int:
    switch t:
        case .leaf |n|:
            return n
        case .node |kids|:
            sum := 0
            for kids |k|:
                sum += sum_tree(k)
            return sum

type Report:
    out Outcome

fn in_record() -> Report:
    return Report{out: .ok('r')}

fn in_option(b bool) -> ?Outcome:
    if b:
        return Outcome.ok('o')
    return none

type Box:
    n    int
    name str

fn (&Box) @send(dst Thread) -> Box:
    return Box{n: self.n, name: self.name.@send(dst)}

type Packed enum:
    case box Box
    case empty

fn (&Packed) text() -> str:
    return switch self.*:
        case .box |b| => b.name
        case .empty => ''

fn boxed(n int) -> Packed:
    return .box(Box{n: n, name: 'box' + n.fmt()})

type Tagged enum:
    case name str
    case n int

-- The payload is borrowed (`|&s|`): a copy would retain a string of the other thread's heap.
fn (&Tagged) @send(dst Thread) -> Tagged:
    return switch self.*:
        case .name |&s| => Tagged.name(s.@send(dst))
        case .n |n| => Tagged.n(n + 1)

fn tagged_name(n int) -> Tagged:
    return .name('dyn-' + n.fmt())

fn (&Tagged) count() -> int:
    return switch self.*:
        case .name => 0
        case .n |n| => n

fn tagged(n int) -> Tagged:
    return .n(n)

-- The argument makes one trip and the result another.
fn tagged_count(t Tagged) -> int:
    return t.count() + 1

type Table enum:
    case rows Map[str, int]
    case empty

fn map_size(t Table) -> int:
    return switch t:
        case .rows |&m| => m.size()
        case .empty => 0

type Maybe enum:
    case got !str
    case none

fn (&Maybe) text() -> str:
    switch self.*:
        case .got |&r|:
            v := r.* !else:
                return 'err'
            return 'ok ' + v
        case .none:
            return 'none'

fn fallible(ok bool) -> Maybe:
    if ok:
        return .got('fine')
    return .got(error.Missing)

type Either[T Any] enum:
    case left T
    case right int

fn (&Either[]) text() -> str:
    return switch self.*:
        case .left |&v| => v.*
        case .right |n| => n.fmt()

fn either_str() -> Either[str]:
    return .left('k')

--cytest: pass
