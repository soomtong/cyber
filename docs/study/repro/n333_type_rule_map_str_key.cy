-- False positive: a `Map[str, int]` field (no list that can hold an `It`) makes the type rule true (same depth cap).
type It:
    ns []int
type S:
    its []It
    idx Map[str, int]
fn (scope &S) cur(k int) -> scope &It:
    p := &self.its[k]
    return p
fn main():
    s := S{its: {It{ns: {1}}, It{ns: {2}}}, idx: {}}
    v := &s.cur(0).ns[0]
    print(v.*)
