-- A multiple declaration that borrows into a list that a global holds is rejected like `r := &G.xs[0]`: its hidden
-- local is checked as a declaration (N-58 review).
type H:
    xs []str
    n int
global G H = H{xs: {'g'.repeat(30)}, n: 1}
global K H = H{xs: {'k'.repeat(30)}, n: 2}
fn take(r &str):
    G.xs = {}
    print(r.*)

fn f():
    r, n := &G.xs[0], 1
    G.xs = {}
    print(r.*)
    print(n)

f()

--cytest: error
--CompileError: `&G.xs[0]` borrows into a list or a map that a global holds, but a call can change the global and move what the borrow points to. Use the borrow in the statement that takes it (`G[k] += v`, `G.get_or_put(k, v).* += 1`), or copy the value.
--
--@MainPath():13:13:
--    r, n := &G.xs[0], 1
--            ^~~~~~~~
--
