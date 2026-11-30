type W(int):
    with Borrow[`+`]

fn (W) `+`(o W) -> W:
    return W{1}

_ = W{1}

--cytest: error
--CompileError: `W` declares the operator `+` and also borrows it.
--
--@MainPath():2:10:
--    with Borrow[`+`]
--         ^~~~~~~~~~~
--@MainPath():1:1:
--type W(int):
--^~~~~~~~~~
--
