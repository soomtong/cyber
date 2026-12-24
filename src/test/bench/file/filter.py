import os
import tempfile
import time


# The same work as filter.cy, which reads the whole file at once. Python code goes through a file line by line.
def run(src: str, dst: str) -> str:
    kept = []
    with open(src) as f:
        for line in f:
            if "error" in line:
                kept.append(line.rstrip("\n"))
    with open(dst, "w") as f:
        f.write("\n".join(kept))
    with open(dst) as f:
        return f"{len(kept)} {len(f.read())}"


def main() -> None:
    with tempfile.TemporaryDirectory() as tmp:
        src = os.path.join(tmp, "in.log")
        dst = os.path.join(tmp, "out.log")
        with open(src, "w") as f:
            for i in range(50000):
                f.write(f"{i} error: disk is full\n" if i % 7 == 0 else f"{i} info: request done\n")
        times = []
        for _ in range(10):
            start = time.perf_counter()
            result = run(src, dst)
            times.append((time.perf_counter() - start) * 1000)

    print(f"time: {times[0]}")
    print(f"best: {min(times)}")
    print(result)


if __name__ == "__main__":
    main()
