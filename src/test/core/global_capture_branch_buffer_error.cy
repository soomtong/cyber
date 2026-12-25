-- An `if` unwrap capture of a branch value that borrows into a list that a global holds is an error (N-47).
type H:
    xs []str

fn (scope &H) items() -> scope [&]str:
    return self.xs.span()

fn mk() -> ^H:
    return ^H{xs: {'a'.repeat(30), 'b'.repeat(30)}}

global G H = H{xs: {'g'.repeat(30), 'k'.repeat(30)}}

fn pick(c bool):
    if (if (c) ?&str(&G.xs[0]) else none) |v|:
        G.xs = {}
        print(v.*)

pick(true)

--cytest: error
--CompileError: `if (c) ?&str(&G.xs[0]) else none` borrows into a list or a map that a global holds, but a call can change the global and move what the borrow points to. Use the borrow in the statement that takes it (`G[k] += v`, `G.get_or_put(k, v).* += 1`), or copy the value.
--
--@MainPath():14:9:
--    if (if (c) ?&str(&G.xs[0]) else none) |v|:
--        ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--
