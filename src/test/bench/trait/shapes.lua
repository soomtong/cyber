-- The same work as shapes.cy, with a metatable per type.
local clock = os.clock

local Square = {}
Square.__index = Square
function Square:area() return self.side * self.side end

local Rect = {}
Rect.__index = Rect
function Rect:area() return self.w * self.h end

local Circle = {}
Circle.__index = Circle
function Circle:area() return 3.0 * self.r * self.r end

local function make_shapes()
    local shapes = {}
    for i = 0, 999 do
        local n = i % 10 + 0.0
        if i % 3 == 0 then
            shapes[i + 1] = setmetatable({ side = n }, Square)
        elseif i % 3 == 1 then
            shapes[i + 1] = setmetatable({ w = n, h = 2.0 }, Rect)
        else
            shapes[i + 1] = setmetatable({ r = n }, Circle)
        end
    end
    return shapes
end

local function run(shapes)
    local sum = 0.0
    for _ = 1, 300 do
        for i = 1, #shapes do
            sum = sum + shapes[i]:area()
        end
    end
    return string.format("%.1f", sum)
end

local shapes = make_shapes()

local first, best, result
for round = 1, 10 do
    local start = clock()
    result = run(shapes)
    local ms = (clock() - start) * 1000
    if round == 1 then first, best = ms, ms end
    if ms < best then best = ms end
end

print(string.format("time: %f", first))
print(string.format("best: %f", best))
print(result)
