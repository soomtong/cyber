-- N-236: 'pick'은 한 번만 불려야 한다(1). 빌림을 돌려주는 호출을 키로 쓴 제자리 연산이 읽기와 쓰기에서 따로 부른다(2)
global N int = 0
global M Map[str, int] = {}
fn pick(scope ss &[]str) -> scope &str:
    N += 1
    return &ss[0]
ss := []str{'a%{N}'}
M['a0'] = 1
M[pick(&ss).*] += 1
print(N)
print(M['a0'])
