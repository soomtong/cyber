-- N-238(hash 없는 꼴): 전역 리스트의 `remove`가 원소의 `@deinit`에서 suspend한 동안 취소하면, 원소가 반쯤 소멸한 채 남고
-- 취소 정리가 빼 둔 리스트를 다시 파괴한다(이중 소멸, 해제된 메모리 읽기).
use t 'test'

type D:
    s str

fn (&D) @deinit():
    print('deinit %{self.s}')
    suspend

global L []D = {}

fn work():
    L.remove(0)

L.append(D{s: 'a%{1}'})
L.append(D{s: 'b%{2}'})
L.append(D{s: 'c%{3}'})
f := fiber work()
_ = f.resume()
t.eq(true, f.cancel())
print(L.len())
for L |&d|:
    print(d.s)
