-- N-189: 컴파일러가 중단되지 않아야 한다. `%S str`(그리고 `%F float`, `%N ?int`)의 값을 해시하지 못한다
fn h(%S str, x int) -> int:
    return x
print(h('ab', 1))
