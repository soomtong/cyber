-- The same work as filter.cy, which reads the whole file at once. Lua code goes through a file line by line.
local clock = os.clock

local function run(src, dst)
    local kept = {}
    for line in io.lines(src) do
        if line:find("error", 1, true) then
            kept[#kept + 1] = line
        end
    end
    local out = assert(io.open(dst, "w"))
    assert(out:write(table.concat(kept, "\n")))
    assert(out:close())
    local back = assert(io.open(dst))
    local size = #back:read("*a")
    back:close()
    return string.format("%d %d", #kept, size)
end

local src, dst = os.tmpname(), os.tmpname()
local lines = {}
for i = 0, 49999 do
    lines[i + 1] = i .. (i % 7 == 0 and " error: disk is full" or " info: request done")
end
local file = assert(io.open(src, "w"))
assert(file:write(table.concat(lines, "\n")))
assert(file:close())

local first, best, result
for round = 1, 10 do
    local start = clock()
    result = run(src, dst)
    local ms = (clock() - start) * 1000
    if round == 1 then first, best = ms, ms end
    if ms < best then best = ms end
end

os.remove(src)
os.remove(dst)

print(string.format("time: %f", first))
print(string.format("best: %f", best))
print(result)
