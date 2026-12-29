# HTTP server concurrency bench

Compares three ways to run the handlers of an HTTP/1.1 server. The first three servers share `common.cy`, which reads the requests and holds the handlers. They differ only in where a connection and its handler run.

| File | Connection | Handler | In the plan |
| --- | --- | --- | --- |
| `fiber.cy` | a fiber | in the fiber, all on one thread | model A, `serve` |
| `thread.cy` | a thread (`spawn`) | on that thread | model B, not taken |
| `fiber_spawn.cy` | a fiber | a thread for each request | model C, `serve_parallel` |
| `serve.cy` | a fiber | in the fiber | `http_server.serve` itself, which is model A with limits and checks |
| `serve_parallel.cy` | a fiber | a thread for each request | `http_server.serve_parallel` itself, which is model C |

The plan is `docs/specs/2026-12-28-networking-plan.md`. The three models are not servers to use: they read no request bodies and have no time limits.

## Running

`run.py` needs a ReleaseSafe build, `ab` and a quiet machine. Five runs take under a minute. `task verify` leaves a Debug build behind, which `run.py` refuses, so build again after it:
```sh
task build:release
python3 src/test/bench/http_server/run.py -runs=5
```
`-only=fiber,thread` picks models, `-cyber=path` another build, and `-tsv=path` writes every sample. A server also runs alone and prints its port: `zig-out/bin/cyber src/test/bench/http_server/fiber.cy`.

## Loads

| Load | Handler | Shows |
| --- | --- | --- |
| `fast` | answers at once | the cost of the server and of the handover to a thread |
| `cpu` | computes for about a millisecond | the use of more than one core |
| `wait` | sleeps for 10 ms | waiting for a database or another service |
| idle | answers at once, beside 400 open connections | what a connection without a request costs |

## What keeps it fair

- Each sample has a server process of its own, and only one server runs at a time.
- Each round starts with another model, so a machine that slows down does not always hit the same one.
- The models must give the same answers before the rounds start, and the run stops when a request fails.
- The table has the median with the fastest and the slowest run. A difference inside that range says nothing.
- `ab` has one thread, so on the `fast` load it can be the limit. `*` marks a rate where it used over 85% of a core. The CPU time of the server for each request depends less on `ab`, so compare that. It still depends on how many sockets are ready at once. The CPU of an idle start is taken off.

## What it does not tell

- Client and server share the machine, over loopback. The numbers compare the models, and are not what a service gets.
- The parser of the three models is minimal. `http_server` does more for each request, as the row of `serve` shows, which makes the differences on the `fast` load smaller.
- 400 idle connections are more than the workers of the pool, which are 256 more than the CPUs. That is why `thread` stops answering. With fewer connections than workers it answers.
- On the `cpu` load, `thread` can compute for all its connections at once, while `fiber_spawn` queues the requests past the number of CPUs. So their p99 differs with the same rate.
- `ab` speaks HTTP/1.0 with keep-alive. Connections that open and close are not measured.
- There is no server in another language. One that is added must read the headers into a map and give the same answers.

## Results

2026-12-29, macOS, 10 CPUs, Cyber after 0.5.17 with `http_server`:

Load average 1.5 at the start, 10 CPUs, 5 runs. Median (fastest to slowest run).

| Load | Model | Requests/s | p50 ms | p99 ms | Server CPU us/request |
| --- | --- | --- | --- | --- | --- |
| fast | `fiber` | 96,228 (98,723 to 91,979) | 0.30 | 1.20 | 8.8 (8.2 to 10.2) |
| fast | `fiber_spawn` | 49,165 (50,319 to 48,452) | 0.62 | 1.11 | 25.5 (24.9 to 25.7) |
| fast | `serve` | 43,330 (43,618 to 41,083) | 0.71 | 1.06 | 21.4 (20.9 to 23.0) |
| fast | `serve_parallel` | 25,109 (25,204 to 24,905) | 1.28 | 1.55 | 42.1 (42.0 to 42.4) |
| cpu | `fiber` | 643 (643 to 642) | 49.72 | 51.34 | 1548.1 (1544.9 to 1556.0) |
| cpu | `fiber_spawn` | 5,255 (5,302 to 5,186) | 4.78 | 33.30 | 1790.0 (1782.1 to 1808.6) |
| cpu | `serve` | 632 (632 to 631) | 50.58 | 52.34 | 1560.2 (1556.9 to 1565.4) |
| cpu | `serve_parallel` | 4,975 (5,022 to 4,830) | 5.31 | 25.36 | 1890.7 (1861.2 to 1923.9) |
| wait | `fiber` | 4,571 (4,744 to 4,438) | 12.93 | 17.68 | 44.7 (37.2 to 51.0) |
| wait | `fiber_spawn` | 3,919 (4,181 to 3,865) | 15.55 | 21.91 | 92.6 (90.5 to 101.1) |
| wait | `serve` | 4,637 (4,655 to 4,354) | 13.04 | 16.81 | 60.5 (54.4 to 65.2) |
| wait | `serve_parallel` | 4,029 (4,081 to 3,844) | 15.48 | 19.99 | 129.2 (121.6 to 132.9) |

`*`: `ab` used over 85% of a core, so the rate may be its limit. Compare the CPU.

| Model | A request alone, ms | Beside 400 idle connections, ms |
| --- | --- | --- |
| `fiber` | 0.37 | 0.86 |
| `fiber_spawn` | 0.35 | 1.35 |
| `serve` | 0.30 | 1.08 |
| `serve_parallel` | 0.32 | 1.65 |

`thread` was left out of this run. In the run before it, `thread` did 79,970 requests/s on `fast`, 5,409 on `cpu` and 3,817 on `wait`, and answered none beside 400 idle connections.

On the `fast` load `serve` takes about 13 us more CPU for each request than `fiber`, and `serve_parallel` about 17 us more than `fiber_spawn`. That pays for the checks of the head, the time limits and the full response head, and in `serve_parallel` also for the copies of the full request and response. On the `cpu` load `serve_parallel` is about 8 times as fast as `serve`. On the `wait` load the two are close.
