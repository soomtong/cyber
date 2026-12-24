-- The same work as count.cy. A table does not know its size, so the loops count the entries.
local clock = os.clock

local function make_text()
    local words = {}
    local seed = 1
    for i = 1, 200000 do
        seed = seed * 16807 % 2147483647
        words[i] = string.format("word%d", seed % 5000)
    end
    return table.concat(words, " ")
end

local function run(text)
    local counts = {}
    for word in text:gmatch("[^ ]+") do
        counts[word] = (counts[word] or 0) + 1
    end
    local by_count, distinct = {}, 0
    for _, n in pairs(counts) do
        distinct = distinct + 1
        by_count[n] = (by_count[n] or 0) + 1
    end
    local sum, groups = 0, 0
    for n, words_with_n in pairs(by_count) do
        groups = groups + 1
        sum = sum + n * words_with_n
    end
    return string.format("%d %d %d", distinct, groups, sum)
end

local text = make_text()

local first, best, result
for round = 1, 10 do
    local start = clock()
    result = run(text)
    local ms = (clock() - start) * 1000
    if round == 1 then first, best = ms, ms end
    if ms < best then best = ms end
end

print(string.format("time: %f", first))
print(string.format("best: %f", best))
print(result)
