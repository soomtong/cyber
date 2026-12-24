-- The same work as build.cy.
local clock = os.clock

local function run()
    local parts = {}
    for i = 0, 49999 do
        parts[i + 1] = "item " .. i .. " of " .. i % 7
    end
    local joined = table.concat(parts, ", ")
    local _, sevens = joined:gsub("7", "7")
    return string.format("%d %d", #joined, sevens)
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
