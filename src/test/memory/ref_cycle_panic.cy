type Node:
    name str
    next ?^Node

fn (&Node) @deinit():
    print('deinit %{self.name}')

a := ^Node{name: 'a', next: none}
b := ^Node{name: 'b', next: a}
a.next = b

-- A tree without a back reference ends without a panic.
type Tree:
    kids []^Tree
t := ^Tree{kids: {}}
t.kids.append(^Tree{kids: {}})

--cytest: panic
--panic: Reference cycle: 2 heap objects are still alive after the program ended: `Node` x2. A cycle of `^T` references keeps them alive, and their `@deinit` did not run. Point back to a parent with an index or a key instead of a `^T`.
--
--[trace]
