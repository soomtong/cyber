-- N-278: 컴파일러가 죽는다(Debug 'switch on corrupt value'). 자기를 참조하는 템플릿 별칭
type L[K Any] = ?^L[K]
fn main():
    var x L[int] = none
    print(x == none)
