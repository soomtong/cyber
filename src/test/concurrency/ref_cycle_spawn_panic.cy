type Node:
    next ?^Node

fn make() -> int:
    a := ^Node{next: none}
    b := ^Node{next: a}
    a.next = b
    return 7

f := spawn make()
print(f.await())

--cytest: panic
--panic: Spawned thread panicked: Reference cycle: 2 heap objects are still alive after the thread ended: `Node` x2. A cycle of `^T` references keeps them alive, and their `@deinit` did not run. Point back to a parent with an index or a key instead of a `^T`.
--
--[trace]
--@MainPath():11:7 main:
--print(f.await())
--      ^
