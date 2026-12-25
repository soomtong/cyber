-- A least recently used (LRU) cache: it keeps the values of the last `cap` keys that were used and drops the one
-- unused the longest when a new key needs room. A `Map` finds the slot of a key, and the slots are chained from the
-- most to the least recently used. A doubly linked list of `^Slot` would make each pair of neighbors keep each
-- other alive, so the links are indexes into the list of slots.
--   cyber examples/lru_cache.cy
--   cyber examples/lru_cache.cy -cap=2 a b a c b d a
-- The arguments are the keys of the requests. A request for a key that is not in the cache loads it.
use os

type Slot[K Any, V Any]:
    key  K
    val  V
    prev ?int
    next ?int

type Lru[K Any, V Any]:
    with Display
    index Map[K, int]
    slots []Slot[K, V]
    -- The most and the least recently used slot.
    head  ?int
    tail  ?int
    cap   int

fn Lru[]::@init(cap int) -> Self:
    if cap < 1:
        panic('An `Lru` needs room for 1 key or more.')
    return {index: Map[K, int]{}, slots: {}, head: none, tail: none, cap: cap}

-- Takes slot `i` out of the chain.
fn (&&Lru[]) unlink(i int):
    prev, next := self.slots[i].prev, self.slots[i].next
    if prev |p|:
        self.slots[p].next = next
    else:
        self.head = next
    if next |n|:
        self.slots[n].prev = prev
    else:
        self.tail = prev

-- Puts slot `i` at the front of the chain.
fn (&&Lru[]) link_front(i int):
    self.slots[i].prev = none
    self.slots[i].next = self.head
    if self.head |h|:
        self.slots[h].prev = i
    else:
        self.tail = i
    self.head = i

-- Makes slot `i` the most recently used.
fn (&&Lru[]) touch(i int):
    if self.head != i:
        self.unlink(i)
        self.link_front(i)

-- The value of `key`, which becomes the most recently used.
fn (&&Lru[]) get(key K) -> ?V:
    i := self.index.get(key) ?else return none
    self.touch(i)
    return self.slots[i].val

-- Sets the value of `key`. A full cache drops the least recently used key for it and returns that.
fn (&&Lru[]) put(key K, val V) -> ?K:
    if self.index.get(key) |i|:
        self.slots[i].val = val
        self.touch(i)
        return none
    if self.slots.len() < self.cap:
        i := self.slots.len()
        self.slots += Slot[K, V]{key: key, val: val, prev: none, next: none}
        self.index[key] = i
        self.link_front(i)
        return none
    i := self.tail.?
    old := self.slots[i].key
    self.index.remove(old)
    self.slots[i].key = key
    self.slots[i].val = val
    self.index[key] = i
    self.touch(i)
    return old

-- The keys from the most to the least recently used.
fn (&Lru[]) text() -> str:
    keys := []str{}
    cur := self.head
    while cur |i|:
        keys += str(self.slots[i].key)
        cur = self.slots[i].next
    return '[%{keys.join(' ')}]'

fn main():
    cap := 3
    keys := []str{}
    for os.args()[1..] |arg|:
        if arg.starts_with('-cap='):
            cap = int.parse(arg[5..]) !else 0
            if cap < 1:
                eprint('`%{arg}` needs a size of 1 or more, such as `-cap=3`.')
                os.exit(1)
        else:
            keys += arg
    if keys.len() == 0:
        keys = 'home about home blog post1 home post2 about post1 blog'.split()
    cache := Lru[str, str](cap)
    hits := 0
    for keys |k|:
        if cache.get(k) != none:
            hits += 1
            print('%{k.pad_right(6)} hit   %{cache}')
        else:
            gone := ''
            if cache.put(k, '<page %{k}>') |old|:
                gone = ', dropped %{old}'
            print('%{k.pad_right(6)} miss  %{cache}%{gone}')
    print('%{hits} of %{keys.len()} requests hit the cache.')
