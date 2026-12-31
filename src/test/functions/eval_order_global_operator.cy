use test

-- The left operand of an operator is read before the right one, also a `str` global or a `str` behind a `^T` that a
-- call on the right changes (N-80).
global Name str = 'a'
type H:
    s str
global G ^H = ^H{s: 'a'}

fn cat(a str, b int) -> str:
    return a + '%{b}'
fn rename() -> int:
    Name = 'zzz'
    return 3
fn renameS() -> str:
    Name = 'zzz'
    return 'zzz'
fn regl() -> str:
    G.s = 'zzz'
    return 'zzz'

Name = Name + cat(Name, rename())
test.eq('aa3', Name)

Name = 'a'
test.eq(false, Name == renameS())
Name = 'a'
test.eq(true, Name < renameS())

test.eq('azzz', G.s + regl())
G.s = 'a'
test.eq(false, G.s == regl())
G.s = 'a'
test.eq(true, G.s < regl())

-- A compound assignment reads the old value first too, like an `int` global.
global N int = 1
fn inc() -> int:
    N = 100
    return 1
fn renameX() -> str:
    Name = 'zzz'
    return 'x'
Name = 'a'
Name += renameX()
test.eq('ax', Name)
N += inc()
test.eq(2, N)

-- A `str` behind a `^T` in a local, and a user operator on the right.
type S:
    a str
fn mut(h ^S) -> str:
    h.a = 'n'
    return 'a'
h := ^S{a: 'a'}
test.eq('aa', h.a + mut(h))
h.a = 'a'
h.a += mut(h)
test.eq('aa', h.a)
fn par(p ^S) -> str:
    return p.a + mut(p)
h.a = 'a'
test.eq('aa', par(h))

type A:
    s str
fn (&A) `-`(o int) -> str:
    Name = 'zzz'
    return 'b'
x := A{s: 'x'}
Name = 'a'
test.eq('ab', Name + (x - 1))
Name = 'a'
Name += x - 1
test.eq('ab', Name)

-- In a function too, and the log pattern of a script.
global Log str = ''
fn note(s str) -> str:
    Log = Log + '<' + s + '>'
    return s
fn logs() -> str:
    Log = 'start'
    Log = Log + note('x')
    return Log
test.eq('startx', logs())

-- A fiber canceled in the right operand destructs the copy of the left one.
global Big str = 'big-string-padding-padding-padding-padding'
fn susp() -> str:
    suspend
    return 'x'
global Out str = ''
fn f():
    Out = Big + susp()
fb := fiber f()
_ = fb.resume()
_ = fb.cancel()
test.eq('big-string-padding-padding-padding-padding', Big)

--cytest: pass
