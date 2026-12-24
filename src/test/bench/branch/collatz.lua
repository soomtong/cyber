-- The same work as collatz.cy. The halving stays an integer operation: `//` in Lua 5.3 and later, and a shift in
-- LuaJIT, which has no `//`. `/` gives a float, which makes the rest of the loop slower.
local clock = os.clock

local source = [[
local rshift = ...
return function()
    local longest, longest_start, total = 0, 0, 0
    for start = 1, 29999 do
        local n, steps = start, 0
        while n ~= 1 do
            if n % 2 == 0 then
                n = HALF
            else
                n = n * 3 + 1
            end
            steps = steps + 1
        end
        total = total + steps
        if steps > longest then
            longest, longest_start = steps, start
        end
    end
    return string.format("%d %d %d", longest_start, longest, total)
end
]]
local half = jit and "rshift(n, 1)" or "n // 2"
local run = (loadstring or load)((source:gsub("HALF", half)))(jit and require("bit").rshift)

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
