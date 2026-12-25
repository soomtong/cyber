# 배열 인덱스 · 순회 · append의 내부 호출 줄이기

작성일 2026-11-01.

## 배경

`for` 벤치(`src/test/bench/for/for.cy`, 100만 개 append 후 `for arr` 합산)가 Lua · Luau보다 6배, Python · Perl보다도
느렸다. 구간을 나눠 재면(ReleaseSafe, M1 Max) append가 39 ms, `for arr`가 50 ms, `arr[i]` 순회가 29 ms, 빈 범위 루프가 5
ms였다.

## 원인

문제는 디스패치 수다. VM의 `CALL` · `CHK_STK` · `RET`은 이미 가볍다(`src/vm.c`의 `CASE(CALL)` · `CASE(CHK_STK)` ·
`CASE(RET)`). 하지만 당시에는 바이트코드 생성에 인라인이 없어서, 표준 라이브러리 메서드가 부르는 작은 보조 함수가 모두
실제 호출이 됐다. 인라인은 다음 날 `project_bc_inline.md`로 넣었다.

- `arr[i]`: `Array.@index_addr` → `Int.uge`(본문은 `.uge` 한 명령) → `Ptr.+`(`mul` + `add`). 호출 3회.
- `for arr`: `Array.next` → `@index_addr` → `uge` · `Ptr.+`. 호출 4회.
- `append`: `ensure_cap` → `cap()`, 그리고 `Ptr.+`. 호출 4회.

## 결정

`src/builtins/core.cy`에서 핫 경로의 보조 호출을 식으로 직접 쓴다. 의미는 바꾸지 않는다.

- 경계 검사 `idx.uge(n)`을 `(as[r64] idx) >= (as[r64] n)`로 바꾼다. `Raw` 비교는 sema가 `.uge` 명령으로 내린다. 대상은
  `Buffer` · `Slice` · `Span` · `ArrayStore` · `Array` · `PartialVector` · `PtrSpan`의 인덱스 함수와 `str.rune_at` ·
  `str.next`다.
- 주소 계산 `p + idx`(`Ptr.+` 호출)를 `*p[idx]`로 바꾼다. `Ptr.@index_addr`는 `#[reserve]`라 명령으로 내려간다. 대상은
  `Buffer` · `Slice` · `Array`의 `@index_addr`와 `Array.append`다.
- `Array.append`는 `length >= cap`일 때만 `ensure_cap`을 부른다. cap은 `header && ~(3 << 62)`를 직접 쓴다.
- `Array.next`는 `self[idx.*]`(`@index` 호출) 대신 `self.buf[i]`를 읽는다. 범위 검사를 `==`에서 `>=`(부호 없는 비교)로
  바꿔 경계를 넘는 인덱스에도 `none`을 돌려준다.

결과(ReleaseSafe): append 39 → 29 ms, `for arr` 50 → 30 ms, `arr[i]` 29 → 17 ms.

## 처음에 뺐다가 나중에 적용한 것

- `Span.@index_addr`의 `as[Ptr[T]] self.base + idx` → `*(as[Ptr[T]] self.base)[idx]`: 처음에는 Debug 빌드에서 'Retaining
  untracked heap object' panic이 나서 `uge`만 바꿨다. 원인은 `semaDeref`였고 고친 뒤 적용했다(아래 "포인터 역참조의
  주소").
- `Vector.@index_addr`의 `idx.uge(N)` → `(as[r64] idx) >= (as[r64] N)`: 처음에는 컴파일러가 'integer does not fit in
  destination type'으로 panic해 원래대로 두었다. 2026-11-04 재검토에서 panic이 없어 적용했다(아래 "재검토").

## 2단계: 상수 접기와 주소 계산 명령 (2026-11-01)

- 상수 접기(`src/sema_expr.zig` `fold_const_int`): 정수 이항 연산(`+ - * && || ~ << >>`)과 `~` 단항에서 피연산자가 모두
  `const64`이고 타입이 `int`나 `r64`이면 `const64` 하나로 바꾼다. `3 << 62`와 `~(...)`가 명령 4개에서 `const_64` 하나가
  됐다. `r64`는 wrap해 접는다. 다음은 접지 않는다.
  - 넘치는 `int`의 덧셈, 뺄셈, 곱셈. VM이 런타임에 넘침 panic을 내도록 남긴다(`add_ovf` 등과 같은 결과).
  - 시프트 양이 64 이상인 시프트. VM은 `& 0xff`로 자르므로 결과가 플랫폼에 따라 다를 수 있다.
  - 나눗셈과 나머지. 0으로 나누는 오류를 런타임에 남긴다.
  - 64비트가 아닌 타입. 리터럴이 `const8` · `const16` 등으로 오므로 대상에서 뺐다.
- `add_mul_i16`(`src/vm.c` `AddMulI16`): `dst = left + idx * scale`을 계산하는 명령이고, `scale`은 u16 즉시값이다.
  `Ptr[T]` 인덱싱(`sema_access.sema_ptr_index`)이 만드는 `add(p, mul(idx, const))`를 bc_gen `gen_add`가 이 명령 하나로
  내린다. 명령이 3개 → 1개로 줄었다. 주소 계산이라 wrap한다.
- `gen_add`는 오른쪽이 i16 범위 상수인 덧셈도 즉시값 명령으로 내린다. 전에는 `x + 1`이 `const_16s` + `add`였다. 넘치면
  panic하는 부호 있는 정수(`int`, `i32`)는 `add_i16_ovf`, 나머지는 `add_i16`이다.
- 새 opcode는 `CodeAddI16` 바로 뒤에 넣었다(`src/vm.h`). jump table(`JENTRY`, `src/vm.c`)이 enum 순서를 따르므로 두 곳을
  같이 고쳐야 한다.

opcode를 더하면 `src/bytecode.zig` 테스트의 opcode 수 검사도 함께 올린다.

결과(ReleaseSafe): append 29 → 23 ms, `for arr` 30 → 24 ms, `arr[i]` 17 → 15 ms. 벤치 전체(hyperfine)는 for가 70 → 58
ms(Lua 16 ms), heap이 47 → 39 ms(Lua 28.5 ms)이고, fib는 33 ms로 변화가 없다.

## 이어진 일

- 작은 함수의 인라인. 남은 비용의 대부분은 `@index_addr` · `next` · `append` 호출 자체(호출 · `chk_stk` · 인자 `mov` ·
  `ret`)였다. 2026-11-02에 bc_gen 단계의 leaf 함수 인라인으로 넣었다(`project_bc_inline.md`).

## 재검토 (2026-11-04)

- `Vector.@index_addr`의 `idx.uge(N)` → `(as[r64] idx) >= (as[r64] N)`: 이제 panic이 없어 적용했다. 당시의 "integer does
  not fit"은 `fold_const_int` 이전이거나 아래 Span 변경과 섞인 결과로 보인다. `Int.uge` 인라인 복사가 사라져 덤프 명령
  줄 수가 벤치마다 −464(약 −4.3%)이고 시간은 같다(for · heap ±0.2%).
- `Span.@index_addr`의 `as[Ptr[T]] self.base + idx` → `*(as[Ptr[T]] self.base)[idx]`: 처음에는 보류했다.
  `zig build test`(Debug, trace 켜짐)의 behavior 테스트 `functions/call_typed_param.cy`에서 `str.len()`이 깨진 헤더를
  읽어 "integer does not fit in destination type"으로 죽었기 때문이다. 2026-11-04 저녁에 원인을 찾아 적용했다(아래
  "포인터 역참조의 주소" 절).

## 포인터 역참조의 주소 (2026-11-04)

재현은 Debug(trace 켜짐) CLI로 `m := Map[str, int]{a: 123}` 한 줄이면 된다. ReleaseSafe CLI는 trace가 꺼져 있어 헤더
검사가 없을 뿐, 같은 코드가 돈다. 덤프를 비교하니 인라인된 `Span.@index_addr`가 원소의 주소를 돌려주지 않았다.
원소(`Pair[str, int]`, 32바이트)를 숨은 지역 변수 `_temp`에 `load_4w`로 복사하고, 그 임시의 주소를 돌려준 뒤 임시를
`dtor_str`로 해제했다. retain 없는 복사를 해제하니 Map이 소유한 키 문자열이 풀려 헤더가 깨진다.

원인은 sema다. `p[i]`(포인터 인덱스)는 `sema_access.sema_ptr_index`가 포인터 산술을 만들고 `sema_expr.semaDeref`가
`.deref`로 감싼다. 그런데 `semaDeref`가 `res.addressable = ptr.addressable`로 두었다. 그래서 포인터 식이 지역 변수나
필드가 아니면(`as[Ptr[T]] self.base`는 bitcast) 역참조 결과가 "주소 없는 값"으로 분류됐다.
`*expr`(`sema_expr.semaPtrOrType`)은 `sema_move.semaEnsureAddressable`로 그런 값을 `_temp`에 복사한 뒤 주소를 잡는다.
`PtrSpan.@index_addr`의 `*self.ptr[idx]`는 `self.ptr`이 필드라 addressable이어서 같은 문제가 안 보였다.

역참조는 항상 addressable이다. 그 주소가 포인터 값 자체이고, bc_gen `genAddressOf2`의 `.deref` 분기도 포인터 식을 그대로
생성한다. 그래서 `semaDeref`가 `res.addressable = true`를 두도록 고쳤다. 사용자 코드에서도 `*(as[Ptr[T]] addr)[0]`처럼
bitcast나 호출 결과인 포인터를 인덱스한 뒤 주소를 잡으면 같은 복사와 이중 해제가 났다.

회귀 테스트는 `src/test/types/pointers.cy` 끝에 있다. 임시 복사본이면 주소가 다르고 `n` 쓰기가 원본에 반영되지 않는
것으로 가려낸다. 고친 뒤 Span 변경을 적용하니 `Ptr[T].+` 함수와 지점마다 `mov` 하나가 사라진다(s1 덤프 기준 funcs 49 →
48).
