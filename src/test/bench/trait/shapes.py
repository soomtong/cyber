import time


# The same work as shapes.cy.
class Square:
    __slots__ = ("side",)

    def __init__(self, side: float) -> None:
        self.side = side

    def area(self) -> float:
        return self.side * self.side


class Rect:
    __slots__ = ("w", "h")

    def __init__(self, w: float, h: float) -> None:
        self.w = w
        self.h = h

    def area(self) -> float:
        return self.w * self.h


class Circle:
    __slots__ = ("r",)

    def __init__(self, r: float) -> None:
        self.r = r

    def area(self) -> float:
        return 3.0 * self.r * self.r


def make_shapes() -> list[Square | Rect | Circle]:
    shapes: list[Square | Rect | Circle] = []
    for i in range(1000):
        n = float(i % 10)
        if i % 3 == 0:
            shapes.append(Square(n))
        elif i % 3 == 1:
            shapes.append(Rect(n, 2.0))
        else:
            shapes.append(Circle(n))
    return shapes


def run(shapes: list[Square | Rect | Circle]) -> str:
    total = 0.0
    for _ in range(300):
        for shape in shapes:
            total += shape.area()
    return f"{total:.1f}"


def main() -> None:
    shapes = make_shapes()

    times = []
    for _ in range(10):
        start = time.perf_counter()
        result = run(shapes)
        times.append((time.perf_counter() - start) * 1000)

    print(f"time: {times[0]}")
    print(f"best: {min(times)}")
    print(result)


if __name__ == "__main__":
    main()
