-- 새 발견(전부터 있음): 사용자 `@index_addr`를 거친 자리의 리스트 원소 대입에서, 그 `@index_addr` 안에 suspend한 fiber는
-- `cancel()`이 false를 돌려주고(취소 지점 없음), Fiber가 소멸할 때 'The fiber is still in progress.'로 panic한다.
type It:
    xs []str
type Box:
    w [1]It
fn (scope &Box) @index_addr(i int) -> scope &It:
    suspend
    return &self.w[0]
fn work():
    b := Box{w: {It{xs: {'a'}}}}
    b[0].xs[0] = 'x%{1}'
f := fiber work()
_ = f.resume()
print(f.cancel())
