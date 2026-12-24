import time
from collections.abc import Callable


# The same work as closure.cy.
def make_step(k: int) -> Callable[[int], int]:
    return lambda x: x + k


def run(steps: list[Callable[[int], int]]) -> str:
    x = 0
    for _ in range(100000):
        for step in steps:
            x = step(x)
    return str(x)


def main() -> None:
    steps = [make_step(k) for k in range(1, 5)]
    times = []
    for _ in range(10):
        start = time.perf_counter()
        result = run(steps)
        times.append((time.perf_counter() - start) * 1000)

    print(f"time: {times[0]}")
    print(f"best: {min(times)}")
    print(result)


if __name__ == "__main__":
    main()
