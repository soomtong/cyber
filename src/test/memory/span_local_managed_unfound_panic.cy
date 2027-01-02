-- A local span of a list of managed elements whose path cannot be read again (`hh.elems()[0].tags.span()`) marks
-- its elements through the span that the local holds (N-369 review).
type E:
    tags []str

type H:
    es []E

fn (scope &H) elems() -> scope [&]E:
    return self.es.span()

fn pick(hh &H, p &&[]str):
    s := hh.elems()[0].tags.span()
    p.* = {}
    print(s[0])

fn main():
    h := H{es: {E{tags: {'t'.repeat(30)}}}}
    h2 := h
    pick(&h2, &&h.es[0].tags)

--cytest: panic
--panic: Cannot change `the elements of a list` while a local borrows `hh.elems()[0].tags`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--core:2082:13 check_drop[str]:
--            @borrow_check(@unsafeCast(int, ptr), n * type.size(T), 'the elements of a list')
--            ^
--core:1809:9 Slice.@deinit:
--        check_drop(T, base, count)
--        ^
--core:5661:9 @destruct[[]str]:
--        val.@deinit()
--        ^
--@MainPath():14:5 pick:
--    p.* = {}
--    ^
--@MainPath():20:5 main:
--    pick(&h2, &&h.es[0].tags)
--    ^
--@MainPath(): main
