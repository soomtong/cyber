-- N-217. One value holds an exclusive borrow and another borrow that can be of the same place.
type R:
    s str

type Both:
    o &R
    p &&^R

fn mk(s str) -> ^R:
    return ^R{s: s.concat('!')}

fn show(b Both):
    b.p.* = mk('new')
    k := mk('junk')
    print('%{b.o.s} %{k.s}')      -- the object that `b.o` borrows is freed

fn main():
    r := mk('old')
    q := mk('q')
    show(Both{o: r, p: if (q.s.len() == 2) &&r else &&q})
