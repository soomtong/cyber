global G Map[str, []int] = {}
fn grow() -> int:
    G['b'] = {}
    return 7
G.get_or_put('a', {}).append(grow())

--cytest: error
--CompileError: `G.get_or_put('a', {})` borrows into a list or a map that a global holds, and this argument can run code that changes the global and moves what the borrow points to. Read the argument into a local first.
--
--@MainPath():5:30:
--G.get_or_put('a', {}).append(grow())
--                             ^~~~~~
--
