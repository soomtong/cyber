-- N-278: 컴파일러가 죽었다(Debug 'switch on corrupt value'). 이제 'A type alias cannot be part of its own target. ...'
type L[K Any] = ?^L[K]
fn main():
    var x L[int] = none
    print(x == none)
