import time
from dataclasses import dataclass


@dataclass(slots=True)
class Record:
    name: str
    score: int


# The same work as records.cy. Python code sorts by a key, which it computes once per record.
def make_records() -> list[Record]:
    res = []
    seed = 1
    for _ in range(20000):
        seed = seed * 16807 % 2147483647
        res.append(Record(f"user{seed}", seed % 100))
    return res


def run(records: list[Record]) -> str:
    ordered = sorted(records, key=lambda r: (-r.score, r.name))
    return f"{ordered[0].name} {ordered[10000].name} {ordered[19999].name}"


def main() -> None:
    records = make_records()
    times = []
    for _ in range(10):
        start = time.perf_counter()
        result = run(records)
        times.append((time.perf_counter() - start) * 1000)

    print(f"time: {times[0]}")
    print(f"best: {min(times)}")
    print(result)


if __name__ == "__main__":
    main()
