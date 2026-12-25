-- N-216. A `^T` that is lent to a `&T` parameter escapes the check of the exclusive borrow next to it.
type R:
    s str

fn mkr(s str) -> ^R:
    return ^R{s: s.concat('!')}

fn show(o &R, w &&^R) -> int:
    w.* = mkr('new')
    k := mkr('junk')
    print(o.s)      -- the object that `o` borrows is freed
    return k.s.len()

fn main():
    r := mkr('old')
    _ = show(r, &&r)
