-- A borrow that a `scope` call on a global returns, converted to an option, borrows into the list that the global holds (N-43).
type E:
    name str
    tags []str

type H:
    xs []str
    es []E

fn (scope &H) items() -> scope [&]str:
    return self.xs.span()

fn (scope &H) elems() -> scope [&]E:
    return self.es.span()

fn (scope &H) fst() -> scope &str:
    return &self.xs[0]

fn (scope &H) efst() -> scope &E:
    return &self.es[0]

fn mk() -> ^H:
    return ^H{xs: {'a'.repeat(30), 'b'.repeat(30)}, es: {E{name: 'n'.repeat(30), tags: {'t'.repeat(30)}}}}

global G H = H{xs: {'a'.repeat(30)}, es: {}}
o := ?&str(G.fst())
G.xs = {'zz'}
print(o.?.*)

--cytest: error
--CompileError: `?&str(G.fst())` borrows into a list or a map that a global holds, but a call can change the global and move what the borrow points to. Use the borrow in the statement that takes it (`G[k] += v`, `G.get_or_put(k, v).* += 1`), or copy the value.
--
--@MainPath():26:6:
--o := ?&str(G.fst())
--     ^~~~~~~~~~~~~~
--
