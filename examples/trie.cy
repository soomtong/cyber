-- Completes words from their first letters with a trie: a tree whose edges are letters, so the words that start
-- with a prefix are the words below the node that the prefix leads to. Each node keeps how many words pass through
-- it, which ranks the completions by how common the next letters are:
--   cyber examples/trie.cy
--   cyber examples/trie.cy ca tr x
-- The words are a built-in list of programming terms, or the lines of stdin when it is a pipe.
use os

const Words = '''array assert async await binary bit block branch break buffer byte cache call case cast catch char
class closure compile const continue core cursor data debug decode default defer delete deque dict encode enum
error event field file filter float format frame function generic graph hash heap index inline integer interface
iterator join key lambda lexer list literal lock loop macro map match memory merge method module mutex node null
object option parse parser pattern pointer process queue range record reference regex return runtime scope set
slice socket sort stack static stream string struct switch symbol syntax task template test thread throw token
trait tree trie try tuple type union unsafe value variable vector void while yield'''

type Node:
    children Map[r32, ^Node]
    -- Whether a word ends here, and how many words pass through.
    word     bool
    count    int

fn Node :: @init() -> Node:
    return {children=Map[r32, ^Node]{}, word=false, count=0}

type Trie:
    root ^Node

fn Trie :: @init() -> Trie:
    return {root=^Node()}

fn (&Trie) add(word str):
    if self.contains(word):
        return
    n := self.root
    n.count += 1
    for word.runes() |r|:
        if n.children.get(r) |child|:
            n = child
        else:
            child := ^Node()
            n.children[r] = child
            n = child
        n.count += 1
    n.word = true

-- The node that `prefix` leads to.
fn (&Trie) find(prefix str) -> ?^Node:
    n := self.root
    for prefix.runes() |r|:
        n = n.children.get(r) ?else return none
    return n

fn (&Trie) contains(word str) -> bool:
    return self.find(word)?.word ?else false

-- The words that start with `prefix`, the most common branches first, at most `limit` of them.
fn (&Trie) complete(prefix str, limit int) -> []str:
    res := []str{}
    if self.find(prefix) |n|:
        walk(n, prefix, limit, &&res)
    return res

fn walk(n ^Node, word str, limit int, out &&[]str):
    if out.len() == limit:
        return
    if n.word:
        out.append(word)
    kids := n.children.keys()
    kids.sort_by_key(|r| -n.children[r].count)
    for kids |r|:
        walk(n.children[r], word + str(r), limit, out)

fn main() -> !void:
    trie := Trie()
    text := if (os.stdin().is_terminal()) Words else os.read_stdin()!
    for text.split() |w|:
        trie.add(w.lower())
    args := os.args()[1..]
    prefixes := if (args.len() > 0) args else 'c tr s re x'.split()
    for prefixes |p|:
        n := trie.find(p)?.count ?else 0
        if n == 0:
            print('%{p.pad_right(4)} no words')
            continue
        print('%{p.pad_right(4)} %{n} words: %{trie.complete(p, 6).join(' ')}')
    print('`trie` is a word: %{trie.contains('trie')}, `tri` is not: %{!trie.contains('tri')}')
