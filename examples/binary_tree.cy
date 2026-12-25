-- A binary search tree that maps keys to values in key order: each node's left subtree holds the smaller keys and
-- its right subtree the larger ones. It counts the words of a text, lists them in order, finds a range of them and
-- removes some, and draws the tree on its side:
--   cyber examples/binary_tree.cy
--   cyber examples/binary_tree.cy pear apple fig kiwi banana
use os

type Node[K Any, V Any]:
    key   K
    val   V
    left  ?^Node[K, V]
    right ?^Node[K, V]

type Tree[K Any, V Any]:
    root ?^Node[K, V]
    len  int

fn Tree[]::@init() -> Self:
    return {root: none, len: 0}

fn (&Tree[]) get(key K) -> ?V:
    cur := self.root
    while cur |n|:
        if key == n.key:
            return n.val
        cur = if (key < n.key) n.left else n.right
    return none

-- Sets the value of `key`, adding a node when the key is new.
fn (&&Tree[]) set(key K, val V):
    self.root = self.insert(self.root, key, val)

fn (&&Tree[]) insert(node ?^Node[K, V], key K, val V) -> ?^Node[K, V]:
    n := node ?else:
        self.len += 1
        return ^Node[K, V]{key: key, val: val, left: none, right: none}
    if key < n.key:
        n.left = self.insert(n.left, key, val)
    else key > n.key:
        n.right = self.insert(n.right, key, val)
    else:
        n.val = val
    return n

-- Removes `key` and returns whether it was in the tree. A node with two children stays: it takes the key and the value
-- of the smallest node on its right, and that node is removed instead.
fn (&&Tree[]) remove(key K) -> bool:
    len := self.len
    self.root = self.delete(self.root, key)
    return self.len < len

fn (&&Tree[]) delete(node ?^Node[K, V], key K) -> ?^Node[K, V]:
    n := node ?else return none
    if key < n.key:
        n.left = self.delete(n.left, key)
        return n
    if key > n.key:
        n.right = self.delete(n.right, key)
        return n
    left := n.left ?else:
        self.len -= 1
        return n.right
    right := n.right ?else:
        self.len -= 1
        return left
    min := right
    while min.left |l|:
        min = l
    n.key, n.val = min.key, min.val
    n.right = self.delete(right, min.key)
    return n

fn (&Tree[]) height() -> int:
    return depth(self.root)

fn depth(node ?^Node[%K, %V]) -> int:
    n := node ?else return 0
    return 1 + max(depth(n.left), depth(n.right))

-- The keys from `lo` to `hi`, both included, in order. It goes down only into the subtrees that can hold such a key.
fn (&Tree[]) range(lo K, hi K) -> []K:
    res := []K{}
    collect(self.root, lo, hi, &&res)
    return res

fn collect(node ?^Node[%K, %V], lo K, hi K, out &&[]K):
    n := node ?else return
    if lo < n.key:
        collect(n.left, lo, hi, out)
    if lo <= n.key and n.key <= hi:
        out.append(n.key)
    if n.key < hi:
        collect(n.right, lo, hi, out)

-- Starts a loop over the tree in key order. The cursor is a stack of nodes whose keys are still to come. The key of
-- the top node is next, since its left subtree is done.
fn (&Tree[]) iterator() -> []^Node[K, V]:
    stack := []^Node[K, V]{}
    push_left(&&stack, self.root)
    return stack

fn (&Tree[]) next(stack &&[]^Node[K, V]) -> ?MapEntry[K, V]:
    n := stack.pop() ?else return none
    push_left(stack, n.right)
    return {key: n.key, value: n.val}

fn push_left(stack &&[]^Node[%K, %V], node ?^Node[K, V]):
    cur := node
    while cur |n|:
        stack.append(n)
        cur = n.left

-- The tree drawn on its side, with the root on the left and the larger keys at the top.
fn (&Tree[]) draw() -> str:
    lines := []str{}
    draw_node(self.root, '', &&lines)
    return lines.join('\n')

fn draw_node(node ?^Node[%K, %V], indent str, lines &&[]str):
    n := node ?else return
    draw_node(n.right, indent + '    ', lines)
    lines.append('%{indent}%{n.key}')
    draw_node(n.left, indent + '    ', lines)

const Sample = 'the quick brown fox jumps over the lazy dog and the dog sleeps while the fox runs'

fn main():
    args := os.args()[1..]
    words := if (args.len() > 0) args else Sample.split()
    counts := Tree[str, int]()
    for words |w|:
        counts.set(w, (counts.get(w) ?else 0) + 1)
    print('%{counts.len} words, height %{counts.height()}:')
    print(counts.draw())
    print('\nIn order:')
    for counts |e|:
        print('  %{e.key.pad_right(8)} %{e.value}')
    print('\nFrom d to l: %{counts.range('d', 'l').join(' ')}')
    for {'the', 'fox', 'cat'} |w|:
        print('remove %{w}: %{counts.remove(w)}')
    print('%{counts.len} words left, height %{counts.height()}')
