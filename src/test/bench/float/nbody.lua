-- The same work as nbody.cy.
local clock = os.clock
local sqrt = math.sqrt

local DAYS_PER_YEAR = 365.24
local SOLAR_MASS = 39.47841760435743

local function make_bodies()
    local bodies = {
        {
            x = 0.0, y = 0.0, z = 0.0,
            vx = 0.0, vy = 0.0, vz = 0.0,
            mass = 1.0,
        },
        {
            x = 4.84143144246472090231, y = -1.16032004402742838778, z = -0.10362204447112310923,
            vx = 0.00166007664274403694, vy = 0.00769901118419740425, vz = -0.0000690460016972063,
            mass = 0.00095479193842432661,
        },
        {
            x = 8.34336671824457987157, y = 4.1247985641243047894, z = -0.40352341711432138105,
            vx = -0.00276742510726411817, vy = 0.00499852801234917238, vz = 0.00002304172975737639,
            mass = 0.00028588598066613081,
        },
        {
            x = 12.89436956213913099134, y = -15.11115140169863124697, z = -0.22330757889265573368,
            vx = 0.00296460137564761618, vy = 0.0023784717395948095, vz = -0.00002965895685402376,
            mass = 0.00004366244043351563,
        },
        {
            x = 15.37969711485091650616, y = -25.91931460998796410422, z = 0.17925877295037118131,
            vx = 0.00268067772490389322, vy = 0.00162824170038242295, vz = -0.00009515922545197159,
            mass = 0.00005151389020466115,
        },
    }
    for i = 1, #bodies do
        local b = bodies[i]
        b.vx = b.vx * DAYS_PER_YEAR
        b.vy = b.vy * DAYS_PER_YEAR
        b.vz = b.vz * DAYS_PER_YEAR
        b.mass = b.mass * SOLAR_MASS
    end
    return bodies
end

local function advance(bodies, dt)
    local n = #bodies
    for i = 1, n do
        local a = bodies[i]
        for j = i + 1, n do
            local b = bodies[j]
            local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
            local d2 = dx * dx + dy * dy + dz * dz
            local mag = dt / (d2 * sqrt(d2))
            local mi, mj = a.mass * mag, b.mass * mag
            a.vx = a.vx - dx * mj
            a.vy = a.vy - dy * mj
            a.vz = a.vz - dz * mj
            b.vx = b.vx + dx * mi
            b.vy = b.vy + dy * mi
            b.vz = b.vz + dz * mi
        end
    end
    for i = 1, n do
        local b = bodies[i]
        b.x = b.x + dt * b.vx
        b.y = b.y + dt * b.vy
        b.z = b.z + dt * b.vz
    end
end

local function energy(bodies)
    local e, n = 0.0, #bodies
    for i = 1, n do
        local a = bodies[i]
        e = e + 0.5 * a.mass * (a.vx * a.vx + a.vy * a.vy + a.vz * a.vz)
        for j = i + 1, n do
            local b = bodies[j]
            local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
            e = e - a.mass * b.mass / sqrt(dx * dx + dy * dy + dz * dz)
        end
    end
    return e
end

local function run()
    local bodies = make_bodies()
    for _ = 1, 10000 do
        advance(bodies, 0.01)
    end
    return string.format("%.9f", energy(bodies))
end

local first, best, result
for round = 1, 10 do
    local start = clock()
    result = run()
    local ms = (clock() - start) * 1000
    if round == 1 then first, best = ms, ms end
    if ms < best then best = ms end
end

print(string.format("time: %f", first))
print(string.format("best: %f", best))
print(result)
