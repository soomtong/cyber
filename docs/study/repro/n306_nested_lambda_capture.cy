-- N-306: `8`을 출력해야 한다. 안쪽 람다가 두 단계 위 함수의 지역 변수 `i`를 잡지 못해 'Undeclared variable `i`.'가 된다
fn ap(f Func[fn(int) -> int], b int) -> int:
    return f(b)
fn main2() -> int:
    i := 7
    return ap(|x| ap(|z| z + i, x), 1)
print(main2())
