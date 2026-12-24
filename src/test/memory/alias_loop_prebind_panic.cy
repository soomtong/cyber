p := ^[]str{'a%{1}', 'b%{2}'}
q := p
l := &p.*
var prev ?&str = none
for l |&x|:
    prev = x
q.* = {}
print(prev.?.*)

--cytest: panic
--panic: Cannot change `q.*` while a local borrows `p.*`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():7:1 main:
--q.* = {}
--^
