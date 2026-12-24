import time
from dataclasses import dataclass


# The same work as particles.cy.
@dataclass(slots=True)
class Particle:
    x: float
    y: float
    vx: float
    vy: float


def make_particles() -> list[Particle]:
    return [Particle(i * 0.1, 100.0 - i * 0.1, i * 0.003 - 1.5, 1.5 - i * 0.003) for i in range(1000)]


def step(particles: list[Particle]) -> None:
    for p in particles:
        p.x += p.vx
        p.y += p.vy
        if p.x < 0 or p.x > 100:
            p.vx = -p.vx
        if p.y < 0 or p.y > 100:
            p.vy = -p.vy


def run() -> str:
    particles = make_particles()
    for _ in range(200):
        step(particles)
    total = 0.0
    for p in particles:
        total += p.x * p.y
    return f"{total:.3f}"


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
