# 0.5.14 이후 변경 (미릴리스)

0.5.14(2026-12-23) 뒤 master에 들어간 변경을 커밋 순으로 모은다. 다음 릴리스 노트와 `docs/docs.md` 매뉴얼 갱신의 원본이다.
사용자에게 보이는 동작이 바뀌는 커밋은 여기에 바로 적고, 언어 규칙이면 `docs/docs.md`에도 같이 적는다.
전체 발견 이슈 표는 `docs/study/10-findings-register.md`, 컴파일러 한계의 결정은 `docs/decisions/project_compiler_limits.md`.

## trait 객체 span의 순회 검사 (findings N-43)

trait 메서드가 돌려준 span을 도는 중(`for d.items() |x|:`, `d ^Dyn[Fst]`)에 본문이 다른 참조로 객체를 바꾸면 해제된 메모리를 읽었다.
이제 구체 타입처럼 'Cannot change `h.xs` while a call or a loop up the stack borrows `d`, which shares its memory: ...' panic이다.
본문이 `d`에 새 객체를 넣는 것은 되고, 루프는 처음 객체를 끝까지 돈다. `&Dyn[T]`로 빌려준 자리(`f(&h.*)`, `f(W{d=&h.*})`)도 `&T` 인자처럼 호출 동안
검사한다.

같은 표시가 `^Dyn[T]`에 부르는 모든 trait 메서드에 걸린다(N-158, N-159). 메서드가 도는 동안, 빌림을 돌려주는 메서드면 그 문장이 끝날 때까지
다른 참조로 객체를 바꾸면 panic이다(`d.items()[wipe(h2)]`). 객체를 바꾸는 인자(`d.put('s', grow(h))`)는 표시 전에 평가되어 그대로 된다.

`scope` 메서드 · 함수가 `^Dyn[T]` 필드나 지역의 객체를 빌려 반환하면(`return self.d.items()`) 구체 타입처럼 컴파일 오류다(N-160). 전에는
해제된 메모리를 가리키는 빌림이 나갔다. 참조(`^Dyn[T]`)를 반환하거나 `scope` 매개변수로 받는다.

`^Dyn[T]`를 값으로 받는 `scope` 함수의 결과(`k := go(d)`)는 trait 메서드의 결과처럼 지역에 담지 못한다('A `scope` call
borrows the object of `d`, which it takes as a trait object, ...'). `scope` 인자를 빌려 주는 trait 메서드(`k := d.sel(e.items())`)는 그 인자의 자리를 검사한다. 둘 다 해제된 메모리를
읽을 수 있었다. `^Dyn[T]`를 받아 `&T`를 반환하는 `scope` 함수는 'Expected parent lifetime local.'로 거부되다가 이제 된다.
