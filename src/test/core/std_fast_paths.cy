use test

-- The std ops that have a native or `ptr` fast path give the same results as before at their edges: str order, map
-- inserts through `get_or_put`, `int.parse`, `split`, `lines`, `join`, `trim`, slice growth and `sort`.

-- str order is by bytes, then by length.
words := []str{'', 'a', 'ab', 'abc', 'Ab', 'b', '가', '가나', 'é'}
for words |a|:
    for words |b|:
        c := a.compare(b)
        test.eq(a < b, c == .lt)
        test.eq(a > b, c == .gt)
        test.eq(a <= b, c != .gt)
        test.eq(a >= b, c != .lt)
        test.eq(a == b, c == .eq)
        test.eq(a.less(b), a < b)
test.eq(true, 'abc' < 'abd')
test.eq(true, 'ab' < 'abc')
test.eq(false, 'b' < 'abc')
test.eq(true, 'Z' < 'a')
test.eq(true, 'a\x00' > 'a')

-- The operators take borrows.
fn before(a &str, b &str) -> bool:
    return a < b
bx := 'x'
by := 'y'
test.eq(true, before(&bx, &by))
test.eq(false, before(&by, &bx))
sorted := []str{'pear', 'apple', '', 'Apple', 'fig', 'apples'}
sorted.sort()
test.eq_slice({'', 'Apple', 'apple', 'apples', 'fig', 'pear'}, sorted)

-- `len()`, `s[i]` and the order of strs are single instructions. A byte above 0x7f stays unsigned, the length leaves
-- out the ASCII flag, and `str.len` still works as a function value.
hb := 'é\xff가'
test.eq(6, hb.len())
test.eq(0xc3, int(hb[0]))
test.eq(0xff, int(hb[2]))
test.eq(0x80, int(hb[hb.len()-1]))
test.eq(0, ''.len())
len_fn := str.len
test.eq(6, len_fn(&hb))
test.eq(true, '\xff' > 'a')
test.eq(true, 'ab\x00' > 'ab')
test.eq(false, 'b' < 'ab')
-- A `^str` receiver is not a scalar operand, so it goes to the host function.
hr := ^'heap'
test.eq(4, hr.len())
test.eq(0x65, int(hr[1]))
_ = hr.len()
type HeapStrBox:
    s ^str
hbox := HeapStrBox{s: ^'abc'}
test.eq(3, hbox.s.len())
fn heap_str_sum(r &^str) -> int:
    return r.len() + int(r.*[0])
test.eq(108, heap_str_sum(&hr))
ho := Object(^'abc')
test.eq(3, ho.downcast(^str).len())

-- `get_or_put` adds a missing key and finds a present one, also after a remove left a tombstone. The map keeps the
-- order that `set` gives.
m := Map[str, int]{}
n := Map[str, int]{}
for 0..300 |i|:
    k := 'w%{(i * 37) % 113}'
    m.get_or_put(k, 0).* += 1
    if n.get(k) |c|:
        n[k] = c + 1
    else:
        n[k] = 1
    if i % 7 == 0:
        r := 'w%{(i * 11) % 113}'
        _ = m.try_remove(r)
        _ = n.try_remove(r)
test.eq(n.size(), m.size())
mk := []str{}
nk := []str{}
for m |e|:
    mk += '%{e.key}=%{e.value}'
for n |e|:
    nk += '%{e.key}=%{e.value}'
test.eq_slice(nk, mk)
lists := Map[int, []str]{}
for 0..30 |i|:
    lists.get_or_put(i % 5, []str{}).*.append('x%{i}')
test.eq_slice({'x4', 'x9', 'x14', 'x19', 'x24', 'x29'}, lists[4])

-- `int.parse` fails on any byte that is not a digit before it reports an overflow.
fn parse(s str) -> str:
    v := int.parse(s) !else |e|:
        return '%{e}'
    return '%{v}'
test.eq('12345', parse('12345'))
test.eq('0', parse('-0'))
test.eq('7', parse('+7'))
test.eq('12', parse('00012'))
test.eq('error.InvalidCharacter', parse(''))
test.eq('error.InvalidCharacter', parse('-'))
test.eq('error.InvalidCharacter', parse('+'))
test.eq('error.InvalidCharacter', parse(' 1'))
test.eq('error.InvalidCharacter', parse('1_0'))
test.eq('error.InvalidCharacter', parse('٣'))
test.eq('9223372036854775807', parse('9223372036854775807'))
test.eq('error.Overflow', parse('9223372036854775808'))
test.eq('-9223372036854775808', parse('-9223372036854775808'))
test.eq('error.Overflow', parse('-9223372036854775809'))
test.eq('error.InvalidCharacter', parse('99999999999999999999x'))
test.eq(-12, i32.parse('-12') !else 0)

-- `split(sep)` keeps empty pieces, and an empty `sep` is never found.
test.eq_slice({''}, ''.split(','))
test.eq_slice({'a', '', 'b', ''}, 'a,,b,'.split(','))
test.eq_slice({'', ''}, ','.split(','))
test.eq_slice({'a,,b,'}, 'a,,b,'.split(''))
test.eq_slice({'a', 'b,'}, 'a,,b,'.split(',,'))
test.eq_slice({'한', '글'}, '한,글'.split(','))
test.eq_slice({'a,b'}, 'a,b'.split('a,b,c'))
test.eq_slice({'a', 'b', 'c'}, '  a b\t\nc '.split())
test.eq_slice({'가', '나', '다'}, '가 나\u{3000}다'.split())
test.eq(0, ' \n '.split().len())

-- `lines` drops one line break at the end and the `\r` of `\r\n`.
test.eq(0, ''.lines().len())
test.eq_slice({''}, '\n'.lines())
test.eq_slice({'a', 'b'}, 'a\nb\n'.lines())
test.eq_slice({'a', 'b'}, 'a\r\nb'.lines())
test.eq_slice({'', ''}, '\r\n\r\n'.lines())
test.eq_slice({'a', '', 'b'}, 'a\n\nb'.lines())

-- `join` of strs: an empty list, one element, empty pieces, and a result that is not ASCII.
test.eq('', []str{}.join(','))
test.eq('a', []str{'a'}.join('한'))
test.eq('a, b, ', []str{'a', 'b', ''}.join(', '))
x := []str{'가', 'b'}.join('-')
test.eq('가-b', x)
test.eq(3, x.count())
y := []str{'ab', 'c'}.join('é')
test.eq(4, y.count())
test.eq('p/q', Array[str]{'p', 'q'}.join('/'))
test.eq('y|z', []str{'x', 'y', 'z'}[1..].join('|'))
test.eq('1+2', []int{1, 2}.join('+'))

-- `trim` takes spaces, tabs and line breaks, and only them.
test.eq('', ''.trim())
test.eq('', ' \t\r\n'.trim())
test.eq('a b', '  a b  '.trim())
test.eq('a b  ', '  a b  '.trim_left())
test.eq('  a b', '  a b  '.trim_right())
test.eq('한', ' 한 '.trim())
test.eq('\u{a0}a\u{a0}', '\u{a0}a\u{a0}'.trim())

-- A slice that grows moves its strs to the larger buffer. A copy that shares the old buffer keeps its own view.
grow := []str{}
for 0..100 |i|:
    grow += 'item %{i}'
shared := grow
grow += 'last'
test.eq(100, shared.len())
test.eq(101, grow.len())
test.eq('item 99', shared[99])
test.eq('last', grow[100])
part := grow[10..20]
part += 'tail'
test.eq('item 20', grow[20])
test.eq('tail', part[10])

-- Nested slices move too. The test fails on a leak, and a double free would break the values read back.
nested := [][]str{}
for 0..40 |i|:
    nested += []str{'n%{i}', 'm%{i}'}
keep := nested[3]
nested += []str{'end'}
test.eq('m3', keep[1])
test.eq('n39', nested[39][0])
test.eq('end', nested[40][0])

-- `sort(less)` is stable: records with the same key keep their order.
type Rec:
    name  str
    score int

recs := []Rec{}
seed := 1
for 0..200 |i|:
    seed = seed * 16807 % 2147483647
    recs += Rec{name: 'r%{i}', score: seed % 5}
recs.sort(|a, b| a.score > b.score)
for 1..recs.len() |i|:
    test.assert(recs[i-1].score >= recs[i].score)
    if recs[i-1].score == recs[i].score:
        prev := int.parse(recs[i-1].name[1..]) !else -1
        cur := int.parse(recs[i].name[1..]) !else -1
        test.assert(prev < cur)

--cytest: pass
