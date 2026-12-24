import time


# The same work as count.cy.
def make_text() -> str:
    words = []
    seed = 1
    for _ in range(200000):
        seed = seed * 16807 % 2147483647
        words.append(f"word{seed % 5000}")
    return " ".join(words)


def run(text: str) -> str:
    counts: dict[str, int] = {}
    for word in text.split(" "):
        counts[word] = counts.get(word, 0) + 1
    by_count: dict[int, int] = {}
    for n in counts.values():
        by_count[n] = by_count.get(n, 0) + 1
    total = 0
    for n, words_with_n in by_count.items():
        total += n * words_with_n
    return f"{len(counts)} {len(by_count)} {total}"


def main() -> None:
    text = make_text()

    times = []
    for _ in range(10):
        start = time.perf_counter()
        result = run(text)
        times.append((time.perf_counter() - start) * 1000)

    print(f"time: {times[0]}")
    print(f"best: {min(times)}")
    print(result)


if __name__ == "__main__":
    main()
