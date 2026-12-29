# HTTP server concurrency bench

Compares three ways to run the handlers of an HTTP/1.1 server. The servers share `common.cy`, which reads the requests and holds the handlers. They differ only in where a connection and its handler run.

| File | Connection | Handler | In the plan |
| --- | --- | --- | --- |
| `fiber.cy` | a fiber | in the fiber, all on one thread | model A, `serve` |
| `thread.cy` | a thread (`spawn`) | on that thread | model B, not taken |
| `fiber_spawn.cy` | a fiber | a thread for each request | model C, `serve_parallel` |

The plan is `docs/specs/2026-12-28-networking-plan.md`. These are not servers to use: they read no request bodies and have no time limits.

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
- The parser is minimal. `http_server` will do more for each request, which makes the differences on the `fast` load smaller.
- 400 idle connections are more than the workers of the pool, which are 256 more than the CPUs. That is why `thread` stops answering. With fewer connections than workers it answers.
- On the `cpu` load, `thread` can compute for all its connections at once, while `fiber_spawn` queues the requests past the number of CPUs. So their p99 differs with the same rate.
- `ab` speaks HTTP/1.0 with keep-alive. Connections that open and close are not measured.
- There is no server in another language. One that is added must read the headers into a map and give the same answers.

## Results

2026-12-28, macOS, 10 CPUs, Cyber 0.5.17 (`c0cb2c3f`):

Load average 2.2 at the start, 10 CPUs, 5 runs. Median (fastest to slowest run).

| Load | Model | Requests/s | p50 ms | p99 ms | Server CPU us/request |
| --- | --- | --- | --- | --- | --- |
| fast | `fiber` | 91,156 (96,366 to 85,492) | 0.32 | 1.10 | 9.7 (9.4 to 10.7) |
| fast | `fiber_spawn` | 49,960 (50,461 to 49,166) | 0.61 | 1.15 | 25.3 (24.2 to 25.4) |
| fast | `thread` | 81,307* (82,726 to 79,682) | 0.36 | 1.48 | 22.8 (22.5 to 23.6) |
| cpu | `fiber` | 641 (642 to 638) | 49.73 | 51.41 | 1553.1 (1552.4 to 1565.5) |
| cpu | `fiber_spawn` | 5,182 (5,236 to 4,369) | 5.27 | 45.69 | 1796.6 (1783.6 to 1813.5) |
| cpu | `thread` | 5,294 (5,356 to 4,988) | 4.99 | 25.45 | 1749.6 (1743.6 to 1751.3) |
| wait | `fiber` | 4,931 (5,123 to 4,898) | 12.08 | 16.11 | 32.7 (18.6 to 38.1) |
| wait | `fiber_spawn` | 4,503 (4,813 to 4,436) | 13.11 | 19.59 | 82.8 (60.5 to 87.8) |
| wait | `thread` | 4,651 (4,697 to 4,487) | 12.93 | 17.81 | 70.0 (60.7 to 81.2) |

`*`: `ab` used over 85% of a core, so the rate may be its limit. Compare the CPU.

| Model | A request alone, ms | Beside 400 idle connections, ms |
| --- | --- | --- |
| `fiber` | 0.22 | 0.45 |
| `fiber_spawn` | 0.28 | 0.90 |
| `thread` | 0.27 | none within 1000 (5 of 5 runs) |
