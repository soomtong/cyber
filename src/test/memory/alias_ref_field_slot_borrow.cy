-- A borrow of a reference slot in an object behind a reference (`&a.n.r` of `r ^[]str`) keeps the object that holds
-- the slot, not the list that the slot points to (N-54 review).
use t 'test'

type NN:
    r ^[]str
    k int

type AA:
    n ^NN

fn f():
    a := ^AA{n: ^NN{r: ^[]str{'a'.repeat(30)}, k: 1}}
    b := a
    r := &a.n.r
    print(r.*[0])
    -- `r` is done.
    b.n = ^NN{r: ^[]str{'b'.repeat(30)}, k: 2}
    t.eq(a.n.r[0], 'b'.repeat(30))

f()

--cytest: pass
