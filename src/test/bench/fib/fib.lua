local clock = os.clock

local function fib(n)
    if n < 2 then return n end
    return fib(n - 1) + fib(n - 2)
end

local function run()
    return tostring(fib(30))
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
