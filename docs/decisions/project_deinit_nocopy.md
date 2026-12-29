# `@copy` 없이 `@deinit`만 있는 타입은 `NoCopy`다 (2026-12-29)

상태: 구현됨(`ba540964`, `75876daa`). 발견 이슈 N-260(N-255 · N-256도 닫음). 사용자 결정(2026-12-29): "Treat it as
NoCopy."

## 배경

프로그램이 `@deinit`만 두고 `@copy`를 두지 않은 타입은 값이 바이트로 복사되고 두 값이 모두 소멸되었다. 같은 자원을 두
번 놓는 것이다(`z := x`, `^r`, 값으로 잡는 루프 `for xs |r|:`, 맵 리터럴). 사용자가 그런 타입을 `NoCopy`로 보기로 했다.

## 결정

1. `@copy`가 없고 `@deinit`이 있는 타입은 `NoCopy`다(`sema_type.resolve_type_info`). 그런 필드 · 페이로드 · 원소를 가진
   타입도 `NoCopy`가 된다.
2. 지역 변수와 그 필드는 `move` 없이 옮겨진다. 옮길 수 없는 복사(포인터 뒤의 값 등)는 컴파일 오류다: 'Cannot copy
   `R`: the type has a `@deinit` and no `@copy`. ...'. 문구는 원인이 이 규칙일 때만 `@copy`를 주라고 권한다
   (`TypeInfo.no_copy_deinit`). `with NoCopy`처럼 다른 원인이 있으면 권하지 않는다.
3. 원소를 복사하는 `[]R` · `Map[K, R]`은 그 타입을 담을 수 없다. `Array[R]`을 쓰거나 `@copy`를 준다.
4. 예외는 core의 타입뿐이다(`[]T`, `Buffer[T]` 등, 루트 chunk가 `builtins_chunk`). 선언대로 복사된다. 처음에는 내장
   모듈 전부를 뺐으나 보안 리뷰가 `cy.VM` 복사의 이중 해제(segfault)를 보여 core로 좁혔다(`75876daa`).

## 영향

깨지는 변경이다. 시험 19개를 고쳤다. 사용자 영향은 `docs/releases/unreleased.md`, 매뉴얼은 `docs/docs.md`의 복사 절,
에이전트 안내는 `docs/agent-guide.md`(인용 오류마다 `src/test/agent_guide/` 시험)에 있다.

## 남은 것

- `with Copyable`이라 적고 `@deinit`만 둔 타입은 조용히 `NoCopy`가 된다(오류가 낫다). N-262 행의 메모.
- 값을 받는 `==`(`fn (&R) ==(o R)`)는 `NoCopy` 오른쪽 피연산자를 옮긴다.
