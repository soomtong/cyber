use test

-- `type E error:` lists the names of an error set. Its values are `error` values.
type FsError error:
    case NotFound
    case PermissionDenied

type ParseError error:
    case Syntax
    case NotFound

-- The same names in another order are the same set.
type Again error:
    case PermissionDenied
    case NotFound

type Third error:
    case Z

-- A union is named with an alias. `NotFound` is in both and counts once.
type LoadError = FsError || ParseError

fn read(path str) -> FsError!str:
    if path == '':
        return error.NotFound
    if path == 'secret':
        return FsError.PermissionDenied
    return 'text of ' + path

fn parse(s str) -> ParseError!int:
    if s.starts_with('text of bad'):
        return error.Syntax
    return s.len()

-- `!` passes on the errors of `read` and `parse`: both sets are in `LoadError`.
fn load(path str) -> LoadError!int:
    return parse(read(path)!)!

-- A union in a return type is written in parentheses.
fn load2(path str) -> (FsError || ParseError)!int:
    return load(path)

-- A closed result converts to an open one.
fn open(path str) -> !int:
    return load(path)

fn open_str(path str) -> !str:
    return path

-- Values.
e := FsError.NotFound
test.eq(e, error.NotFound)
test.eq(error.NotFound, e)
test.eq(e.sym().name(), 'NotFound')
test.eq('%{e}', 'error.NotFound')
var any error = e
test.eq(any, error.NotFound)
var wide LoadError = e
test.eq(wide, error.NotFound)
var same Again = e
test.eq(same, error.NotFound)
test.eq(type.name(FsError), 'FsError')
-- A union prints as its first alias, and as its sets when no alias names it.
test.eq(type.name(LoadError), 'LoadError')
test.eq(type.name(ParseError || Third), 'ParseError || Third')
test.eq(type.name(FsError!str), 'FsError!str')
test.eq(type.name((FsError || ParseError)!int), 'LoadError!int')
test.eq(type.name((ParseError || Third)!int), '(ParseError || Third)!int')
test.eq(type.name(FsError || Again), 'FsError')

-- Results.
test.eq(read('a')!, 'text of a')
test.eq(load('abc')!, 11)
test.eq(load2('') !else -1, -1)
test.eq(open('bad') !else -2, -2)
test.eq(read('a') == read('a'), true)
test.eq(read('') == read('secret'), false)
-- `unwrap_error` gives a value of the set.
fn take(e FsError) -> str:
    return '%{e}'
test.eq(take(read('').unwrap_error()), 'error.NotFound')
-- `unwrap` of a closed result, and a set value into an option.
test.eq(read('a').unwrap(), 'text of a')
test.eq(int.parse('5').unwrap(), 5)
var oe ?error = none
oe = e
test.eq(oe.?, error.NotFound)
-- `error.X` where an option of a set is expected.
fn maybe(path str) -> ?FsError:
    if path == '':
        return error.NotFound
    return none
test.eq(maybe('').?, error.NotFound)
var oset ?FsError = error.PermissionDenied
test.eq(oset.?, error.PermissionDenied)

-- Comparisons and `if` branches take the wider type, in either order.
var wide2 LoadError = error.Syntax
test.eq(e == wide2, false)
test.eq(wide2 == e, false)
test.eq(e == any, true)
test.eq(any == e, true)
test.eq(load('abc') == open('abc'), true)
test.eq(open('') == load(''), true)
c := true
j1 := if (c) read('a') else open_str('a')
test.eq(type.name(type.of(j1)), '!str')
test.eq(j1!, 'text of a')
j2 := if (c) open_str('a') else read('a')
test.eq(type.name(type.of(j2)), '!str')
j3 := if (c) e else wide2
test.eq(type.name(type.of(j3)), 'LoadError')

-- A closed result whose payload is a value of another set: the value of the payload type is the payload.
fn pick(n int) -> ParseError!FsError:
    if n == 0:
        return error.Syntax
    return FsError.PermissionDenied
test.eq(pick(1)!, error.PermissionDenied)
test.eq(pick(0) !else FsError.NotFound, error.NotFound)

var opt ?!int = parse('x')
test.eq(opt.?!, 1)

-- The capture of `!else` has the set of the result: a `switch` that names every case needs no `else`.
fn describe(path str) -> str:
    _ = read(path) !else |err|:
        switch err:
            case error.NotFound:
                return 'missing'
            case FsError.PermissionDenied:
                return 'denied'
    return 'ok'

test.eq(describe(''), 'missing')
test.eq(describe('secret'), 'denied')
test.eq(describe('a'), 'ok')

-- `return err` returns a value of the same set.
fn retry(path str) -> FsError!str:
    s := read(path) !else |err|:
        if err == error.PermissionDenied:
            return 'fallback'
        return err
    return s

test.eq(retry('secret')!, 'fallback')
test.eq(retry('') !else 'none', 'none')

-- The capture of a `try` block is the union of the sets of its `!`s.
fn try_load(path str) -> str:
    try:
        n := parse(read(path)!)!
        return 'n=%{n}'
    else |err|:
        return switch err:
            case error.NotFound => 'missing'
            case error.PermissionDenied => 'denied'
            case error.Syntax => 'syntax'

test.eq(try_load(''), 'missing')
test.eq(try_load('secret'), 'denied')
test.eq(try_load('bad'), 'syntax')
test.eq(try_load('ab'), 'n=10')

-- `int.parse` has the closed set `ParseIntError`.
fn parse_kind(s str) -> str:
    _ = int.parse(s) !else |err|:
        switch err:
            case error.InvalidCharacter: return 'char'
            case error.Overflow: return 'overflow'
    return 'ok'

test.eq(parse_kind('1x'), 'char')
test.eq(parse_kind('99999999999999999999'), 'overflow')
test.eq(parse_kind('12'), 'ok')

-- An error set as a map key.
m := Map[FsError, int]{}
m[FsError.NotFound] = 1
m[error.PermissionDenied] = 2
test.eq(m[error.NotFound], 1)
test.eq(m[FsError.PermissionDenied], 2)

-- Functions and closures with closed results.
var f fn(str) -> FsError!str = read
test.eq(f('b')!, 'text of b')
g := fn(p str) -> FsError!str => read(p)
test.eq(g('c')!, 'text of c')

-- An expression lambda infers an open `!U`.
h := fn(s str) => parse(s)
test.eq(type.name(type.of(h)), 'fn(str) -> !int')
test.eq(h('abc')!, 3)

-- Trait methods.
type Source trait:
    fn fetch(path str) -> FsError!str

type Disk:
    with Source
    prefix str

fn (&Disk) fetch(path str) -> FsError!str:
    return read(self.prefix + path)

d := Disk{prefix='/'}
test.eq(d.fetch('x')!, 'text of /x')

-- Generic code sees `E!T` like `!T`.
fn unwrap_or(r !%T, d T) -> T:
    return r !else d

test.eq(unwrap_or(parse('abcd'), 0), 4)
test.eq(unwrap_or(load(''), 0), 0)

-- Threads.
fn work(n int) -> FsError!int:
    if n < 0:
        return error.PermissionDenied
    return n * 2

fut := spawn work(21)
test.eq(fut.await()!, 42)
fut2 := spawn work(-1)
test.eq(fut2.await() !else 0, 0)
test.eq(type.name(type.of(fut2)), 'Future[FsError!int]')

--cytest: pass
