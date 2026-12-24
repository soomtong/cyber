import re
import time


# The same work as log.cy.
def make_lines() -> list[str]:
    lines = []
    seed = 1
    for i in range(5000):
        seed = seed * 16807 % 2147483647
        status = 404 if seed % 10 == 0 else 200
        lines.append(f'10.0.0.{seed % 250} - - "GET /item/{i} HTTP/1.1" {status} {seed % 9999}')
    return lines


def run(lines: list[str], pattern: re.Pattern[str]) -> str:
    ok = 0
    size = 0
    for line in lines:
        m = pattern.match(line)
        if m is None:
            continue
        if m[3] == "200":
            ok += 1
            size += int(m[4])
    return f"{ok} {size}"


def main() -> None:
    lines = make_lines()
    pattern = re.compile(r'^(\S+) - - "(?:GET|POST) (\S+) [^"]*" (\d+) (\d+)$')
    times = []
    for _ in range(10):
        start = time.perf_counter()
        result = run(lines, pattern)
        times.append((time.perf_counter() - start) * 1000)

    print(f"time: {times[0]}")
    print(f"best: {min(times)}")
    print(result)


if __name__ == "__main__":
    main()
