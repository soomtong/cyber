use test

type FsError error:
    case NotFound
    case PermissionDenied

type ParseError error:
    case Syntax

type LoadError = FsError || ParseError

type Shape enum:
    case point
    case line float

type Rec:
    err FsError

-- A dot literal infers a name of the error set that the target expects.
var e FsError = .NotFound
test.eq(e, error.NotFound)
test.eq(e == .NotFound, true)
test.eq(e != .PermissionDenied, true)

fn opt() -> ?FsError:
    return .PermissionDenied

test.eq(opt().?, error.PermissionDenied)

r := Rec{err: .PermissionDenied}
test.eq(r.err, error.PermissionDenied)

-- `case .X` on a value of a set, also in a `switch` expression.
fn describe(err FsError) -> str:
    return switch err:
        case .NotFound => 'missing'
        case .PermissionDenied => 'denied'

test.eq(describe(.NotFound), 'missing')

fn kind(err LoadError) -> str:
    switch err:
        case .NotFound, .PermissionDenied:
            return 'fs'
        case .Syntax:
            return 'parse'

-- `return .X` in `E!T` takes a name of `E` or a member of `T`.
fn load(n int) -> LoadError!Shape:
    if n == 0: return .Syntax
    if n == 1: return .NotFound
    if n == 2: return .point
    return Shape.line(1.5)

fn kind_of(n int) -> str:
    _ = load(n) !else |err|:
        return kind(err)
    return 'ok'

test.eq(kind_of(0), 'parse')
test.eq(kind_of(1), 'fs')
test.eq(kind_of(2), 'ok')
test.eq(load(2)!, Shape.point)

fn count(n int) -> FsError!int:
    if n < 0: return .NotFound
    return n

test.eq(count(-1) !else 7, 7)

-- An open `!T` still infers a member of `T`.
fn first() -> !Shape:
    return .point

test.eq(first()!, Shape.point)

--cytest: pass
