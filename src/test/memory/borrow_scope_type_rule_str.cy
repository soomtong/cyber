-- A `scope` function that returns through a branch is judged by the type of its argument. A `str` in it, also in a map
-- key, holds no list of managed elements, so keeping the result is checked, not refused (N-333).
type It:
    ns []int
type E2:
    name str
type E4:
    e E2
type S:
    its []It
    x E4
    idx Map[str, int]
fn (scope &S) cur(k int) -> scope &It:
    return if (k == 0) &self.its[0] else &self.its[1]
fn main():
    s := S{its: {It{ns: {1}}, It{ns: {2}}}, x: E4{e: E2{name: 'a'}}, idx: {}}
    v := &s.cur(0).ns[0]
    print(v.*)
    w := s.cur(1)
    print(w.ns[0])

--cytest: pass
--1
--2
