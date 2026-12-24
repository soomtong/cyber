import time


# The same work as build.cy.
def run() -> str:
    parts = []
    for i in range(50000):
        parts.append(f"item {i} of {i % 7}")
    joined = ", ".join(parts)
    return f"{len(joined)} {joined.count('7')}"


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
