import time


def run() -> str:
    arr: list[int] = []
    for i in range(1_000_000):
        arr.append(i)
    total = 0
    for i in arr:
        total += i
    return str(total)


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
