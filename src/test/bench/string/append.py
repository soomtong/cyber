import time


# The same work as append.cy.
def run() -> str:
    text = ""
    for i in range(50000):
        text += "x"
        if i % 80 == 79:
            text += "\n"
    return f"{len(text)} {text.count('\n')}"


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
