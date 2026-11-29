# 0.5.2 이후 변경 (미릴리스)

0.5.2(2026-11-29) 뒤 master에 들어간 변경을 커밋 순으로 모은다. 다음 릴리스 노트와 `docs/docs.md` 매뉴얼 갱신의 원본이다.
사용자에게 보이는 동작이 바뀌는 커밋은 여기에 바로 적고, 언어 규칙이면 `docs/docs.md`에도 같이 적는다.
전체 발견 이슈 표는 `docs/study/10-findings-register.md`, 컴파일러 한계의 결정은 `docs/decisions/project_compiler_limits.md`.

## 결정 문서 점검에서 나온 수정 (2026-11-29)

`docs/decisions/`의 결정 기록을 코드와 대조하다 찾은 결함이다. 앞의 셋은 전에는 컴파일이 됐거나 컴파일러가 죽던 코드가 컴파일 오류가 되고, 마지막 하나는 오류이던 코드가 컴파일된다.

- 빌림이나 포인터를 거쳐 멤버를 옮기는 것(`fn take(f &&Foo) -> str: return move f.b`, `r := &f` 뒤 `move r.b`):
  'Cannot move a member from a borrow. Move it from the variable that owns the value.' raw 포인터는 'Cannot move a member from a
  pointer.' 전에는 컴파일러가 'index out of bounds' panic으로 죽었다. 값을 가진 변수에서 옮긴다.
- 빌림을 payload로 가진 choice(`case some &int`)가 빌림 컨테이너가 됐다. 구조체 · 벡터 · option · result처럼 `scope` 반환 타입 없이
  돌려주면 'Returning a borrow container requires a `scope` modifier.', `^`로 올리면 'Cannot lift the borrow container type
  `Peek`.'다. 전에는 지역을 빌린 choice가 함수 밖으로 나가 해제된 스택을 읽었다.
- 제너레이터의 변수를 빌린 채 `yield`를 건너는 것: '`x` is borrowed across a `yield`. A generator moves its variables while it waits,
  so a borrow of one can not be used after `yield`. Borrow it again after the `yield`, or keep the value in a `^T`.' 제너레이터의
  프레임은 `yield`에서 저장됐다가 `next`를 부른 자리에 복원되므로, 더 깊은 스택에서 재개하면 빌림이 옛 주소를 가리켰다. `yield` 문이
  마지막으로 이름을 쓰는 빌림(`p := &x` 뒤 `yield p.*`)과 `^T`가 가리키는 값의 빌림은 그대로 된다.
- 모듈 수준 연산자 함수의 왼쪽 음수 리터럴: `fn `*`(s float, v Vec2)`가 있을 때 `-2 * v`가 'Expected argument `float`, found
  `int`, when calling `fn *(float, Vec2) -> Vec2`.' 오류였다. 이제 `2 * v`와 오른쪽의 `c * -2`처럼 리터럴이 매개변수 타입을
  따른다. `-2.5 * v`도 같고, `fn `*`(s f32, b Small)`에 `2.5 * b`처럼 float 리터럴이 `f32` 매개변수를 받는 것도 된다(전에는
  'Can not apply `*` to `float` and `Small`.' 오류).

CI: PR 빌드(`pr-build.yml`)의 macOS 러너를 릴리스 빌드와 같은 `macos-26` · `macos-26-intel`로 맞췄다.
