# 0.5.3 이후 변경 (미릴리스)

0.5.3(2026-11-29) 뒤 master에 들어간 변경을 커밋 순으로 모은다. 다음 릴리스 노트와 `docs/docs.md` 매뉴얼 갱신의 원본이다.
사용자에게 보이는 동작이 바뀌는 커밋은 여기에 바로 적고, 언어 규칙이면 `docs/docs.md`에도 같이 적는다.
전체 발견 이슈 표는 `docs/study/10-findings-register.md`, 컴파일러 한계의 결정은 `docs/decisions/project_compiler_limits.md`.

## private 필드를 가진 tuple의 위치 인자 초기화 (2026-11-30)

호환성: 깨지는 변경. 다른 모듈에서 컴파일되던 코드가 컴파일 오류가 된다.

- 다른 모듈의 tuple을 위치 인자로 만들면(`ids.Email{'nope'}`, `var e ids.Email = {'nope'}`, `type Email(-v str)`) private
  필드 검사를 건너뛰었다. 이름으로 만드는 `ids.Email{v='nope'}`만 오류였다. 이제 둘 다 'Can not access the private field `v` in
  `Email`. A symbol declared with `-` is only visible to the module that declares it.'다. 필드 하나를 private으로 감싼 tuple을
  모듈의 생성 함수(`Email.parse(s) -> ?Email`)로만 만들게 하는 newtype이 이제 우회되지 않는다. 그 모듈의 함수로 값을 만든다.

## tuple 필드의 `use` 임베딩 (2026-11-30)

- `type Wrap(b use Base)` · `type Name(v use str)`처럼 tuple 필드에 `use`를 붙이면 컴파일러가 'index out of bounds' panic으로
  죽었다. 이제 레코드 형태(`b use Base`)와 같이 임베딩한다: `Name{'abc'}.len()`은 3, `Wrap{Base{a=4}}.double()`은 8.


## struct `Map` 키, newtype 관용구 (2026-11-30)

branded type 검토(`docs/decisions/project_branded_types.md`)의 A안이다.

- `Map`이 struct 키를 받는다. 필드가 모두 기본 키 타입(`str`, 수, `bool`, enum, 참조, 그런 struct)이면 필드 해시를 섞는다.
  `==`가 필드를 비교하므로 같은 필드의 키는 한 항목이다. `type UserId(-v int)` 같은 newtype이 키가 된다(전에는 'Unsupported:
  UserId'). 타입이 `==`를 선언했으면 `fn (&T) hash() -> int`도 선언해야 하고 맵이 그것을 쓴다. `==`만 있으면 '`P` declares `==`
  but not `hash`, so two equal keys could hash apart. Declare `fn (&P) hash() -> int` too.'
- 키가 될 수 없는 타입의 오류가 'Unsupported: F' 대신 '`fn(int) -> int` can not be a `Map` key. A key is a `str`, a number, a
  `bool`, a `symbol`, an `error`, an enum, a reference or a struct of those. Consider `HashMap` with your own hash function.'다.
  슬라이스 키는 'Hashing a slice key is not supported: ...'.
- 매뉴얼에 "Newtypes." 절(필드 하나짜리 tuple, private 필드와 검사하는 생성 함수, `use` 임베딩)을 두었다.
