-- N-56: `v[0] = ...`에서 panic해야 한다. 안쪽 블록에서 바깥 지역에 담으면 표시가 블록과 함께 끝나 사본이 나눠 가진 원소의 빌림을 표시나 검사가 놓친다
xs := [][]str{{'a%{1}'.repeat(30)}, {'b'}}
v := xs
var best ?&str = none
if xs.len() > 1:
    best = &xs[0][0]
v[0] = {'c'}
print(best.?.*)
