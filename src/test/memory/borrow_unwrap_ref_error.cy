-- A borrow of a place behind the payload of an option of a reference borrows the owner of the option.
type H:
    xs []int
    next ?^H

h := ^H{xs: {7, 8}, next: none}
h.next = ^H{xs: {10}, next: none}
g := &h.next.?.xs[0]
h.next = none
print(g.*)

--cytest: error
--CompileError: This needs exclusive access to `h`, but another borrow of it is alive.
--
--@MainPath():9:1:
--h.next = none
--^~~~~~~~~~~~~
--
