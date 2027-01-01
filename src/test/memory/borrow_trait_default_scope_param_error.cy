-- A default method whose `scope` parameter is another one (`scope o`) must return what that parameter borrows, not
-- what the receiver `self` borrows (N-335).
type It:
    ns []int
type Fst trait:
    fn fst() -> scope &It
    fn via(scope o &It) -> scope &It:
        return self.fst()
type B:
    with Fst
    its []It
fn (scope &B) fst() -> scope &It:
    return &self.its[0]
fn main():
    b := B{its: {It{ns: {1}}}}
    print(b.fst().ns[0])

--cytest: error
--CompileError: The returned borrow must point to what the `scope` parameter `o` borrows.
--
--@MainPath():8:9:
--        return self.fst()
--        ^~~~~~~~~~~~~~~~~
--
