type W(int):
    with Ops[`+`]

fn (W) `+`(o W) -> W:
    return W{1}

_ = W{1}

--cytest: error
--CompileError: `W` declares the operator `+` and also lists it in `Ops`.
--
--@MainPath():2:10:
--    with Ops[`+`]
--         ^~~~~~~~
--@MainPath():1:1:
--type W(int):
--^~~~~~~~~~
--
