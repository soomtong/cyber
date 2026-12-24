# `Array.append`는 값을 옮긴다, 성장은 복사 대신 이동한다 (2026-11-08)

상태: 구현됨(`3979bb13`). 발견 이슈 F-26(옛 06장 §7.1의 6 · 7 · 8번).

## 배경

`fn (&&Array[]) append(val T)`는 `@ptr_init(*self.buf[self.length], val)`로 원소를 넣는다. `@ptr_init`은 둘째 인자에
`semaOwn`을 적용하므로 매개변수 `val`을 한 번 더 복사하고, 함수가 끝날 때 `val` 자신을 파괴한다. 그래서 호출자가
`a.append(Res{..})`처럼 rvalue를 넘겨도 `@deinit`이 원소당 세 번 돈다(옛 06장 실습 6).

- 삽입마다 한 번: 임시를 파괴한다.
- 성장 때 옛 원소마다 한 번: `ensure_cap`이 새 버퍼에 복사한 뒤 옛 것을 파괴한다.
- 끝에 한 번.

`@deinit`이 자원을 닫는 타입이면 세 번 닫힌다. `NoCopy` 원소는 이런 복사 때문에 `append`가 컴파일되지 않고,
'Cannot copy `R`, type implements `NoCopy`.'가 core.cy 안을 가리킨다.

같은 절에는 결함이 둘 더 있다. `Array.clone()`은 없는 필드 `cap`을 써서 컴파일되지 않는다(용량은 `header`에 있다).
`ArrayStore.append(slice [&]T)`는 같은 세 줄이 두 번 붙어 있어 원소가 두 번 들어간다(`len=6`).

## 결정

1. 원소를 넣는 자리에서 매개변수를 옮긴다. `Array.append(val T)` · `Array.insert`의 끝 삽입 ·
   `ArrayStore.append(val T)`가 `@ptr_init(…, move val)`을 쓴다. `move`는 ownership을 넘기고 매개변수를 죽은 지역 변수로
   표시한다. 값이 `owned`라 `semaOwn`이 복사하지 않고, 매개변수가 죽었으므로 함수 끝의 파괴도 없다. 호출자 쪽은 인자의
   일반 규칙을 따른다.
   - 복사할 수 있는 지역 변수를 넘기면 복사본이 들어간다(`a.append(x)` 뒤 `x`는 살아 있음).
   - rvalue나 `move x`를 넘기면 복사 없이 들어간다.
   - `NoCopy` 원소는 `a.append(R{..})`, `a.append(r)`로 넣는다. 지역 변수 `r`은 `move` 없이 옮겨진다(0.4.17부터. 그
     전에는 `a.append(move r)`라고 적어야 했다).
2. 참조 계열 원소(`^T`, 함수 값)는 예외다. 참조 매개변수는 호출자가 관리하며 +0으로 넘어오고(`ownOrManageArg`), `move`를
   쓰면 'Cannot move a reference parameter.'로 거부된다. 그 자리에서는 기존처럼 `@ptr_init(…, val)`(retain 한 번)을
   유지한다. 두 경우는 `#switch type.info(T)`의 `.ref` · `.func` 분기로 가른다.
3. 성장(`ensure_cap`)은 옛 버퍼의 바이트를 `@memcpy`로 새 버퍼에 옮기고 옛 버퍼만 해제한다. 복사 생성자와 파괴자를
   부르지 않는다. 원소가 자기 주소에 의존하지 않는 한 비트를 옮기는 것이 곧 ownership의 move다. core에 있던
   `TODO: Move old elements to new buffer.`를 이것으로 풀었다. `Array`와 `ArrayStore` 둘 다 이렇게 바꾼다.
4. `Array.clone()`은 `header = self.length`(용량 = 길이, Ex 비트 0)로 만들고, 길이가 0이면 `buf = none`으로 둔다.
   `@init_sequence`와 같은 모양이다.
5. `ArrayStore.append(slice)`의 중복 블록을 지운다.

## 구현 메모

- `src/builtins/core.cy`에서 바꾼 것은 다음과 같다.
  - `Array.append(val)` · `ArrayStore.append(val)`은 `@ptr_init(…, move val)`을 쓴다. `#switch type.info(T)`의 `.ref` ·
    `.func`은 복사를 유지한다.
  - `Array.insert`는 `@memmove`로 꼬리를 한 칸 밀고 같은 방식으로 넣는다. 이전에는 끝 삽입과 중간 삽입이 다른 경로였고,
    중간 삽입은 원소를 하나씩 대입 복사했다.
  - `Array.ensure_cap` · `ArrayStore.ensure_cap`은 `@memcpy`로 옮긴다.
  - `Array.clone`은 `header`를 쓴다.
  - `ArrayStore.append(slice)`의 중복을 지웠다.
- `insert`는 삽입 위치와 무관하게 한 곳에서 넣는다. 처음에 `move val`을 끝 삽입 분기(`if idx == self.length:`) 안에
  두었을 때는 당시의 move 규칙(같은 블록에서 선언한 변수만 옮김)에 막혔다. 지금은 `if` 분기 안에서도 바깥 변수를 옮길 수
  있다. 그래도 한 곳에서 넣으면 경로가 하나이므로 그대로 둔다.
- behavior 테스트 `memory/array_append_move.cy`는 전역 카운터로 `@deinit` 횟수를 센다. 9개 append + 2개 insert 동안
  0이고 블록 끝에서 11이다. 그 밖에 다음을 확인한다.
  - 지역 변수를 넘기면 복사되므로 그 변수를 그대로 쓸 수 있다.
  - `move` 전달, 삽입 순서, `^int` 원소의 retain
  - `clone`의 독립성과 빈 배열
  - `ArrayStore.append(span)`의 길이
- 옛 06장 실습 6 스크립트는 삽입 중에는 `deinit`이 없고 끝에 9번 돈다.

## 기대 동작

- 옛 06장 실습 6 스크립트(`Res` 9개 append, 8에서 성장): 삽입 중 `deinit` 없음, 끝에 9번.
- `Array[R]`(`with NoCopy`)은 `append` 자리에서 막히지 않는다. 타입 전체가 쓰이게 된 것은 아래 "이어진 일"의 결정 뒤다.
- `b := a.clone(); b.append(4)`에서 `a`는 그대로다.
- `s := ArrayStore[int]{1, 2}; s.append(other[..])`가 `len=4`다.

## 이어진 일

- 이 결정만으로는 `NoCopy` 원소의 `Array[R]{}`가 여전히 컴파일되지 않았다. 템플릿 인스턴스의 다른
  메서드(`@init(n, val)`, `size_up`, 리터럴의 `@init_sequence` 등)가 원소를 복사했기 때문이다. 2026-11-11 사용자
  결정으로 다음을 넣어 풀었다: `project_array_nocopy_elem.md`.
  - 복사하는 메서드를 `#[cond=type.is_copyable(T)]`로 조건부 선언하는 수단(F-91)
  - 리터럴 원소의 move
  - 빌려 읽기(`&a[i]`)
  - 빌려 순회하기(`for a |&r|`). 복사할 수 있는 원소도 이렇게 순회하면 순회마다 복사 · 파괴가 없다.
- `Slice.append(val)` · `insert`는 `@ptr_init(…, val)`로 인자를 복사해 넣는다. `Slice`는 원소를 복사하는 타입이라
  `NoCopy` 원소를 받지 않으므로(0.4.18) move로 바꿀 까닭이 없다. 버퍼 공유는 `project_slice_append_aliasing.md`에서
  다룬다.
