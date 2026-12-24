-- The same work as append.cy. build.lua covers `table.concat`, which is how Lua code builds a long string.
local clock = os.clock

local function run()
    local text = ""
    for i = 0, 49999 do
        text = text .. "x"
        if i % 80 == 79 then
            text = text .. "\n"
        end
    end
    local _, newlines = text:gsub("\n", "\n")
    return string.format("%d %d", #text, newlines)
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
