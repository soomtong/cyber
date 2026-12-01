type Node:
    name str

fn (scope &Node) name_ref() -> scope &str:
    return &self.name

fn mk(s str) -> ?Node:
    return Node{name=s}

r := mk('ab')?.name_ref()

--cytest: error
--CompileError: The result of `?.` can not borrow from a temporary option. Keep the option in a local first (`o := f()`, then `o?.x`).
--
--@MainPath():10:6:
--r := mk('ab')?.name_ref()
--     ^~~~~~~~~~~~~~~~~~~~
--
