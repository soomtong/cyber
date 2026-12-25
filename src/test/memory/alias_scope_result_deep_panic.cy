-- A place more than 32 fields below the result of a `scope` call (N-160 review).
type D0:
    s str
type D1:
    a D0
type D2:
    a D1
type D3:
    a D2
type D4:
    a D3
type D5:
    a D4
type D6:
    a D5
type D7:
    a D6
type D8:
    a D7
type D9:
    a D8
type D10:
    a D9
type D11:
    a D10
type D12:
    a D11
type D13:
    a D12
type D14:
    a D13
type D15:
    a D14
type D16:
    a D15
type D17:
    a D16
type D18:
    a D17
type D19:
    a D18
type D20:
    a D19
type D21:
    a D20
type D22:
    a D21
type D23:
    a D22
type D24:
    a D23
type D25:
    a D24
type D26:
    a D25
type D27:
    a D26
type D28:
    a D27
type D29:
    a D28
type D30:
    a D29
type D31:
    a D30
type D32:
    a D31
type D33:
    a D32
type D34:
    a D33
type D35:
    a D34
type D36:
    a D35
type D37:
    a D36
type D38:
    a D37
type D39:
    a D38
type D40:
    a D39
type DE:
    v D40
fn gd(scope d ^DE) -> scope &D40: return &d.v
fn us(s &str, h ^DE) -> str:
    h.v.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.s = 'zz' + 'y'
    return s.*
fn fd(d ^DE, h ^DE): print(us(&gd(d).a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.s, h))
fn ini() -> ^DE: return ^DE{v: D40{a: D39{a: D38{a: D37{a: D36{a: D35{a: D34{a: D33{a: D32{a: D31{a: D30{a: D29{a: D28{a: D27{a: D26{a: D25{a: D24{a: D23{a: D22{a: D21{a: D20{a: D19{a: D18{a: D17{a: D16{a: D15{a: D14{a: D13{a: D12{a: D11{a: D10{a: D9{a: D8{a: D7{a: D6{a: D5{a: D4{a: D3{a: D2{a: D1{a: D0{s: 'q'+'ccccccccccccccccccccccccccccccc'}}}}}}}}}}}}}}}}}}}}}}}}}}}}}}}}}}}}}}}}}}
h := ini()
fd(h, h)

--cytest: panic
--panic: Cannot change `h.v.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.s` while a call or a loop up the stack borrows `d`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():88:5 us:
--    h.v.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.s = 'zz' + 'y'
--    ^
--@MainPath():90:28 fd:
--fn fd(d ^DE, h ^DE): print(us(&gd(d).a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.a.s, h))
--                           ^
--@MainPath():93:1 main:
--fd(h, h)
--^
