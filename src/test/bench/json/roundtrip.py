import json
import time


# The same work as roundtrip.cy. The separators leave out the spaces, as Cyber and JavaScript do.
def make_text() -> str:
    items = []
    for i in range(5000):
        active = "true" if i % 3 == 0 else "false"
        items.append(f'{{"id":{i},"name":"item {i}","active":{active},"price":{i}.5,"tags":["a","b"]}}')
    return "[" + ",".join(items) + "]"


def run(text: str) -> str:
    doc = json.loads(text)
    total = 0
    for item in doc:
        if item["active"]:
            total += item["id"]
    return f"{total} {len(json.dumps(doc, separators=(',', ':')))}"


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
