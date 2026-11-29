-- The sieve of Eratosthenes finds every prime up to n at once. Write down the numbers from 2 to n; take the smallest
-- one that is not crossed out, which is prime, and cross out its multiples; repeat. A multiple of p below p^2 has a
-- smaller prime factor and is crossed out already, so crossing starts at p^2, and the sieve is done once p^2 is past
-- n. 2 is the only even prime, so this sieve keeps a flag for each odd number only, half the memory and work.
-- `next_prime.cy` tests one number at a time by division, for a sequence without an end; with a bound known ahead,
-- the sieve is much faster. `prime_factors.cy` takes a single number apart. The bound comes from an argument:
--   cyber examples/sieve.cy
--   cyber examples/sieve.cy 30
--   cyber examples/sieve.cy 10000000
use math
use os
use time

const DefaultN = 100
-- 50 MB of flags, and room for 6.84 million primes of 8 bytes each (5,761,455 are found): about 110 MB in all, and a
-- few seconds.
const MaxN = 100_000_000
-- Up to this many primes are all printed. Past it, only the last few.
const ShowAll = 100
const ShowLast = 10

-- The primes from 2 to `n`, in order.
fn primes_up_to(n int) -> []int:
    if n < 2:
        return {}
    -- `crossed[i]` stands for the odd number 2i + 1. 1 is not prime.
    crossed := []bool((n + 1) / 2, false)
    crossed[0] = true
    p := 3
    while p * p <= n:
        if !crossed[p / 2]:
            -- The odd multiples p^2, p^2 + 2p, ... are p apart in the flags. The even ones have no flag.
            for (p * p / 2..crossed.len()).step_by(p) |i|:
                crossed[i] = true
        p += 2
    var primes []int = {2}
    -- There are fewer than 1.26 n / ln n primes up to n (Rosser and Schoenfeld), so with room for that many
    -- `primes` never moves its elements on the way.
    primes.ensure_cap(int(1.26 * float(n) / math.ln(float(n))) + 1)
    for crossed |i, c|:
        if !c:
            primes += 2 * i + 1
    return primes

fn grouped(n int) -> str:
    return n.fmt(.dec, {sep=','})

-- The bound in `text`, or `none` after saying what is wrong with it.
fn parse_n(text str) -> ?int:
    n := int.parse(text.trim()) !else:
        eprint('`%{text.trim()}` is not a whole number.')
        return none
    if n < 2 or n > MaxN:
        eprint('Choose n from 2 to %{grouped(MaxN)}.')
        return none
    return n

fn main():
    args := os.args()[1..]
    if args.len() > 1:
        eprint('Give one bound n, such as `sieve.cy 10000000`.')
        os.exit(1)
    n := if (args.len() == 1) parse_n(args[0]) ?else os.exit(1) else DefaultN

    start := time.monotonic()
    primes := primes_up_to(n)
    took := time.monotonic() - start

    count := primes.len()
    noun := if (count == 1) 'prime' else 'primes'
    if count <= ShowAll:
        print('%{grouped(count)} %{noun} up to %{grouped(n)}: %{primes.join(', ')}')
    else:
        last := primes[count - ShowLast..]
        print('%{grouped(count)} primes up to %{grouped(n)}, the last %{ShowLast}: %{last.join(', ')}')
    print('Sieved the odd numbers up to %{grouped(n)} in %{took.round(time.micros(100)).format()}.')
