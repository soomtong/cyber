use test

-- `mir_pair.zig` removes a `copy_str` and its `dtor_str` when the copy only stands in for its string. These are the
-- cases where the copy must stay: something else points into the buffer, or the string behind a pointer is ended.

fn consume(s str) -> int:
    n := 0
    for 0..3 |i|:
        n += s.len() * i
        if n > 1000:
            print('big')
        if n > 2000:
            print('bigger')
    return n

fn view(scope s &str) -> scope [&const]byte:
    n := 0
    for 0..3 |i|:
        n += s.len() * i
        if n > 1000:
            print('big')
        if n > 2000:
            print('bigger')
    return s.span()

fn byte_sum(s str) -> int:
    sum := 0
    for 0..s.len() |i|:
        sum += int(s[i])
    return sum

-- An address held in a local that is also written with another address: `a` is read through `p` after `s` gives
-- its reference away.
fn through_two_addrs(n int, c bool) -> str:
    a := 'aaaa-%{n}-aaaaaaaaaaaaaaaaaaaa'
    b := 'bbbb-%{n}-bbbbbbbbbbbbbbbbbbbb'
    var p &str = &a
    if c:
        p = &b
    s := a
    k := consume(s)
    out := p.*
    return out

-- A view of `x` is read after its copy is given away.
fn span_after_move(n int) -> int:
    x := 'aaaa-%{n}-aaaaaaaaaaaaaaaaaaaa'
    sp := x.span()
    y := x
    k := consume(y)
    sum := 0
    for 0..sp.len() |i|:
        sum += int(sp[i])
    return sum

-- The same through a call that returns a `scope` borrow of its argument.
fn scope_view_after_move(n int) -> int:
    x := 'aaaa-%{n}-aaaaaaaaaaaaaaaaaaaa'
    sp := view(&x)
    y := x
    k := consume(y)
    sum := 0
    for 0..sp.len() |i|:
        sum += int(sp[i])
    return sum

type Rec:
    name str
    n    int

-- A copy of a field, which is then replaced: the old name is ended while `s` still reads it.
fn field_replaced(n int) -> int:
    r := Rec{name: 'first-name-%{n}-padding-padding', n: 1}
    t := 'second-%{n}-other-padding-padding-xx'
    s := r.name
    r.name = t
    sum := 0
    for 0..s.len() |i|:
        sum += int(s[i])
    return sum + r.n

fn field_replaced_kept(n int) -> str:
    r := Rec{name: 'first-name-%{n}-padding-padding', n: 1}
    t := 'second-%{n}-other-padding-padding-xx'
    s := r.name
    r.name = t
    u := s
    return u

-- A copy through a pointer to a local, which is then replaced.
fn pointee_replaced(n int, c bool) -> str:
    a := 'aaaa-%{n}-aaaaaaaaaaaaaaaaaaaa'
    b := 'bbbb-%{n}-bbbbbbbbbbbbbbbbbbbb'
    t := 'tttt-%{n}-tttttttttttttttttttt'
    var p &str = &a
    if c:
        p = &b
    s := p.*
    a = t
    u := s
    return u

fn churn(n int) -> str:
    return 'zzzz-%{n}-zzzzzzzzzzzzzzzzzzzzzzzz'

-- `x` read through the address of a local that holds its address, after `y` gives its reference away.
fn through_addr_of_addr(n int, c bool) -> int:
    x := 'aaaa-%{n}-aaaaaaaaaaaaaaaaaaaa'
    w := 'wwww-%{n}-wwwwwwwwwwwwwwwwwwww'
    p := &x
    q := &w
    var pp &(&str) = &p
    if c:
        pp = &q
    y := x
    k := consume(y)
    z := churn(n)
    sum := 0
    for 0..pp.*.*.len() |i|:
        sum += int(pp.*.*[i])
    return sum + k - k

-- `x` replaced through such an address while `y` still reads the old value.
fn replaced_through_addr_of_addr(n int, c bool) -> str:
    x := 'aaaa-%{n}-aaaaaaaaaaaaaaaaaaaa'
    w := 'wwww-%{n}-wwwwwwwwwwwwwwwwwwww'
    p := *x
    q := *w
    pp := *p
    if c:
        pp = *q
    y := x
    pp.*.* = churn(n)
    out := ''
    for 0..y.len() |i|:
        out += str(y[i])
    return out

-- `x` is written again in a loop after its first value moved to `y`: the later values are still ended.
fn written_again_in_loop(n int) -> int:
    x := 'aaaa-%{n}-aaaaaaaaaaaaaaaaaaaa'
    y := x
    k := consume(y)
    for 0..n |i|:
        x = 'bbbb-%{i}-bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb'
    return k

test.eq(through_two_addrs(7, false), 'aaaa-7-aaaaaaaaaaaaaaaaaaaa')
test.eq(span_after_move(7), byte_sum('aaaa-7-aaaaaaaaaaaaaaaaaaaa'))
test.eq(scope_view_after_move(7), byte_sum('aaaa-7-aaaaaaaaaaaaaaaaaaaa'))
test.eq(field_replaced(7), byte_sum('first-name-7-padding-padding') + 1)
test.eq(field_replaced_kept(7), 'first-name-7-padding-padding')
test.eq(pointee_replaced(7, false), 'aaaa-7-aaaaaaaaaaaaaaaaaaaa')
test.eq(pointee_replaced(8, true), 'bbbb-8-bbbbbbbbbbbbbbbbbbbb')
test.eq(through_addr_of_addr(7, false), byte_sum('aaaa-7-aaaaaaaaaaaaaaaaaaaa'))
test.eq(through_addr_of_addr(7, true), byte_sum('wwww-7-wwwwwwwwwwwwwwwwwwww'))
test.eq(replaced_through_addr_of_addr(7, false), 'aaaa-7-aaaaaaaaaaaaaaaaaaaa')
test.eq(replaced_through_addr_of_addr(7, true), 'aaaa-7-aaaaaaaaaaaaaaaaaaaa')
test.eq(written_again_in_loop(3), consume('aaaa-3-aaaaaaaaaaaaaaaaaaaa'))

--cytest: pass
