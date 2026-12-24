-- A borrow into a slice that a map holds at a constant key marks it (N-61).
fn f():
    m := Map[str, [][]str]{}
    m['k'] = {{'a'.repeat(30), 'b'}}
    t := &m['k'][0][0]
    v := m['k']
    v[0] = {'z'}
    print(t.*)

f()

--cytest: panic
--panic: Cannot change `v[0]` while a local borrows `m['k'][0][0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():7:5 f:
--    v[0] = {'z'}
--    ^
--@MainPath():10:1 main:
--f()
--^
