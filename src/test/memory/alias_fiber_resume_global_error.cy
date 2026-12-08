-- `resume` runs the code of the fiber, which can change the global that the receiver borrows into.
global G Map[str, []FiberStatus] = {}

fn body():
    for 0..200 |i|:
        G['k%{i}'] = {}

f := fiber body()
G.get_or_put('a', {}).append(f.resume())

--cytest: error
--CompileError: `G.get_or_put('a', {})` borrows into a list or a map that a global holds, and this argument can run code that changes the global and moves what the borrow points to. Read the argument into a local first.
--
--@MainPath():9:30:
--G.get_or_put('a', {}).append(f.resume())
--                             ^~~~~~~~~~
--
