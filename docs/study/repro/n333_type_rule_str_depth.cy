-- False positive: no list inside an element anywhere. `typeInner` hits `depth > 8` inside `str` (str -> ?^StrBuffer ->
-- RawBuffer[byte] costs 5 levels), so a `str` two structs deep makes the type rule true. Old accepted (and marks `its`).
type It:
    ns []int
type E2:
    name str
type E4:
    e E2
type S:
    its []It
    x E4
fn (scope &S) cur(k int) -> scope &It:
    return if (k == 0) &self.its[0] else &self.its[1]
fn main():
    s := S{its: {It{ns: {1}}, It{ns: {2}}}, x: E4{e: E2{name: 'a'}}}
    v := &s.cur(0).ns[0]
    print(v.*)
