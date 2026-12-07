use t 'test'

-- `f() !else x` with a local `x` that owns memory copies it, as `?else` does: both are dropped once.
fn fails() -> ![]byte:
    return error.X

fn fails_str() -> !str:
    return error.X

data := []byte{9, 9}
got := fails() !else data
t.eq(got, data)
t.eq(2, data.len())

s := 'abc' + 'def'
y := fails_str() !else s
t.eq('abcdef', y)
t.eq('abcdef', s)

for 0..3 |i|:
    buf := []byte{byte(i)}
    one := fails() !else buf
    t.eq(buf, one)

-- A default that returns its error does not release the result that no branch set.
fn passes() -> ![]byte:
    got := fails() !else fails()!
    return got

fn passes_str() -> !str:
    got := fails_str() !else fails_str()!
    return got

t.eq(error.X, passes().unwrap_error())
t.eq(error.X, passes_str().unwrap_error())
r := passes() !else []byte{}
t.eq(0, r.len())

--cytest: pass
