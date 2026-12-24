# `m[k]`는 자리, `Map.get_or_put` (2026-12-03)

상태: 구현됨, 사용자 결정(2026-12-03, "제자리에서 바뀜", "get_or_put(k, v)"). 1.0 전이라 깨지는 변경을 받는다.

## 계기

역색인 예제(`examples/inverted_index.cy`)는 낱말마다 posting 목록을 쌓는다. `m[k].append(x)`가 컴파일되고 실행되는데
맵의 값은 그대로였다. `m[k]`가 `@index`로 값을 복사해 돌려주고, 메서드는 그 임시 값을 바꾼 뒤 버렸기 때문이다(F-259).
`&&` 메서드(`m[k].inc()`)도 같았다. 필드 대입 `m[k].n = 5`는 'CompileError: TODO', `&m[k]`는 'Cannot borrow. Missing
`@index_addr`.'였다.

그래서 쓰는 쪽은 `v := m[k]; v.append(x); m[k] = v`로 값을 통째로 빼고 넣어야 했다. 없는 키에 기본값을 넣고 바꾸는
꼴(`counts[w] = (counts.get(w) ?else 0) + 1`)도 키를 두 번 찾는다.

## 비교

- Python: `d[k]`는 객체 참조라 `d[k].append(x)`가 제자리에서 바뀐다. 없는 키에는 `d.setdefault(k, [])`(값을 돌려줌)나
  `collections.defaultdict`를 쓴다.
- Rust: `m[&k]`로는 읽기만 한다(`Index`, `IndexMut`이 없다). 바꾸기는 `m.get_mut(&k)`, 없으면 넣기는
  `*m.entry(k).or_insert(0) += 1`이다. 돌려준 `&mut V`가 살아 있는 동안 맵을 빌린 것으로 본다.
- Swift: `d[k, default: []].append(x)`가 제자리에서 바뀐다(값 타입이지만 accessor가 자리를 준다).
- Zig: `getPtr(k)`, `getOrPut(k)`(`found_existing`과 `value_ptr`), `getOrPutValue(k, v)`. 포인터는 다음 삽입까지
  유효하다(검사 없음).
- Go: `m[k]`는 값이라 `m[k].f = 1`은 컴파일 오류이고, slice 값에 `append`한 결과는 다시 넣어야 한다.

## 결정

1. `m[k]`가 바꾸는 자리에 오면(메서드 호출의 수신자, 필드 대입, `+=` 같은 복합 대입) 맵 안의 값을 바꾼다. Map ·
   HashMap에 `@index_addr(key) -> scope &V`를 두어, `sema_access.semaIndexExpr`가 이미 쓰던 `@index_addr` 우선 경로를
   탄다. 읽기(`v := m[k]`, 인자)는 전처럼 복사다. 없는 키는 전처럼 `panic: The map does not have this key.`다.
2. `m[k] += x`도 맵 안의 값에 바로 더한다(키를 한 번 찾는다). `@set_index`로 다시 넣지 않는다.
3. `get_or_put(key, val) -> scope &&V`는 키가 없으면 `val`을 넣고, 맵 안의 값을 빌려 준다. Python `setdefault`, Rust
   `entry().or_insert()`, Zig `getOrPutValue`와 같다. 이름은 Zig를 따랐다. `counts.get_or_put(w, 0).* += 1`,
   `index.get_or_put(word, {}).append(p)`처럼 쓴다.
4. 맵을 바꾸는 메서드(`@set_index` · `set` · `remove` · `try_remove` · `clear`와 내부 `grow` · `resize`)는 수신자를
   `&&`로 받는다. 전에는 `&`라 `r := &m['a']` 뒤 `m.remove('a')`가 컴파일되어 `r`이 해제된 값을 가리킬 수 있었다. 이제
   borrow 검사가 'This needs exclusive access to `m`, but another borrow of it is alive.'으로 막는다(`get_or_put`의
   결과도 같다).
5. 따라서 `^Map`을 바꿀 때는 `^Array`처럼 `.*`를 쓴다(`m.*[k] = v`). `&Map` 매개변수로 받은 맵은 키를 넣거나 빼거나
   관리되는 값을 바꿀 수 없고, 그러려면 `&&Map`으로 받는다. 관리되지 않는 값을 제자리에서 바꾸는 것(`m['a'] += 2`, `int`
   값)은 `&Array`의 `a[0] = 5`처럼 shared borrow로도 된다. 맵의 모양이 그대로라 다른 borrow가 가리키는 곳이 사라지지
   않기 때문이다(리뷰에서 확인, 2026-12-03). `@set`처럼 객체 안의 맵에 쓰는 메서드는 수신자를 `&&T`로 받는다.
6. 전역 맵의 `&&` 메서드 호출과 `G[k] = v`도 된다. 전역 변수의 값을 잠시 꺼내 빈 값(`@init_record`)을 두고, 끝나면
   되돌린다(`sema_move.takeGlobal`). `G[k] += v`는 1번의 자리 경로라 꺼내지 않는다. `G[k].append(v)`처럼 원소 자리를
   꺼낼 때는 키를 먼저 숨은 지역 변수에 계산해 둔다. 자리는 인자를 계산한 뒤와 되돌릴 때 다시 찾는다(8번).
7. `for maps |m|:`처럼 `NoCopy` 원소를 복사하는 순회의 오류를 빌려 쓰라는 안내로 바꿨다: '`Map[int, int]` cannot be
   copied into `m` (`NoCopy`). Borrow each element instead: write `&m` in the capture.'

8. 평가 순서(코드 리뷰, 2026-12-03): 키는 소스 순서대로 인자보다 먼저 계산한다. 자리(맵 · 리스트의 버퍼 안 주소)는
   인자와 `+=`의 오른쪽을 계산한 뒤에 찾는다. 전에는 자리를 먼저 찾아서, 인자나 오른쪽이 맵에 넣어 버퍼가 옮겨지면 그
   자리가 해제된 메모리가 되었다(`m['a'] += ins(&&m)`가 1, 전역 `G['a'].append(grow())`가 panic). 결과는 Python
   `d[k] += f()`와 같다(읽고, `f`, 다시 찾아 쓴다). 인자가 키를 지우면 자리를 찾을 때
   `panic: The map does not have this key.`가 나고, 리스트를 비우면 범위 밖 panic이 난다. `Array` · slice도 같다.
9. 전역 리스트 · 맵의 버퍼 안을 빌린 것은 지역 변수에 둘 수 없다(`r := &G[k]`, `r := G.get_or_put(k, v)`). 어느 호출이든
   이름으로 전역 변수에 닿아 버퍼를 옮길 수 있는데, 지역 변수의 borrow 검사는 전역 변수를 따라가지 않기 때문이다. 전에는
   쓰레기 값을 읽거나 컴파일러가 죽었다. 오류는 '`G.get_or_put('a', 0)` borrows into a list or a map that a global
   holds, and a call can change the global and move what the borrow points to. Use the borrow in the statement that
   takes it (`G[k] += v`, `G.get_or_put(k, v).* += 1`), or copy the value.'이다.
   - 같은 문장 안에서 바로 쓰는 것(`G.get_or_put(k, {}).append(v)`)은 된다. 다만 그 인자가 프로그램의 코드를 부를 수
     있으면 오류다('... this argument can run code that changes the global and moves what the borrow points to. Read the
     argument into a local first.'). 이때는 인자를 먼저 지역 변수에 읽는다.
   - builtin 모듈의 함수 중 템플릿 인스턴스가 아닌 것은 인자에서 불러도 된다(`k.concat('!')` · `G.size()`). 템플릿
     타입의 메서드가 사용자 타입의 hash · `==`를 부르는 길은 보지 않는다.
   - 지역 맵은 borrow 검사가 막으므로 이 제약이 없다.
   - `[N]T` 전역 변수의 원소는 전역 변수 자체에 있어 빌려 둘 수 있다.
   - 빈 값이 없어 꺼낼 수 없는 원소(구조체)의 `&&` 메서드(`A[0].inc()`)는 오류 문구를 바꿨다. 전에는 'Expected parent
     local.'이었고, 이제 'Cannot exclusively borrow `A[0]`, a value inside a list or a map that a global holds: ... copy
     the value into a local and assign it back: `v := A[0]`, change `v`, `A[0] = v`.'다.

## 구현

1 ~ 7번:

- `src/builtins/core.cy`: `@index_addr` · `get_or_put`, 수신자 `&&`.
- `src/builtins/core.zig`: `@scope_ptr_to_ex_borrow`(`@scope_ptr_to_borrow`의 `&&T`판).
- `src/sema_assign.zig`: `semaAssignToIndexStmt`의 `op_assign`과 전역 변수 꺼내기.
- `src/sema_move.zig` · `src/sema_init.zig`: 빈 레코드 값.
- `src/sema_stmt.zig`: 순회 오류 문구.
- 테스트: `core/map_place.cy`, `core/map_place_borrow_error.cy`, `core/map_get_or_put_borrow_error.cy`.

8 · 9번:

- `src/sema_func.zig`: `matchFuncSig`가 수신자 자리의 키를 대기 피연산자로 둔다.
- `src/sema_move.zig`: `seqPushPlaceKeys` · `holdPlaceKeys` · `takeGlobal`의 미룬 자리 · `checkGlobalTakeResArgs`, 버린
  overload 후보의 IR 되돌리기 `slot_undo`.
- `src/sema_assign.zig`: `+=`의 오른쪽을 먼저 계산한다.
- `src/sema_borrow.zig`: `borrowsIntoGlobalBuffer`.
- 테스트: `core/map_place_order.cy`, `core/map_place_removed_panic.cy`, `core/global_place_borrow_error.cy`,
  `core/global_get_or_put_borrow_error.cy`, `core/global_get_or_put_arg_error.cy`.

## 한계

- `m[k]` 자리는 키가 있어야 한다. 없으면 panic이고 Swift `default:` 같은 꼴은 없다(`get_or_put`을 쓴다).
- Rust `Entry`처럼 "있었는지"를 알려 주지 않는다. 필요하면 `contains`로 확인한 뒤 `get_or_put`을 쓴다.
