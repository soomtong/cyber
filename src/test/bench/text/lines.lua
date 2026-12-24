-- The same work as lines.cy. Lua has no split, so patterns cut the lines and the fields.
local clock = os.clock

local function make_log()
    local lines = {}
    local seed = 1
    for i = 1, 20000 do
        seed = seed * 16807 % 2147483647
        local status = seed % 10 == 0 and 404 or 200
        lines[i] = string.format("GET /item/%d %d %d", seed % 500, status, seed % 100000)
    end
    return table.concat(lines, "\n")
end

local function run(log)
    local ok, failed, bytes = 0, 0, 0
    for line in log:gmatch("[^\n]+") do
        local fields, n = {}, 0
        for field in line:gmatch("[^ ]+") do
            n = n + 1
            fields[n] = field
        end
        if tonumber(fields[3]) == 200 then
            ok = ok + 1
            bytes = bytes + tonumber(fields[4])
        else
            failed = failed + 1
        end
    end
    return string.format("%d %d %d", ok, failed, bytes)
end

local log = make_log()

local first, best, result
for round = 1, 10 do
    local start = clock()
    result = run(log)
    local ms = (clock() - start) * 1000
    if round == 1 then first, best = ms, ms end
    if ms < best then best = ms end
end

print(string.format("time: %f", first))
print(string.format("best: %f", best))
print(result)
