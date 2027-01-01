use random
use t 'test'
use time

-- The stream of a seed is promised by the manual. The first values are those of the reference C code of
-- SplitMix64 and Xoshiro256++ (https://prng.di.unimi.it/xoshiro256plusplus.c).
rng := random.Rng(0)
t.eq(r64(0x53175d61490b23df), rng.next())
t.eq(r64(0x61da6f3dc380d507), rng.next())
t.eq(r64(0x5c0fdf91ec9a7bfc), rng.next())
rng = random.Rng(42)
t.eq(r64(0xd0764d4f4476689f), rng.next())
t.eq(r64(0x519e4174576f3791), rng.next())
rng = random.Rng(-1)
t.eq(r64(0x56ccf8ce948e27b2), rng.next())

-- Floats take the top 53 bits.
rng = random.Rng(42)
t.eq(0.8143051451229099, rng.float())
t.eq(0.3188210400616611, rng.float())

-- The other draws of a seed are pinned too: a change is a breaking change of a release. The values were checked
-- with a Python copy of the algorithms (Lemire's method, 53-bit floats, polar method, Fisher-Yates).
rng = random.Rng(7)
t.eq_slice([]int{5, 2, 2, -1342741834608672453}, []int{rng.int(0..100), rng.int(1..=6), rng.int(-5..5), rng.int(int.min..int.max)})
t.eq(4.890978565643689, rng.uniform(2.0, 5.0))
t.eq(9.461102168282183, rng.normal(10.0, 2.0))
xs := []int{1, 2, 3, 4, 5, 6, 7, 8}
rng.shuffle(&&xs)
t.eq_slice([]int{2, 4, 8, 5, 6, 1, 7, 3}, xs)
t.eq('b', rng.choice({'a', 'b', 'c', 'd'}).?)

-- `seed` starts the stream again. A copy is not possible, so `Rng` is seeded again to repeat.
rng.seed(7)
t.eq(5, rng.int(0..100))

-- Ranges.
rng = random.Rng(1)
for 0..1000:
    n := rng.int(3..7)
    t.assert(n >= 3 and n < 7)
    d := rng.int(1..=6)
    t.assert(d >= 1 and d <= 6)
    f := rng.float()
    t.assert(f >= 0.0 and f < 1.0)
    u := rng.uniform(-2.5, 2.5)
    t.assert(u >= -2.5 and u < 2.5)
t.eq(4, rng.int(4..5))
t.eq(1.5, rng.uniform(1.5, 1.5))
t.eq(false, rng.chance(0.0))
t.eq(true, rng.chance(1.0))
t.eq(3.0, rng.normal(3.0, 0.0))
-- Every value of a small range comes up about as often.
counts := []int(6, 0)
for 0..60000:
    counts[rng.int(0..6)] += 1
for counts |c|:
    t.assert(c > 9500 and c < 10500)

-- `choice` and `shuffle`.
empty := []str{}
t.eq(true, rng.choice(empty) == none)
t.eq('x', rng.choice({'x'}).?)
words := []str{'a', 'b', 'c', 'd', 'e'}
rng.shuffle(&&words)
t.eq(5, words.len())
for {'a', 'b', 'c', 'd', 'e'} |w|:
    t.assert(words.contains(w))
one := []str{'only'}
rng.shuffle(&&one)
t.eq('only', one[0])
none_ := []int{}
rng.shuffle(&&none_)
t.eq(0, none_.len())

-- The module functions use the thread's generator.
random.seed(123)
a := random.int(0..1000000000)
b := random.float()
random.seed(123)
t.eq(a, random.int(0..1000000000))
t.eq(b, random.float())
t.eq(random.Rng(123).int(0..1000000000), a)
random.seed_os()
t.assert(random.chance(1.0))
t.assert(random.choice({1, 2, 3}).? <= 3)
nums := []int{1, 2, 3}
random.shuffle(&&nums)
t.eq(6, nums[0] + nums[1] + nums[2])
n := random.normal(0.0, 1.0)
t.assert(n == n)
t.assert(random.next() != random.next())

-- Weights: an index with the weight 0 never comes, and the others come in proportion.
var w random.Rng = random.Rng(7)
hits := []int(4, 0)
for 0..10000:
    hits[w.weighted({0, 1, 0, 3})] += 1
t.eq(0, hits[0] + hits[2])
t.assert(hits[1] > 2200 and hits[1] < 2800)
t.eq(1, random.weighted({0, 5, 0}))

-- `sample` takes elements of different places and leaves the list.
deck := []str{'a', 'b', 'c', 'd'}
hand := w.sample(deck, 4)
hand.sort()
t.eq(true, hand == deck)
t.eq(0, random.sample(deck, 0).len())
firsts := []int(4, 0)
for 0..8000:
    pair := w.sample({0, 1, 2, 3}, 2)
    t.assert(pair[0] != pair[1])
    firsts[pair[1]] += 1
for firsts |n|:
    t.assert(n > 1800 and n < 2200)

-- The functions of the module and the methods draw alike.
random.seed(5)
var same random.Rng = random.Rng(5)
t.eq(same.weighted({1, 2, 3}), random.weighted({1, 2, 3}))
t.eq(true, same.sample(deck, 3) == random.sample(deck, 3))

-- `Rng()` is seeded from the system.
r1 := random.Rng()
r2 := random.Rng()
t.assert(r1.next() != r2.next())

-- Secure values.
t.eq(16, random.secure_bytes(16).len())
t.eq(0, random.secure_bytes(0).len())
tok := random.token_hex(16)
t.eq(32, tok.len())
for 0..tok.len() |i|:
    c := tok[i]
    t.assert((c >= '0' and c <= '9') or (c >= 'a' and c <= 'f'))
t.assert(random.token_hex(16) != tok)
for 0..200:
    s := random.secure_int(1..=6)
    t.assert(s >= 1 and s <= 6)
t.eq(9, random.secure_int(9..10))
_ = random.secure_int(int.min..int.max)

-- uuid4: version 4, variant of RFC 9562, lower-case hex.
id := random.uuid4()
t.eq(36, id.len())
t.eq('4', id[14..15])
t.assert({'8', '9', 'a', 'b'}.contains(id[19..20]))
for {8, 13, 18, 23} |i|:
    t.eq('-', id[i..i + 1])
t.eq(id.lower(), id)
t.assert(random.uuid4() != id)

-- uuid5: the same UUID for a namespace and a name (RFC 9562 A.4, Python's `uuid.uuid5`).
t.eq('2ed6657d-e927-568b-95e1-2665a8aea6a2', random.uuid5(random.ns_dns, 'www.example.com'))
t.eq('886313e1-3b8a-5372-9b90-0c9aee199e5d', random.uuid5(random.ns_dns, 'python.org'))
t.eq('4c565f0d-3f5a-5890-b41b-20cf47701c5e', random.uuid5(random.ns_url, 'http://python.org/'))
t.eq(random.uuid5(random.ns_dns, 'python.org'), random.uuid5(random.ns_dns.upper(), 'python.org'))
t.eq('5', random.uuid5(random.ns_oid, '')[14..15])
-- A UUID that another one made can be a namespace.
t.eq(random.uuid5(id, 'a'), random.uuid5(id, 'a'))
t.assert(random.uuid5(id, 'a') != random.uuid5(id, 'b'))

-- uuid7: version 7, the time in milliseconds first, and always increasing.
fn hex_value(s str) -> int:
    n := 0
    for s |b|:
        n = n * 16 + (if (b >= 'a') int(b - 'a') + 10 else int(b - '0'))
    return n

before := time.now().unix_millis()
first := random.uuid7()
after := time.now().unix_millis()
t.eq(36, first.len())
t.eq('7', first[14..15])
t.assert({'8', '9', 'a', 'b'}.contains(first[19..20]))
for {8, 13, 18, 23} |i|:
    t.eq('-', first[i..i + 1])
t.eq(first.lower(), first)
ms := hex_value(first[0..8] + first[9..13])
t.assert(ms >= before and ms <= after)
var prev str = first
for 0..2000:
    next := random.uuid7()
    t.assert(next > prev)
    prev = next


--cytest: pass
