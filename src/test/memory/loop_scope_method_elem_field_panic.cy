-- A loop over a list in what a method or a default method returns (`for b.via().ns |&x|`) marks the lists of the
-- receiver for the loop. Writes of another list, and reads, run (N-337).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
type Fst trait:
    fn fst() -> scope &It
    fn via() -> scope &It:
        return self.fst()
type B:
    with Fst
    its []It
fn (scope &B) fst() -> scope &It:
    return &self.its[0]
fn main():
    b := B{its: {mk(1), mk(2)}}
    -- writes through the capture, other list changes fine
    for b.fst().ns |&x|:
        print(x.*)
        break
    other := []It{mk(3)}
    for b.via().ns |&x|:
        o := other
        o[0] = mk(4)
    print(b.its[0].ns[0])
    for b.via().ns |&x|:
        t := b.its
        t[0] = mk(100)
        print(x.*)
        break

--cytest: panic
--panic: Cannot change `t[0]` while a call or a loop up the stack borrows `b.via().ns`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():29:9 main:
--        t[0] = mk(100)
--        ^
--@MainPath(): main
