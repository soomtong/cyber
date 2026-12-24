import time


# The same work as collatz.cy.
def run() -> str:
    longest = 0
    longest_start = 0
    total = 0
    for start in range(1, 30000):
        n = start
        steps = 0
        while n != 1:
            if n % 2 == 0:
                n = n // 2
            else:
                n = n * 3 + 1
            steps += 1
        total += steps
        if steps > longest:
            longest = steps
            longest_start = start
    return f"{longest_start} {longest} {total}"


def main() -> None:
    times = []
    for _ in range(10):
        start = time.perf_counter()
        result = run()
        times.append((time.perf_counter() - start) * 1000)

    print(f"time: {times[0]}")
    print(f"best: {min(times)}")
    print(result)


if __name__ == "__main__":
    main()
