-- N-81: a `void` call argument runs after a later argument that sema hoists into a `_seq` local.
-- Expected 'abc', both paths print 'bac'.
global Log str = ''
fn note(s str) -> void:
    Log = Log + s
fn noteI(s str, n int) -> int:
    Log = Log + s
    return n
fn noteS(s str) -> str:
    Log = Log + s
    return s + '-long-padding-padding-padding'
fn take(v void, s str, n int) -> int:
    return s.len() + n
fn f() -> int:
    return take(note('a'), noteS('b'), noteI('c', 1))
print(f())
print(Log)
