type Node:
    name str

fn (scope &Node) name_ref() -> scope &str:
    return &self.name

var n ?Node = Node{name='ab'}
r := n?.name_ref()
n = none
print(r.?.*)

--cytest: error
--CompileError: Expected exclusive access. There is another active borrow to `n`.
--
--@MainPath():9:1:
--n = none
--^~~~~~~~
--