# HTTP server concurrency bench

Compares three ways to run the handlers of an HTTP/1.1 server. The first three servers share `common.cy`, which reads the requests and holds the handlers. They differ only in where a connection and its handler run.

| File | Connection | Handler | In the plan |
| --- | --- | --- | --- |
| `fiber.cy` | a fiber | in the fiber, all on one thread | model A, `serve` |
| `thread.cy` | a thread (`spawn`) | on that thread | model B, not taken |
| `fiber_spawn.cy` | a fiber | a thread for each request | model C, `serve_parallel` |
| `serve.cy` | a fiber | in the fiber | `http_server.serve` itself, which is model A with limits and checks |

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

2026-12-29, macOS, 10 CPUs, Cyber after 0.5.17 with the first `http_server`. The load average was not that of an idle machine, so compare the rows with each other:

Load average 4.0 at the start, 10 CPUs, 5 runs. Median (fastest to slowest run).

| Load | Model | Requests/s | p50 ms | p99 ms | Server CPU us/request |
| --- | --- | --- | --- | --- | --- |
| fast | `fiber` | 95,359 (96,156 to 91,853) | 0.31 | 1.11 | 9.1 (8.6 to 9.5) |
| fast | `fiber_spawn` | 49,219 (49,375 to 48,619) | 0.62 | 1.11 | 25.5 (25.3 to 26.2) |
| fast | `thread` | 79,970* (85,444 to 79,384) | 0.37 | 1.19 | 23.1 (22.8 to 23.5) |
| fast | `serve` | 40,259 (42,195 to 39,351) | 0.78 | 1.10 | 23.4 (22.0 to 23.8) |
| cpu | `fiber` | 642 (643 to 642) | 49.74 | 51.34 | 1546.8 (1545.6 to 1556.1) |
| cpu | `fiber_spawn` | 5,330 (5,343 to 5,260) | 4.89 | 35.01 | 1799.7 (1787.3 to 1810.1) |
| cpu | `thread` | 5,409 (5,423 to 5,356) | 4.78 | 16.67 | 1751.5 (1746.4 to 1757.7) |
| cpu | `serve` | 632 (633 to 631) | 50.50 | 52.66 | 1560.8 (1557.9 to 1564.9) |
| wait | `fiber` | 4,540 (4,727 to 4,499) | 12.87 | 20.19 | 42.9 (38.3 to 47.4) |
| wait | `fiber_spawn` | 3,955 (4,205 to 3,835) | 15.46 | 22.90 | 95.1 (91.7 to 110.4) |
| wait | `thread` | 3,817 (4,039 to 3,750) | 15.75 | 32.34 | 87.1 (77.7 to 88.1) |
| wait | `serve` | 4,565 (4,741 to 4,290) | 13.23 | 16.83 | 61.5 (60.4 to 66.2) |

`*`: `ab` used over 85% of a core, so the rate may be its limit. Compare the CPU.

| Model | A request alone, ms | Beside 400 idle connections, ms |
| --- | --- | --- |
| `fiber` | 0.37 | 1.14 |
| `fiber_spawn` | 0.40 | 1.59 |
| `thread` | 0.33 | none within 1000 (5 of 5 runs) |
| `serve` | 0.29 | 1.52 |

On the `fast` load `serve` takes about 14 us more CPU for each request than `fiber`. That pays for the checks of the head, the time limits and the full response head. On the loads where the handler does something, the two are alike.
