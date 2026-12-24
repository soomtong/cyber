local clock = os.clock

local function run()
    -- 1-based keys stay in the table's array part.
    local list = {}
    for i = 0, 999999 do
        list[i + 1] = i
    end
    local sum = 0
    for j = 1, #list do
        sum = sum + list[j]
    end
    return string.format("%d", sum)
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
