-- A singly linked list: each node holds a value and owns the next node through a `?^Node[T]`. It is built by
-- pushing at the front, then turned around, sorted by merge sort, which needs no random access, and freed of
-- repeats, all by relinking the nodes without copying the values:
--   cyber examples/linked_list.cy
--   cyber examples/linked_list.cy 5 3 9 3 1 9 4
use os

type Node[T Any]:
    value T
    next  ?^Node[T]

type List[T Any]:
    with Display
    head ?^Node[T]
    len  int

fn List[]::@init() -> Self:
    return {head: none, len: 0}

fn (&&List[]) push(value T):
    self.head = ^Node[T]{value: value, next: self.head}
    self.len += 1

fn (&&List[]) pop() -> ?T:
    n := self.head ?else return none
    self.head = n.next
    self.len -= 1
    return n.value

-- Turns the list around: each node points back at the one before it.
fn (&&List[]) reverse():
    var prev ?^Node[T] = none
    cur := self.head
    while cur |n|:
        cur = n.next
        n.next = prev
        prev = n
    self.head = prev

-- The middle value, the first of the two middle ones for an even length.
fn (&List[]) middle() -> ?T:
    head := self.head ?else return none
    return middle_node(head).value

-- The middle node. A cursor that takes two steps for each step of another is at the end when the other is in the
-- middle.
fn middle_node(head ^Node[%T]) -> ^Node[T]:
    slow := head
    fast := head
    while fast.next?.next |f|:
        slow = slow.next.?
        fast = f
    return slow

fn (&&List[]) sort():
    self.head = merge_sort(self.head)

-- Cuts the list in the middle, sorts the halves and merges them. Equal values keep their order.
fn merge_sort(head ?^Node[%T]) -> ?^Node[T]:
    first := head ?else return none
    mid := middle_node(first)
    second := mid.next ?else return first
    mid.next = none
    return merge(merge_sort(first), merge_sort(second))

fn merge(a ?^Node[%T], b ?^Node[T]) -> ?^Node[T]:
    x := a ?else return b
    y := b ?else return x
    if y.value < x.value:
        y.next = merge(x, y.next)
        return y
    x.next = merge(x.next, y)
    return x

-- Drops the values equal to the one before them, so a sorted list keeps one of each.
fn (&&List[]) dedup():
    cur := self.head
    while cur |n|:
        while n.next |next|:
            if next.value != n.value:
                break
            n.next = next.next
            self.len -= 1
        cur = n.next

-- `for list |v|` starts at the head and moves the cursor along.
fn (&List[]) iterator() -> ?^Node[T]:
    return self.head

fn (&List[]) next(cur &&?^Node[T]) -> ?T:
    n := cur.* ?else return none
    cur.* = n.next
    return n.value

fn (&List[]) text() -> str:
    parts := []str{}
    for self |v|:
        parts += str(v)
    return if (parts.len() == 0) '()' else parts.join(' -> ')

fn main():
    args := os.args()[1..]
    texts := if (args.len() > 0) args else '5 3 9 3 1 9 4 7 1'.split()
    list := List[int]()
    for texts |t|:
        list.push(int.parse(t) !else:
            eprint('`%{t}` is not a whole number.')
            os.exit(1))
    print('pushed:   %{list}')
    list.reverse()
    print('reversed: %{list}, the middle is %{list.middle() ?else 0}')
    list.sort()
    print('sorted:   %{list}')
    list.dedup()
    print('dedup:    %{list} (%{list.len} values)')
    while list.pop() |v|:
        if v > 4:
            break
    print('popped up to the first above 4: %{list}')
