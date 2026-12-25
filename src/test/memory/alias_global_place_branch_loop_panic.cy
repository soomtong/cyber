-- A loop over a branch value that borrows a global place marks the place (N-53).
type H:
    xs []str

type WH:
    p &H

global G H = H{xs: {'g'.repeat(30), 'k'.repeat(30)}}

fn take(r &str):
    G.xs = {}
    print(r.*)

fn pick(c bool):
    for (if (c) &G.xs else &G.xs) |&x|:
        G.xs = {}
        print(x.*)

pick(true)

--cytest: panic
--panic: Cannot change `G.xs` while a call or a loop up the stack borrows it, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():16:9 pick:
--        G.xs = {}
--        ^
--@MainPath():19:1 main:
--pick(true)
--^
