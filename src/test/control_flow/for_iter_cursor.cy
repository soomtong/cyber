use test

-- `next` can take the cursor as `&&S` and replace a managed value in it: a linked list.
type Node:
    value int
    next  ?^Node

type List:
    head ?^Node

fn (&List) iterator() -> ?^Node:
    return self.head

fn (&List) next(cur &&?^Node) -> ?int:
    n := cur.* ?else return none
    cur.* = n.next
    return n.value

list := List{head: ^Node{value: 1, next: ^Node{value: 2, next: ^Node{value: 3, next: none}}}}
sum := 0
for list |v|:
    sum += v
test.eq(sum, 6)
-- The list is intact for another loop, with an index.
last := 0
for list |i, v|:
    last = i * 10 + v
test.eq(last, 23)

--cytest: pass
