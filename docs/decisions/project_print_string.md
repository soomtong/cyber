# `print` · `%{}`의 복합 값 표시

작성일 2026-11-04.

## 배경

`print` · `eprint` · `log` · 문자열 보간 `%{}` · `str.fmt`는 모두 core.cy의 `to_print_string(x %T)`를 거친다. 이 함수는
기본 타입 · enum · option · 포인터만 다루고 나머지는 `type.name(T)`를 돌려줘서 `print(Point{x=1, y=2})`가 `Point`만 찍었고,
choice는 `Shape@circle{}`처럼 payload 없는 형식이었다. REPL 결과 포매터(`project_repl_result.md`)가 타입 레이아웃을 걸어
값을 펼치게 된 뒤 `print`만 뒤처져 있었다.

core.cy에는 깊은 덤프용 `dump_str`가 있지만 여러 줄 형식이고 필드 값 대신 타입 이름을 찍는 등(`x: int`) 손질이 필요해
`print`의 기준으로 삼지 않았다.

## 결정

- struct(튜플 struct 포함)는 타입 이름을 붙인 레코드 리터럴 모양 `Point{x=1, y=2}`. 제네릭 인스턴스는 `Pair[str, int]{k='a', v=1}`.
  Python의 dataclass · Rust의 `Debug`처럼 타입 이름을 함께 보여 어떤 값인지 알 수 있게 했다.
- choice는 `Shape.circle(5)` · `Shape.rect(Point{x=1, y=2})`, payload가 `void`면 `Shape.empty`. REPL 포매터 · `dump_str`와
  같은 모양이고 `Shape@circle{}` 형식은 버렸다(문서 · 테스트에 참조 없음).
- Slice · Vector는 `{1, 2, 3}`. 시퀀스는 다른 언어처럼 타입 이름을 생략한다. REPL 포매터와 같다.
- 중첩된 문자열은 `{'a', 'b'}` · `Named{name='rex'}`처럼 따옴표를 유지한다. 최상위 `print('abc')`는 여전히 `abc`.
  이를 위해 `to_elem_string(x %T)`(비공개)을 두어 `str`과 `?str`만 따옴표를 붙이고 나머지는 `to_print_string`에 넘긴다.
- `^T`는 `^Point`처럼 타입 이름 그대로(순환 참조 · 중복 캐시 문제, 기존 테스트 `objects.cy`가 이 형식을 기대). `Ptr[T]`는 주소.
  단 `Display`를 구현한 타입은 `^T` · `&T`도 안쪽의 `text()`를 쓴다(`project_display_trait.md`). 이 규칙은 `Display`가 아닌 타입에만 해당한다.
- `Display`를 구현한 타입은 `to_print_string`에서 기본 타입 다음, Slice · struct · choice 앞의 `type.implements(T, Display)` 갈래가
  먼저 잡아 `x.text()`를 돌려준다. 위의 레코드 · choice 꼴은 `Display`가 아닌 타입의 표시다.
- 깊이 제한은 없다. 값 타입은 순환할 수 없고 ref는 펼치지 않으므로 끝난다.

`Map` · `Array`는 `NoCopy`라 `print(m)`에 넘기면 값이 이동한다(0.4.17부터, 이후 `m`을 쓰면 '`m` was moved at ...').
찍히는 글은 빌림과 같다(아래 "값으로 넘긴 `Map` · `Array` 표시" 절).

## 구현

`src/builtins/core.cy` `to_print_string`: `type.is_instance_of(T, Slice)` 분기가 `for x |elem|`로 원소를 모으고,
`#switch type.info(T)`에 `.choice`(`switch meta.choice_tag(x)` 안에서 `#for meta.enum_values(T.Tag)`로 case를 펼치고
`#if meta.CasePayload[T, Tag] != void`일 때만 `meta.access_choice_case`로 payload를 꺼냄) · `.struct |info|`
(`info.fields`를 `#for`로 돌며 `meta.access(x, #{field.name})`) · `.vector |info|`(`for 0..#{info.len}`)를 더했다.
원소 문자열은 `[]str`에 모아 `join(', ')`한다.

테스트는 `src/test/modules/core.cy`의 `to_print_string()` 절(struct · 튜플 struct · 보간 · choice 세 형태 · Slice · Vector ·
option 원소 · 중첩 struct). 문서는 `docs/docs.md` "String interpolation." 절.

## `dump` · `dump_str` 손질

2026-11-04. 깊은 덤프용 `dump_str(val &%T, indent int)`는 기본 타입 분기가 없어 struct 필드를 `x: int`처럼 타입 이름으로 찍었고,
`.vector` 분기는 `children += dump(val[i])`로 `void`를 더해 `dump([3]int{...})`가 컴파일 오류였다. `dump(val %T)`의 `move val`은
`^T` 인자에서 "Cannot move a reference parameter"였다. 학습 문서 `docs/study/10-findings-register.md` F-75에 적혀 있던 문제다.

- 기본 타입 · enum · 포인터 · 함수 등 다른 분기가 없는 타입은 `to_print_string(val.*)`로 `print`와 같은 값(`1` · `true` · `error.Foo`).
  문자열은 `'abc'`로 따옴표 유지(이전 `str 'abc'`).
- struct는 `Point{\n  x: 1\n  y: 2\n}`처럼 한 줄에 필드 하나(이전 형식 유지, 값만 바뀜). 필드가 없으면 `T{}`.
- option은 `none` 아니면 payload를 같은 들여쓰기로(이전 `?int(none)` · `?` 접두어 삭제, `print`와 같음).
- choice는 `Shape.circle(5)` · `Shape.rect(Point{\n  x: 1\n  y: 2\n})`, payload `void`면 `Shape.empty`(이전 `Shape.empty(void)`).
- Slice · Vector는 `[]int{\n  1\n  2\n}` · `[3]int{...}`처럼 타입 이름을 붙이고 한 줄에 원소 하나. 비어 있으면 `[]int{}` · `[0]int{}`.
  `print`의 `{1, 2}`와 달리 타입 이름을 두는 것은 덤프가 타입 확인 용도이기 때문이다(이전 Slice는 `[]int(3)`으로 길이만).
- `^T`는 타입 이름 그대로(중복 캐시 없음), `dump`는 `dump_str(&val, 0)`로 빌려 `^T` 인자도 받는다.
- `Map` · `HashMap`은 `Map[str, int]{\n  'a': 1\n}`, `Array` · `ArrayStore`는 `Array[int]{\n  1\n}`. 값(`dump(m)`, 이동)이든
  빌림(`dump(&m)`)이든 같다(아래 절).

테스트는 `src/test/modules/core.cy`의 `dump_str()` 절 네 묶음, 문서는 `docs/docs.md` "String interpolation." 절 끝.

## 빌림으로 넘긴 `Map` · `Array` 표시

2026-11-04. 당시 `print(m)` · `dump(m)`은 값 매개변수 복사 단계에서 'Cannot copy `Map[str, int]`'였다. `print`가 `&%T`를 받게
하는 대신, 이미 되는 `print(&m)`(`type.info(T)`가 `.borrow`, 이전에는 `&Map[str, int]`라는 타입 이름만 찍음)에 분기를 두었다.

- `Map` · `HashMap`은 `{'a': 1}`(REPL 포매터와 같은 모양, 키 · 값은 `to_elem_string`), `Array` · `ArrayStore`는 `{1, 2}`(Slice와 같음),
  그 밖의 빌림은 빌린 값 그대로(`print(&p)` → `Point{x=1, y=2}`, `print(&s)` → `abc`).
- `dump_str`은 `Map[str, int]{\n  'a': 1\n}` · `Array[int]{\n  1\n  2\n}`처럼 타입 이름을 붙이고 한 줄에 항목 하나,
  비어 있으면 `Map[str, int]{}`.
- 메서드 호출은 빌림을 한 단계만 벗기므로(`val &&Map`에서 `val.size()`는 'Can not find the symbol `size` in `&&Map`') 빌림을
  벗긴 뒤 다룬다. `for x.* |entry|`는 빌린 값을 복사하지 않고 돈다. `for x |e|`는 `&&Map`이라 `iterator` 매칭 실패.
- Map 순서는 해시 슬롯 순서라 테스트는 항목 하나짜리만 쓴다.

## 값으로 넘긴 `Map` · `Array` 표시

2026-11-29. 0.4.17부터 복사할 수 없는 지역 변수를 값으로 넘기면 이동하므로 `print(m)`이 컴파일되는데, `{'a': 1}` 대신
`Map[str, int]{base=HashMap[...]{meta=@0x..., _keys=@0x..., vals=@0x..., len=1, nvac=5, cap=8}}`처럼 내부 필드와 포인터를
찍었다. `print(a)`는 `Array[int]{buf=@0x..., length=1, header=8}`, `'%{m}'`도 같고, `dump(m)`은 `base: HashMap...`을 펼쳤다.
`Map` 분기가 `.borrow` 안에만 있어서 값은 `type.info(T)`가 `.struct`인 일반 레코드 분기로 갔기 때문이다. 같은 이유로
`Bag{items Array[int], names Map[str, int]}`의 필드, `?Array[int]`의 payload도 내부를 찍었고, `print(&bag)` ·
`print(&Array[Map[str, int]])` · `dump(&Array[Map[str, int]])`은 빌림을 벗겨 복사하다 'Cannot copy `Bag`, type member implements
`NoCopy`.'였다.

- 이동은 언어 동작이라 그대로 두고, 글만 빌림과 같게 했다. 값이든 빌림이든, 레코드 필드 · option payload · `Array`
  원소 안이든 `Map` · `HashMap`은 항목, `Array` · `ArrayStore`는 원소를 찍는다. `^Map[K, V]`는 다른 ref처럼 `^Map[str, int]`.
- `to_print_string`: 기본 타입 · `str` · `Display` · Slice 분기 뒤, `#switch` 앞에 `#else !type.is_copyable(T)`를 두어 복사할
  수 없는 값을 빌려 비공개 `to_borrowed_string(x &%T)`로 넘긴다. 분기는 모두 컴파일 시간이라 문자열 · 숫자 경로는 그대로다.
  `.borrow` 분기는 `info.child`가 복사 가능하면 이전처럼 `to_print_string(x.*)`, 아니면 `to_borrowed_string(x)`.
- `to_borrowed_string`: `Display`면 `text()`, `Map` · `HashMap`은 `for x.* |entry|`, `Array`는 `0..x.len()`을 `&x[i]`로 빌려 돌고
  (원소가 `Map`이어도 복사 없음), `ArrayStore`는 `@index_addr`가 없어 이전처럼 `for x.* |elem|`. option은 `meta.is_none` ·
  `&meta.access_option_payload(x.*)`, choice는 `&meta.access_choice_case(x.*, Tag)`, struct는 `&meta.access(x, field)`로 빌린다.
  각 부분은 `to_borrowed_elem_string`이 복사 가능하면 `to_elem_string(x.*)`(따옴표 규칙 유지), 아니면 다시 `to_borrowed_string`.
- `dump_str`: `Map` · `Array` 분기를 `.borrow`에서 `T` 자체 검사로 옮겨 `#switch`(레코드 분기) 앞에 두었다. `.borrow`는
  `dump_str(val.*, indent)`로 한 단계 벗겨 같은 분기에 닿는다. `dump(m)`과 `dump(&m)`이 같은 글이다.
- 원소가 `NoCopy`인 vector(`[2]Array[int]`)는 `type.is_copyable`이 true를 돌려(원소의 `no_copy`가 vector로 전파되지 않음,
  `w := v`도 컴파일됨) 이 경로를 타지 않고 'Cannot copy `Array[int]`'가 난다. 별개 결함이라 여기서 고치지 않았다.
- `Map[K, V]`는 `V Copyable` 제약이라 `Map[str, Array[int]]`는 만들 수 없다. 중첩은 `Array[Map[str, int]]`로 확인했다.

테스트는 `src/test/modules/core.cy`의 `to_print_string()` · `dump_str()` 절 끝 묶음(빌림 · 값), 문서는 `docs/docs.md`
"String interpolation." 절.
