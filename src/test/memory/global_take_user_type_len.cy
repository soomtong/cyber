-- The `len` of a type of the program says nothing about what a call that took the value out would lose (N-149).
type L:
    n int
    s str
fn L::@init_sequence(init [&]int) -> L: return L{n: init.len(), s: 'a'.repeat(3)}
fn (&L) len(unit int) -> int: return self.n + unit
fn (&&L) add(v int): self.n += v
global G Map[int, L] = {}
G[1] = {}
G[1].add(3)
print(G[1].n)

--cytest: pass
--3
