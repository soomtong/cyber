-- N-192: Zig panic으로 중단되지 않아야 한다. JavaScript의 `Math.imul`처럼 2^32로 나눈 나머지를 써야 한다
use math
print(math.mul32(4294967295.0, 5.0))
print(math.clz32(4294967295.0))
