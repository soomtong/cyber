import math
import time
from dataclasses import dataclass

DAYS_PER_YEAR = 365.24
SOLAR_MASS = 39.47841760435743


# The same work as nbody.cy.
@dataclass(slots=True)
class Body:
    x: float
    y: float
    z: float
    vx: float
    vy: float
    vz: float
    mass: float


def make_bodies() -> list[Body]:
    bodies = [
        Body(
            0.0, 0.0, 0.0,
            0.0, 0.0, 0.0,
            1.0,
        ),
        Body(
            4.84143144246472090231, -1.16032004402742838778, -0.10362204447112310923,
            0.00166007664274403694, 0.00769901118419740425, -0.0000690460016972063,
            0.00095479193842432661,
        ),
        Body(
            8.34336671824457987157, 4.1247985641243047894, -0.40352341711432138105,
            -0.00276742510726411817, 0.00499852801234917238, 0.00002304172975737639,
            0.00028588598066613081,
        ),
        Body(
            12.89436956213913099134, -15.11115140169863124697, -0.22330757889265573368,
            0.00296460137564761618, 0.0023784717395948095, -0.00002965895685402376,
            0.00004366244043351563,
        ),
        Body(
            15.37969711485091650616, -25.91931460998796410422, 0.17925877295037118131,
            0.00268067772490389322, 0.00162824170038242295, -0.00009515922545197159,
            0.00005151389020466115,
        ),
    ]
    for b in bodies:
        b.vx *= DAYS_PER_YEAR
        b.vy *= DAYS_PER_YEAR
        b.vz *= DAYS_PER_YEAR
        b.mass *= SOLAR_MASS
    return bodies


def advance(bodies: list[Body], dt: float) -> None:
    n = len(bodies)
    for i in range(n):
        a = bodies[i]
        for j in range(i + 1, n):
            b = bodies[j]
            dx = a.x - b.x
            dy = a.y - b.y
            dz = a.z - b.z
            d2 = dx * dx + dy * dy + dz * dz
            mag = dt / (d2 * math.sqrt(d2))
            mi = a.mass * mag
            mj = b.mass * mag
            a.vx -= dx * mj
            a.vy -= dy * mj
            a.vz -= dz * mj
            b.vx += dx * mi
            b.vy += dy * mi
            b.vz += dz * mi
    for b in bodies:
        b.x += dt * b.vx
        b.y += dt * b.vy
        b.z += dt * b.vz


def energy(bodies: list[Body]) -> float:
    e = 0.0
    for i, a in enumerate(bodies):
        e += 0.5 * a.mass * (a.vx * a.vx + a.vy * a.vy + a.vz * a.vz)
        for b in bodies[i + 1 :]:
            dx = a.x - b.x
            dy = a.y - b.y
            dz = a.z - b.z
            e -= a.mass * b.mass / math.sqrt(dx * dx + dy * dy + dz * dz)
    return e


def run() -> str:
    bodies = make_bodies()
    for _ in range(10000):
        advance(bodies, 0.01)
    return f"{energy(bodies):.9f}"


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
