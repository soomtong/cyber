use math

--| Pseudo-random numbers and secure random bytes.
--| The functions use a generator of the current thread. It is seeded from the system on first use, so each run
--| differs. A spawned thread does not share the generator of another thread. `seed(n)` makes the thread's sequence
--| repeat, and `Rng(n)` is a generator of its own:
--| ```cy
--| use random
--|
--| random.int(1..=6)                 -- one of 1 to 6
--| random.float()                    -- 0.0 up to, but not including, 1.0
--| random.choice({'rock', 'paper', 'scissors'}).?
--| xs := []int{1, 2, 3, 4}
--| random.shuffle(&&xs)
--|
--| rng := random.Rng(42)
--| rng.int(0..100)                   --> 81, in every run
--| ```
--| The generator is Xoshiro256++, seeded through SplitMix64. The same seed gives the same values in every version
--| and on every system. A release that changes the values of a seed makes a breaking change.
--| The generator is not secure. Use `secure_bytes`, `secure_int` and `token_hex` for keys, tokens and passwords.

-- The thread's generator (`t_*`) and the generator of an `Rng` (state as the first parameter). See `random.zig`.
#[bind] -fn t_next_() -> r64
#[bind] -fn next_(state [&]int) -> r64
#[bind] -fn t_range_(start int, end int) -> int
#[bind] -fn range_(state [&]int, start int, end int) -> int
#[bind] -fn t_float_() -> float
#[bind] -fn float_(state [&]int) -> float
#[bind] -fn t_uniform_(lo float, hi float) -> float
#[bind] -fn uniform_(state [&]int, lo float, hi float) -> float
#[bind] -fn t_normal_(mean float, sd float) -> float
#[bind] -fn normal_(state [&]int, mean float, sd float) -> float
#[bind] -fn t_seed_(n int)
#[bind] -fn seed_(state [&]int, n int)
#[bind] -fn t_seed_os_()
#[bind] -fn seed_os_(state [&]int)
#[bind] -fn secure_fill_(buf [&]byte) -> bool

-fn check_range(r Range):
    if r.end <= r.start:
        panic('The range %{r.start}..%{r.end} is empty.')

-fn check_uniform(lo float, hi float):
    if !math.is_finite(lo) or !math.is_finite(hi) or lo > hi:
        panic('Expected finite bounds with lo <= hi, found %{lo} and %{hi}.')

-fn check_chance(p float):
    if !(p >= 0.0 and p <= 1.0):
        panic('Expected a probability from 0.0 to 1.0, found %{p}.')

-fn check_normal(mean float, sd float):
    if !math.is_finite(mean) or !math.is_finite(sd) or sd < 0.0:
        panic('Expected a finite mean and a finite sd of 0.0 or more, found %{mean} and %{sd}.')

--| Returns the next 64 random bits.
fn next() -> r64:
    return t_next_()

--| Returns an integer of the range, every value equally likely. `int(0..n)` is one of `0` to `n - 1`, and `int(1..=6)`
--| is one of `1` to `6`. An empty range panics with 'The range 5..5 is empty.'.
fn int(r Range) -> int:
    check_range(r)
    return t_range_(r.start, r.end)

--| Returns a float from `0.0` up to, but not including, `1.0`, in steps of 2^-53.
fn float() -> float:
    return t_float_()

--| Returns a float from `lo` up to, but not including, `hi`, or `lo` when the two are equal. Bounds that are not
--| finite or `lo > hi` panic.
fn uniform(lo float, hi float) -> float:
    check_uniform(lo, hi)
    return t_uniform_(lo, hi)

--| Returns `true` with the probability `p`: `chance(0.25)` is `true` one time in four. `p` outside `0.0` to `1.0`
--| panics.
fn chance(p float) -> bool:
    check_chance(p)
    return t_float_() < p

--| Returns a float of the normal distribution with the mean `mean` and the standard deviation `sd`.
fn normal(mean float, sd float) -> float:
    check_normal(mean, sd)
    return t_normal_(mean, sd)

--| Returns an element of `xs`, each equally likely, or `none` when `xs` is empty.
fn choice(xs []%T) -> ?T:
    if xs.len() == 0:
        return none
    return xs[t_range_(0, xs.len())]

--| Puts the elements of `xs` in a random order, each order equally likely (Fisher-Yates).
fn shuffle(xs &&[]%T):
    i := xs.len() - 1
    while i > 0:
        j := t_range_(0, i + 1)
        xs[i], xs[j] = xs[j], xs[i]
        i -= 1

--| Returns an index of `weights`, each with a chance in proportion to its weight: `weighted({1, 3})` is 1 three times in
--| four. Panics when a weight is negative or not finite, when no weight is above 0, and
--| when the sum is too large for a `float`. Weights near the least `float` (below 1e-300) lose precision.
fn weighted(weights [&]float) -> int:
    total := check_weights(weights)
    return pick_weight(weights, t_float_() * total)

--| Returns `k` elements of `xs` from different places, in a random order. Panics when `xs` has fewer than `k`.
fn sample(xs []%T, k int) -> []T:
    if k < 0 or k > xs.len():
        panic('Cannot take %{k} of %{xs.len()} elements.')
    -- The first `k` steps of a shuffle.
    rest := xs.clone()
    for 0..k |i|:
        j := t_range_(i, rest.len())
        rest[i], rest[j] = rest[j], rest[i]
    return rest[..k].clone()

-- Returns the sum.
-fn check_weights(weights [&]float) -> float:
    total := 0.0
    for weights |i, w|:
        if !(w >= 0.0 and math.is_finite(w)):
            panic('The weight %{w} at the index %{i} is negative or not finite.')
        total += w
    if !(total > 0.0 and math.is_finite(total)):
        panic('The weights must have a finite sum above 0, not %{total}.')
    return total

-- The index of the weight that covers `at`, a place from 0 up to the sum.
-fn pick_weight(weights [&]float, at float) -> int:
    end := 0.0
    last := 0
    for weights |i, w|:
        end += w
        if w > 0.0:
            if at < end:
                return i
            -- `at` can reach the sum by rounding.
            last = i
    return last

--| Seeds the generator of the current thread, so that the values after it are the same in every run. Other
--| threads keep their own generators.
fn seed(n int):
    t_seed_(n)

--| Seeds the generator of the current thread from the system again.
fn seed_os():
    t_seed_os_()

--| A random number generator with a state of its own. `Rng(n)` gives the same values for the same `n`, and `Rng()` is
--| seeded from the system. An `Rng` cannot be copied, so two parts of a program do not draw the same values by
--| accident. Its methods are the functions of the module except `seed_os` and those that use the secure source of the
--| system (`secure_bytes`, `secure_int`, `uuid4`, `token_hex`).
type Rng:
    with NoCopy
    -state [4]int

fn Rng::@init(n int) -> Self:
    rng := Rng{state: [4]int(0)}
    seed_(rng.state[..], n)
    return rng

fn Rng::@init() -> Self:
    rng := Rng{state: [4]int(0)}
    seed_os_(rng.state[..])
    return rng

--| Returns the next 64 random bits.
fn (&&Rng) next() -> r64:
    return next_(self.state[..])

--| Returns an integer of the range, like `random.int`.
fn (&&Rng) int(r Range) -> int:
    check_range(r)
    return range_(self.state[..], r.start, r.end)

--| Returns a float from `0.0` up to, but not including, `1.0`, like `random.float`.
fn (&&Rng) float() -> float:
    return float_(self.state[..])

--| Returns a float from `lo` up to, but not including, `hi`, like `random.uniform`.
fn (&&Rng) uniform(lo float, hi float) -> float:
    check_uniform(lo, hi)
    return uniform_(self.state[..], lo, hi)

--| Returns `true` with the probability `p`, like `random.chance`.
fn (&&Rng) chance(p float) -> bool:
    check_chance(p)
    return float_(self.state[..]) < p

--| Returns a float of the normal distribution, like `random.normal`.
fn (&&Rng) normal(mean float, sd float) -> float:
    check_normal(mean, sd)
    return normal_(self.state[..], mean, sd)

--| Returns an element of `xs`, or `none` when `xs` is empty, like `random.choice`.
fn (&&Rng) choice(xs []%T) -> ?T:
    if xs.len() == 0:
        return none
    return xs[range_(self.state[..], 0, xs.len())]

--| Puts the elements of `xs` in a random order, like `random.shuffle`.
fn (&&Rng) shuffle(xs &&[]%T):
    i := xs.len() - 1
    while i > 0:
        j := range_(self.state[..], 0, i + 1)
        xs[i], xs[j] = xs[j], xs[i]
        i -= 1

--| Returns an index with a chance in proportion to its weight, like `random.weighted`.
fn (&&Rng) weighted(weights [&]float) -> int:
    total := check_weights(weights)
    return pick_weight(weights, float_(self.state[..]) * total)

--| Returns `k` elements of `xs` from different places, like `random.sample`.
fn (&&Rng) sample(xs []%T, k int) -> []T:
    if k < 0 or k > xs.len():
        panic('Cannot take %{k} of %{xs.len()} elements.')
    -- The first `k` steps of a shuffle.
    rest := xs.clone()
    for 0..k |i|:
        j := range_(self.state[..], i, rest.len())
        rest[i], rest[j] = rest[j], rest[i]
    return rest[..k].clone()

--| Seeds the generator again, like `Rng(n)`.
fn (&&Rng) seed(n int):
    seed_(self.state[..], n)

--| Returns `n` secure random bytes, for keys and tokens. They come from the secure source of the system, which does
--| not keep a generator in the process. Panics when the system has no secure source.
fn secure_bytes(n int) -> []byte:
    if n < 0:
        panic('Expected a count of 0 or more, found %{n}.')
    buf := []byte(n, 0)
    if !secure_fill_(buf.span()):
        panic('The system has no secure random source.')
    return buf

--| Returns an integer of the range from the secure source, every value equally likely. Use it for a password, a code
--| or a choice that must not be guessed. An empty range panics.
fn secure_int(r Range) -> int:
    check_range(r)
    n := as[r64] r.end.wrapping_sub(r.start)
    -- The largest multiple of `n` below 2^64 is the limit of an unbiased draw.
    limit := r64(0) - (r64(0) - n) % n
    v := secure_r64()
    while limit != 0 and v >= limit:
        v = secure_r64()
    return r.start.wrapping_add(as[int] (v % n))

-fn secure_r64() -> r64:
    bytes := secure_bytes(8)
    v := r64(0)
    for 0..8 |i|:
        v = (v << 8) || r64(bytes[i])
    return v

--| Returns a random UUID of version 4 (RFC 9562) from the secure source, in its usual form of 36 lower-case
--| characters: `'1b4e28ba-2fa1-41d2-883f-0016d3cca427'`. It is like Python's `uuid.uuid4()` and JavaScript's
--| `crypto.randomUUID()`.
fn uuid4() -> str:
    bytes := secure_bytes(16)
    bytes[6] = (bytes[6] && 0x0f) || 0x40
    bytes[8] = (bytes[8] && 0x3f) || 0x80
    return uuid_text(bytes)

--| Returns a UUID of version 7 (RFC 9562): 48 bits of Unix milliseconds, then a counter and secure random bits, in
--| the form of `uuid4`: `'019b7a2c-3f10-7c4e-9a61-5d0b2e8f4c17'`. They sort by the time they were made, so they
--| suit the keys of a database, whose index grows at its end. The UUIDs of one process increase in the order they are
--| made, also across threads and when the clock goes back: in the same millisecond a 42-bit counter goes up, as in Python 3.14's
--| `uuid.uuid7()`. Like Bun's `randomUUIDv7()` and Rust's `Uuid::now_v7()`.
--| The time in it tells when the UUID was made, so use `uuid4` where that must not be known.
fn uuid7() -> str:
    bytes := []byte(16, 0)
    if !uuid7_fill_(bytes.span()):
        panic('The system has no secure random source.')
    return uuid_text(bytes)

--| The namespaces of RFC 9562 for `uuid5`: names that are domain names (`'example.com'`), URLs, ISO OIDs and X.500
--| distinguished names.
const ns_dns  = '6ba7b810-9dad-11d1-80b4-00c04fd430c8'
const ns_url  = '6ba7b811-9dad-11d1-80b4-00c04fd430c8'
const ns_oid  = '6ba7b812-9dad-11d1-80b4-00c04fd430c8'
const ns_x500 = '6ba7b814-9dad-11d1-80b4-00c04fd430c8'

--| Returns the UUID of version 5 (RFC 9562) of `name` in the namespace `namespace`, a UUID such as `random.ns_dns`:
--| the same UUID for the same two, made from their SHA-1. `random.uuid5(random.ns_dns, 'python.org')` is
--| `'886313e1-3b8a-5372-9b90-0c9aee199e5d'`, as Python's `uuid.uuid5(uuid.NAMESPACE_DNS, 'python.org')`.
--| The namespace comes first, as in Python and Rust (Bun's `randomUUIDv5` takes the name first). It is 36
--| characters with hex digits of either case; another form panics.
fn uuid5(namespace str, name str) -> str:
    ns := uuid_bytes(namespace) ?else panic('Expected a UUID of 36 characters, such as `random.ns_dns`, for the namespace.')
    bytes := []byte(16, 0)
    uuid5_fill_(bytes.span(), ns.span(), name)
    return uuid_text(bytes)

-- See `random.zig`.
#[bind] -fn uuid7_fill_(buf [&]byte) -> bool
#[bind] -fn uuid5_fill_(buf [&]byte, ns [&]byte, name str)

-- The 16 bytes of a UUID as 36 lower-case characters.
-fn uuid_text(bytes []byte) -> str:
    res := ''
    for 0..16 |i|:
        if i == 4 or i == 6 or i == 8 or i == 10:
            res += '-'
        res += bytes[i].fmt(.hex, {pad: '0', width: 2})
    return res

-- The 16 bytes of the UUID `s` of 36 characters, or `none` for another form.
-fn uuid_bytes(s str) -> ?[]byte:
    if s.len() != 36:
        return none
    bytes := []byte(16, 0)
    k := 0
    i := 0
    while i < 36:
        if i == 8 or i == 13 or i == 18 or i == 23:
            if s[i] != '-':
                return none
            i += 1
            continue
        hi := hex_digit(s[i]) ?else return none
        lo := hex_digit(s[i + 1]) ?else return none
        bytes[k] = hi * 16 + lo
        k += 1
        i += 2
    return bytes

-fn hex_digit(b byte) -> ?byte:
    if b >= '0' and b <= '9':
        return b - '0'
    if b >= 'a' and b <= 'f':
        return b - 'a' + 10
    if b >= 'A' and b <= 'F':
        return b - 'A' + 10
    return none

--| Returns `n` secure random bytes as `2 * n` lowercase hex digits: `token_hex(16)` is a 32-digit token.
fn token_hex(n int) -> str:
    bytes := secure_bytes(n)
    res := ''
    for bytes |b|:
        res += b.fmt(.hex, {pad: '0', width: 2})
    return res
