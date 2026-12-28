-- The write of an element of a list that two `@index_addr` of the program reach passes the marks of the statement only
-- for its check. An `@index_addr` that replaces the global still meets them, before the list that it returns from is
-- freed (N-249).
type It:
    s str
    xs []str
type Box:
    w []It
type Out:
    v []Box

fn mkbox(n int) -> Box:
    return Box{w: {It{s: 'a%{n}', xs: {'e%{n}'}}, It{s: 'b%{n}', xs: {'f%{n}'}}}}

global GO Out = Out{v: {mkbox(1)}}
global N int = 0

fn (scope &Out) @index_addr(k int) -> scope &Box:
    return &self.v[0]

fn (scope &Box) @index_addr(i int) -> scope &It:
    N += 1
    if N == 1:
        GO = Out{v: {mkbox(2)}}
    return &self.w[i]

GO[0][1].xs[0] = 'x%{N}'

--cytest: panic
--panic: Cannot change `GO` while a call or a loop up the stack borrows it, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():24:9 Box.@index_addr:
--        GO = Out{v: {mkbox(2)}}
--        ^
--@MainPath():27:1 main:
--GO[0][1].xs[0] = 'x%{N}'
--^
