use math
use random
use time

--| Retry and repeat policies: how long to wait before the next try, and when to give up.
--| A `Policy` is a value. `spaced`, `exponential` and `fixed` make one, and `times`, `up_to`, `cap` and `jitter`
--| return a copy with a limit or a change. `run` calls a function until it succeeds, and `repeat` calls it
--| again while it succeeds:
--| ```cy
--| use http
--| use retry
--| use time
--|
--| policy := retry.exponential(time.millis(100))  -- 100 ms, 200 ms, 400 ms, ...
--|     .cap(time.seconds(5))                      -- no wait longer than 5 s
--|     .jitter(0.2)                               -- each wait 20% shorter or longer at random
--|     .times(5)                                  -- at most 5 retries after the first try
--|
--| res := retry.run(policy, |_| http.get(url, {timeout: time.seconds(3)}))!
--|
--| retry.repeat(retry.spaced(time.minutes(1)), |_|)!:
--|     check_sites()!
--| ```
--| The result keeps the error set of the function: `retry.run(policy, |_| http.get(url))` is an
--| `http.Error!http.Response`.
--| The waits use `time.sleep`. Inside a fiber they suspend only that fiber, so the retries of several fibers of a
--| `scope` wait together. A fiber that is cancelled while it waits ends there.

--| How long to wait before each retry, and when to stop. Make one with `spaced`, `exponential` or `fixed`.
--| Without `times` or `up_to`, a policy does not stop.
type Policy:
    -first     time.Duration
    -- The wait grows by this factor after each retry: 1 for `spaced` and `fixed`.
    -factor    float = 1.0
    -- The wait is measured from the start of the last try (`fixed`) instead of its end.
    -from_start bool = false
    -longest   ?time.Duration = none
    -spread    float = 0.0
    -retries   ?int = none
    -limit     ?time.Duration = none

--| Returns a policy that waits `d` before every retry, measured from the end of the last try.
fn spaced(d time.Duration) -> Policy:
    if d.is_negative():
        panic('Expected a wait of 0 or more, found %{d}.')
    return {first: d}

--| Returns a policy that waits `base` before the first retry, and twice the last wait before each next one.
--| `exponential(time.millis(100))` waits 100 ms, then 200 ms, then 400 ms, and so on. Use `cap` to bound the wait.
fn exponential(base time.Duration) -> Policy:
    return exponential(base, 2.0)

--| Returns a policy that waits `base` before the first retry, and `factor` times the last wait before each next one.
--| A `factor` that is below `1.0` or not finite panics. A wait that grows past about 95 years stays there.
fn exponential(base time.Duration, factor float) -> Policy:
    if base.is_negative():
        panic('Expected a wait of 0 or more, found %{base}.')
    if !(factor >= 1.0) or !math.is_finite(factor):
        panic('Expected a finite factor of 1.0 or more, found %{factor}.')
    return {first: base, factor: factor}

--| Returns a policy whose tries start every `d`, counted from the first try. A try that takes 300 ms of a 1 s period
--| is followed by a wait of 700 ms.
--| A try that takes longer than `d` is followed by the next one at once. The starts that it missed are skipped, and
--| the try after that starts on the next multiple of `d` again, like Go's `time.Ticker`. `d` of 0 panics.
fn fixed(d time.Duration) -> Policy:
    if d.is_negative() or d == time.nanos(0):
        panic('Expected a period of more than 0, found %{d}.')
    return {first: d, from_start: true}

--| Returns a copy with at most `n` retries after the first try. `times(0)` does not retry.
fn (&Policy) times(n int) -> Policy:
    if n < 0:
        panic('Expected a number of retries of 0 or more, found %{n}.')
    p := self.*
    p.retries = n
    return p

--| Returns a copy with no retry that would start later than `d` after the first try.
fn (&Policy) up_to(d time.Duration) -> Policy:
    if d.is_negative():
        panic('Expected a limit of 0 or more, found %{d}.')
    p := self.*
    p.limit = d
    return p

--| Returns a copy with no wait longer than `d` before jitter. The wait of `exponential` grows up to `d` and stays
--| there.
fn (&Policy) cap(d time.Duration) -> Policy:
    if d.is_negative():
        panic('Expected a cap of 0 or more, found %{d}.')
    p := self.*
    p.longest = d
    return p

--| Returns a copy that makes each wait shorter or longer at random by up to the fraction `f`, `0.0` to `1.0`.
--| `jitter(0.2)` waits 80% to 120% of the wait. For `fixed`, `f` is a fraction of the period. Clients that fail
--| together then do not retry together.
--| The random numbers come from the thread's generator (`random.seed`).
fn (&Policy) jitter(f float) -> Policy:
    if !(f >= 0.0 and f <= 1.0):
        panic('Expected a jitter from 0.0 to 1.0, found %{f}.')
    p := self.*
    p.spread = f
    return p

--| Returns the wait before retry `n` (1 for the first retry), with `cap` and without jitter.
fn (&Policy) delay(n int) -> time.Duration:
    if n < 1:
        panic('Expected a retry of 1 or more, found %{n}.')
    var d time.Duration = self.first
    if self.factor > 1.0 and n > 1:
        d = dur_ns(wait_ns(self.first) * math.pow(self.factor, float(n - 1)))
    if self.longest |longest|:
        if d > longest:
            return longest
    return d

--| Returns a `Backoff` that counts the retries of this policy from now. Its `next` gives each wait.
fn (&Policy) start() -> Backoff:
    now := time.monotonic()
    return {policy: self.*, started: now, last_start: now}

--| The retries of a `Policy`, counted from the call of `start`. Each `next` gives the wait before the next try, or
--| `none` when the policy gives up. `next` counts on the caller to wait that long before the next try. Use it in a
--| loop of your own, as `run` does:
--| ```cy
--| b := policy.start()
--| while:
--|     res := fetch() !else |err|:
--|         wait := b.next() ?else return err
--|         print('retry %{b.retries()} in %{wait}')
--|         time.sleep(wait)
--|         continue
--|     return res
--| ```
type Backoff:
    -policy     Policy
    -count      int = 0
    -started    time.Duration
    -- The planned start of the last try. With `fixed`, it is on the beat. The first try starts at `start`.
    -last_start time.Duration

--| Returns the wait before the next try, or `none` when the policy gives up. The policy gives up after `times`
--| retries, or when the try would start later than `up_to` after `start`.
fn (&&Backoff) next() -> ?time.Duration:
    if self.policy.retries |n|:
        if self.count >= n:
            return none
    now := time.monotonic()
    d := self.policy.delay(self.count + 1)
    var wait time.Duration = d
    var beat time.Duration = now
    if self.policy.from_start:
        beat = self.last_start + d
        if beat > now:
            wait = beat - now
        else:
            -- The try took longer than the period. The next try starts now. The last beat that has passed is kept, so
            -- the try after the next one is on the beat again.
            missed := math.floor(wait_ns(now - beat) / wait_ns(d))
            beat = beat + d * int(missed)
            wait = time.nanos(0)
    if self.policy.spread > 0.0 and d > time.nanos(0):
        -- Move the start sooner or later by up to `spread` of `d`. A start that would be before now becomes now.
        shift := wait_ns(d) * random.uniform(-self.policy.spread, self.policy.spread)
        wait = dur_ns(wait_ns(wait) + shift)
    if self.policy.limit |limit|:
        if (now + wait) - self.started > limit:
            return none
    self.count += 1
    self.last_start = if (self.policy.from_start) beat else now + wait
    return wait

--| Returns the number of waits that `next` gave.
fn (&Backoff) retries() -> int:
    return self.count

--| Returns the time since `start`.
fn (&Backoff) elapsed() -> time.Duration:
    return time.monotonic() - self.started

--| Calls `op` until it succeeds and returns its value. After an error, it waits as `policy` says and tries again.
--| When the policy gives up, it returns the last error. The result has the error set of `op`.
--| ```cy
--| conn := retry.run(retry.spaced(time.millis(200)).times(10), |_| net.connect(host, port))!
--| ```
fn run(policy Policy, op &OpaqueFunc[fn() -> %E!%T]) -> E!T:
    b := policy.start()
    while:
        res := op() !else |err|:
            wait := b.next() ?else return err
            time.sleep(wait)
            continue
        return res

--| Calls `op` like `run`, but tries again only after an error for which `when` returns `true`. Another error is
--| returned at once. `when` takes an error of the set of `op`, so a name that `op` does not return is a compile error.
--| ```cy
--| res := retry.run_if(policy, |_| http.get(url), |err| err == .TimedOut)!
--| ```
fn run_if(policy Policy, op &OpaqueFunc[fn() -> %E!%T], when &OpaqueFunc[fn(E) -> bool]) -> E!T:
    b := policy.start()
    while:
        res := op() !else |err|:
            if !when(err):
                return err
            wait := b.next() ?else return err
            time.sleep(wait)
            continue
        return res

--| Calls `op`, and calls it again after each wait of `policy` while it succeeds. Returns the first error, or nothing
--| when the policy stops. `times(n)` calls `op` `n + 1` times. The result has the error set of `op`.
--| ```cy
--| retry.repeat(retry.fixed(time.minutes(5)).up_to(time.hours(1)), |_|)!:
--|     print(check(url)!)
--| ```
fn repeat(policy Policy, op &OpaqueFunc[fn() -> %E!void]) -> E!void:
    b := policy.start()
    while:
        op()!
        wait := b.next() ?else return
        time.sleep(wait)

-- The longest wait: about 95 years. A wait that grows past it stays there instead of passing the range of `int`.
-const MaxWaitNs = 3.0e18

-fn wait_ns(d time.Duration) -> float:
    return float(d.secs()) * 1.0e9 + float(d.subsec_nanos())

-fn dur_ns(ns float) -> time.Duration:
    if !(ns > 0.0):
        return time.nanos(0)
    if ns >= MaxWaitNs:
        return time.nanos(int(MaxWaitNs))
    return time.nanos(int(math.round(ns)))
