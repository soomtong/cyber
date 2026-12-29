# retry

Calls a function again after a wait, until it succeeds or a policy gives up. Use it around requests, connects and
other calls that fail for a while. To repeat work that succeeds, such as a periodic check, use `retry.repeat`.

```cy
use retry
use test
use time

tries := ^0
policy := retry.exponential(time.millis(1)).cap(time.millis(10)).jitter(0.2).times(5)
text := retry.run(policy, |_|):
    tries.* += 1
    if tries.* < 3:
        return error.NotReady
    return 'ready'
test.eq('ready', text!)
test.eq(3, tries.*)
```

## API

| Name | What it does |
| --- | --- |
| `spaced(d)` | A policy that waits `d` after the end of each try. |
| `exponential(base)`, `exponential(base, factor)` | Waits `base`, then `factor` times the last wait (2.0 by default). |
| `fixed(d)` | Tries start every `d`, counted from the first one. |
| `p.times(n)`, `p.up_to(d)` | A copy that gives up after `n` retries, or starts no retry later than `d`. |
| `p.cap(d)`, `p.jitter(f)` | A copy with no wait over `d`, or with each wait up to the fraction `f` off at random. |
| `run(policy, op)` | Calls `op` until it succeeds. Returns its value, or the last error. |
| `run_if(policy, op, when)` | Like `run`, but retries only the errors for which `when` returns `true`. |
| `repeat(policy, op)` | Calls `op` again while it succeeds. Returns the first error. |
| `p.start()` | A `Backoff` for a loop of your own: `next()`, `retries()`, `elapsed()`. |

`cyber doc --api retry` prints every signature.

## Gotchas

A policy without `times` or `up_to` never gives up.

`times(n)` counts retries, not calls. `op` runs up to `n + 1` times.

```cy
use retry
use test
use time

calls := ^0
retry.repeat(retry.spaced(time.millis(1)).times(2), |_|)!:
    calls.* += 1
test.eq(3, calls.*)
```

A policy is a value. `cap`, `times` and the others return a changed copy, so a call whose result is dropped does
nothing.

```cy
use retry
use test
use time

policy := retry.exponential(time.millis(100))
_ = policy.cap(time.millis(150))
test.eq(time.millis(400), policy.delay(3))
test.eq(time.millis(150), policy.cap(time.millis(150)).delay(3))
```

`up_to` does not stop a try that is running. Give each try a timeout of its own, such as
`http.get(url, {timeout: time.seconds(3)})`, or run the retries in a `scope` with a deadline.

A lambda keeps copies of the locals that it uses. To count tries or to pass a result out, share a counter with `^T`,
as above.

An HTTP status such as 503 is not an error of `http.get`, so `run` does not retry it. Turn it into an error inside
the function:

```cy
use http
use retry
use time

fn fetch(url str) -> !str:
    text := retry.run(retry.spaced(time.millis(200)).times(3), |_|):
        res := http.get(url)!
        if res.status >= 500:
            return error.ServerError
        return res.text()!
    return text!
```

A negative duration, `times(-1)`, a `jitter` outside `0.0` to `1.0` and `delay(0)` panic.

## Real programs

No program in [examples](../../examples) uses `retry` yet.

## See also

[Retrying and repeating](../docs.md#retrying-and-repeating) in the manual, [time](time.md) and
[http](http.md).
