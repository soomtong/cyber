use t 'test'

-- A fiber cancelled in a destructor that a `return` runs releases the value that it returns (N-65). The value waits in
-- a hidden local until the locals are destructed, and the pads of their destructors release it. It leaked the string.
type Res:
    id int

fn (&Res) @deinit():
    suspend

fn joined(a str) -> str:
    r := ^Res{id: 1}
    return a + ' and a long string that does not fit in a short string slot'

type Why enum:
    case empty
    case long str

type Read enum:
    case rows [][]str
    case bad Why

-- The destructor of the choice in a pad marks its argument (`_mark`), and the next pad declares its own.
fn read(n int) -> Read:
    rows := [][]str{{'a'}, {'b', 'c'}}
    r := ^Res{id: 2}
    if rows.index_by(|row| row.len() > n) |i|:
        return .bad(.long('row ' + str(i) + ' is longer than the others, far too long for a short string'))
    return .rows(rows)

global seen []str = {}

fn w():
    s := joined('head')
    seen += s

fn w2():
    switch read(1):
        case .rows:
            seen += 'rows'
        case .bad:
            seen += 'bad'

fb := fiber w()
_ = fb.resume()
_ = fb.cancel()
fb2 := fiber w2()
_ = fb2.resume()
_ = fb2.cancel()
t.eq(seen.len(), 0)

-- Not cancelled, the value is returned.
fn plain(n int) -> Read:
    rows := [][]str{{'a'}, {'b', 'c'}}
    if rows.index_by(|row| row.len() > n) |i|:
        return .bad(.long('row ' + str(i)))
    return .rows(rows)

switch plain(1):
    case .bad |m| => t.eq(m, Why.long('row 1'))
    case .rows => t.fail()

--cytest: pass
