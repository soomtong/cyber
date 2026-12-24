-- The same work as particles.cy. A particle is a table.
local clock = os.clock

local function make_particles()
    local res = {}
    for i = 0, 999 do
        res[i + 1] = { x = i * 0.1, y = 100.0 - i * 0.1, vx = i * 0.003 - 1.5, vy = 1.5 - i * 0.003 }
    end
    return res
end

local function step(particles)
    for i = 1, #particles do
        local p = particles[i]
        p.x = p.x + p.vx
        p.y = p.y + p.vy
        if p.x < 0 or p.x > 100 then p.vx = -p.vx end
        if p.y < 0 or p.y > 100 then p.vy = -p.vy end
    end
end

local function run()
    local particles = make_particles()
    for _ = 1, 200 do
        step(particles)
    end
    local sum = 0.0
    for i = 1, #particles do
        sum = sum + particles[i].x * particles[i].y
    end
    return string.format("%.3f", sum)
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
