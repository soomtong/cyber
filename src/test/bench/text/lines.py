import time


# The same work as lines.cy.
def make_log() -> str:
    lines = []
    seed = 1
    for _ in range(20000):
        seed = seed * 16807 % 2147483647
        status = 404 if seed % 10 == 0 else 200
        lines.append(f"GET /item/{seed % 500} {status} {seed % 100000}")
    return "\n".join(lines)


def run(log: str) -> str:
    ok = 0
    failed = 0
    size = 0
    for line in log.split("\n"):
        fields = line.split(" ")
        if int(fields[2]) == 200:
            ok += 1
            size += int(fields[3])
        else:
            failed += 1
    return f"{ok} {failed} {size}"


def main() -> None:
    log = make_log()

    times = []
    for _ in range(10):
        start = time.perf_counter()
        result = run(log)
        times.append((time.perf_counter() - start) * 1000)

    print(f"time: {times[0]}")
    print(f"best: {min(times)}")
    print(result)


if __name__ == "__main__":
    main()
