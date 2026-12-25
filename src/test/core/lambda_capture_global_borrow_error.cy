-- A lambda can not capture a local whose borrow is marked: the mark ends with the last use of the local (N-53).
type H:
    xs []str

type WH:
    p &H

global G H = H{xs: {'g'.repeat(30), 'k'.repeat(30)}}

fn take(r &str):
    G.xs = {}
    print(r.*)

fn pick():
    d := H{xs: {'d'.repeat(30)}}
    dd := &d
    -- A borrow of a local is checked by the borrow checker: the capture is fine.
    show := fn():
        print(dd.xs[0])
    show()
    gg := &G
    run := fn():
        take(&gg.xs[0])
    run()

pick()

--cytest: error
--CompileError: A lambda cannot capture `gg`, which borrows a place that a global or a reference holds. The place is checked only until the last use of `gg`, but the lambda can run after it. Borrow the place inside the lambda.
--
--@MainPath():23:15:
--        take(&gg.xs[0])
--              ^~
--
