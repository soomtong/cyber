-- N-197: 컴파일되어야 한다. 타입 매개변수가 있는 별칭을 타입 아래에 선언하면 이름을 찾지 못한다
type P:
    a int
type P::Two[K Any] = [2]K
x := P.Two[int]{1, 2}
print(x[1])
