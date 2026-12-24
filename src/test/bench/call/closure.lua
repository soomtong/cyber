-- The same work as closure.cy.
local clock = os.clock

local function run(steps)
    local x = 0
    for _ = 1, 100000 do
        for i = 1, #steps do
            x = steps[i](x)
        end
    end
    return string.format("%d", x)
end

local steps = {}
for k = 1, 4 do
    steps[k] = function(x) return x + k end
end

local first, best, result
for round = 1, 10 do
    local start = clock()
    result = run(steps)
    local ms = (clock() - start) * 1000
    if round == 1 then first, best = ms, ms end
    if ms < best then best = ms end
end

print(string.format("time: %f", first))
print(string.format("best: %f", best))
print(result)
