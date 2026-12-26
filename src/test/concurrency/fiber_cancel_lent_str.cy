-- A fiber that is cancelled inside a function that takes a lent `str` releases the string once: the caller's pad
-- releases it, and the pad of the function does not.
use test

fn sus(k int) -> int:
    suspend
    return k
fn inner(s str, k int) -> int:
    return s.len() + sus(k)
fn outer(s str, k int) -> int:
    return inner(s, k) + 1
fn moves(s str, k int) -> int:
    b := sus(k)
    t := move s
    return t.len() + b + sus(k)

global total int = 0
fn work(n int):
    sum := 0
    for 0..n |i|:
        sum += outer('abc' + 'defghijklmnopqrstuvwxyz0123456789', i)
        sum += moves('abc' + 'defghijklmnopqrstuvwxyz0123456789', i)
    total = sum

for 1..6 |steps|:
    f := fiber work(3)
    for 0..steps:
        if f.status() != .done: _ = f.resume()
    if f.status() != .done:
        test.eq(true, f.cancel())

-- A replaced parameter before a lent one: the copy of the first is made after the second is marked lent, so the pad
-- of the copy does not release the second.
type H:
    n int
fn big(n int, c str) -> str:
    r := ''
    for 0..n |i|:
        r += c
    return r
fn repl(s str, t str, out ^H):
    n := sus(1)
    s = s + 'x'
    out.n = s.len() + t.len() + n
fn entry(out ^H):
    repl(big(5, 'ab'), big(7, 'cd'), out)
out := ^H{n: 0}
f := fiber entry(out)
_ = f.resume()
test.eq(true, f.cancel())

--cytest: pass
