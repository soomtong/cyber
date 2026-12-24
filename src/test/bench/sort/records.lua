-- The same work as records.cy.
local clock = os.clock

local function make_records()
    local res = {}
    local seed = 1
    for i = 1, 20000 do
        seed = seed * 16807 % 2147483647
        res[i] = { name = string.format("user%d", seed), score = seed % 100 }
    end
    return res
end

local function run(records)
    local sorted = {}
    for i = 1, #records do
        sorted[i] = records[i]
    end
    table.sort(sorted, function(a, b)
        return a.score > b.score or (a.score == b.score and a.name < b.name)
    end)
    return sorted[1].name .. " " .. sorted[10001].name .. " " .. sorted[20000].name
end

local records = make_records()

local first, best, result
for round = 1, 10 do
    local start = clock()
    result = run(records)
    local ms = (clock() - start) * 1000
    if round == 1 then first, best = ms, ms end
    if ms < best then best = ms end
end

print(string.format("time: %f", first))
print(string.format("best: %f", best))
print(result)
