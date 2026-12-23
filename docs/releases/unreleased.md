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

`^Dyn[T]`를 값으로 받는 `scope` 함수의 결과(`k := go(d)`, `scope d &^Dyn[T]`면 `go(&d)`)는 trait 메서드의 결과처럼 지역에 담지 못한다('A `scope` call
borrows the object of `d`, which it takes as a trait object, ...'). `scope` 인자를 빌려 주는 trait 메서드(`k := d.sel(e.items())`)는 그 인자의 자리를 검사한다. 둘 다 해제된 메모리를
읽을 수 있었다. `^Dyn[T]`를 받아 `&T`를 반환하는 `scope` 함수는 'Expected parent lifetime local.'로 거부되다가 이제 된다.

## 언어 서버

- `textDocument/rename`이 새 이름이 다른 이름과 겹치는지 보지 않았다. 안쪽 블록의 `b`를 바깥 지역 `t`로 바꾸면 `t := 10`이
  바깥 `t`를 가려 `return t + b`가 진단 없이 `return t + t`가 됐다. 지역을 매개변수 이름으로, 함수를 같은 시그니처의 다른 함수
  이름으로 바꾸는 것도 받아들였다(이쪽은 다음 검사에서 컴파일 오류). 이제 바꾼 소스를 다시 컴파일해 컴파일러가 찾는 쓰임이
  바꾸기 전과 같은지(편집만큼 옮겨서) 보고, 다르거나 컴파일 오류가 늘면
  'Renaming `b` to `t` would change what a name refers to at main.cy:5. Choose another name.'으로 거절한다.
  선언은 그 선언이 있는 소스에서 검사한다(쓰기만 하는 다른 소스는 검사하지 않는다).
- 줄 · 문자 변환이 매번 소스 처음부터 세어, 범위가 많은 응답이 문서 크기의 제곱으로 느렸다. 16,000줄 문서에서
  `documentSymbol` 1131 ms → 26 ms, `references` 1485 ms → 74 ms(ReleaseSafe).
- `\r\n`으로 끝나는 줄의 끝을 넘는 위치가 `\r`과 `\n` 사이 오프셋이 됐다. 이제 `\r` 앞이다. 거꾸로 그 사이 오프셋도 줄 끝(`\r`
  앞) 위치로 낸다.
- `signatureHelp`가 문자열 · 주석 안의 괄호와 쉼표를 셌다. `add('a, b', ')', `에 시그니처가 없었고, `-- add(1, ` 주석 안에서는
  떴다. 이제 커서 앞을 토큰으로 읽는다. 토큰으로 읽히지 않는 텍스트(입력 중인 `1e`, 커서 앞 어딘가의 잘못된 수)는 전처럼
  바이트로 센다.
