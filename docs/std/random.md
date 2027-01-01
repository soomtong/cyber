# random

Random numbers, picks and shuffles, with a seed when a run must repeat. For keys, tokens and passwords use only the
`secure_*` functions, `token_hex` and `uuid4`.

```cy
use random
use test

die := random.int(1..=6)
test.assert(die >= 1 and die <= 6)

xs := []int{1, 2, 3, 4}
random.shuffle(&&xs)
test.eq(4, xs.len())

test.eq(32, random.token_hex(16).len())
```

## API

| Name | What it does |
| --- | --- |
| `int(r)` | An integer of a range: `int(0..n)`, `int(1..=6)`. |
| `float()`, `uniform(lo, hi)` | A float in `[0, 1)`, or in `[lo, hi)`. |
| `chance(p)`, `normal(mean, sd)` | `true` with probability `p`; a normal distribution. |
| `choice(xs)`, `shuffle(&&xs)` | One element or `none`; reorders in place. |
| `sample(xs, k)`, `weighted(weights)` | `k` elements of different places; an index with a chance in proportion to its weight. |
| `seed(n)`, `seed_os()` | Makes the sequence of this thread repeat, or random again. |
| `Rng(n)`, `Rng()` | A generator of its own, with the methods above. |
| `secure_bytes(n)`, `secure_int(r)` | From the secure source of the system. |
| `token_hex(n)`, `uuid4()` | `2 * n` hex digits; a random UUID. |
| `uuid7()`, `uuid5(ns, name)` | A UUID that sorts by time; the same UUID for a namespace (`ns_dns`, `ns_url`) and a name. |

`cyber doc --api random` prints every signature. The manual section is [Random numbers](../docs.md#random-numbers).

## Gotchas

The default generator and `Rng` are not secure: their next values can be found from the values they gave. A seeded
value is fully predictable. Use the secure functions for anything that must not be guessed.

`int` takes a range, not two numbers, and `..` excludes the end. An empty range panics with 'The range 5..5 is
empty.', so check a length before `int(0..len)`. `choice` returns `none` for an empty list instead.

```cy
use random
use test

test.eq(1, random.int(1..2))
test.eq(-1, random.choice([]int{}) ?else -1)
```

`shuffle` changes the list and returns nothing. Pass it as `&&xs`; `random.shuffle(xs)` is a compile error. To
leave the list as it is, take `sample(xs, xs.len())`. `sample` panics when `k` is more than the length.

`weighted` gives an index, not an element: `names[random.weighted(weights)]`. It adds up the weights in each call
and panics when the sum is 0 or not finite.

```cy
use random
use test

xs := []int{1, 2, 3, 4, 5}
copy := xs.clone()
random.shuffle(&&copy)
picked := copy[0..2].clone()
test.eq(2, picked.len())
test.eq(1, xs[0])
```

`seed(n)` seeds only the current thread. A spawned thread is seeded from the system and does not repeat. Give each
thread an `Rng` made from a seed.

An `Rng` cannot be copied. `r2 := rng` moves it, and a later use of `rng` is a compile error. Pass it to a function
as `&&rng`, so that both draw from one sequence.

```cy
use random
use test

fn roll(rng &&random.Rng) -> int:
    return rng.int(1..=6)

a := random.Rng(42)
b := random.Rng(42)
test.eq(a.int(0..100), b.int(0..100))
test.eq(roll(&&a), roll(&&b))
```

The same seed gives the same values in every version and on every system, so seeded output can be asserted in tests.

## Real programs

- [examples/coin_flip.cy](../../examples/coin_flip.cy): `chance` for a fair coin.
- [examples/ciphers.cy](../../examples/ciphers.cy): a one-time pad from `secure_bytes`.
- [examples/sorting.cy](../../examples/sorting.cy): a seeded `Rng` passed to functions.
- [examples/closest_pair.cy](../../examples/closest_pair.cy): random points from a seed of the command line.
- [examples/log_stats.cy](../../examples/log_stats.cy): a made-up log with `choice`, `chance` and `uniform`.

From [examples/sorting.cy](../../examples/sorting.cy):
```cy
fn random_numbers(rng &&random.Rng, count int, max int) -> []int:
    var xs []int = {}
    for 0..count:
        xs += rng.int(1..=max)
    return xs
```

## See also

[retry](retry.md) has `jitter` for waits, and [hash](hash.md) for digests of data.
