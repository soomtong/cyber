# `meta.consume`은 멤버를 정리한다 [결정, 2026-12-27]

`meta.consume(x)`는 `x`의 타입에 붙은 `@deinit`만 건너뛴다. 멤버는 보통처럼 소멸시킨다.

## 까닭

- 전에는 지역 변수를 죽은 것으로 표시만 했다. `Array.as_buffer`처럼 멤버가 원시 포인터와 수뿐이면 맞지만, `str` 멤버가
  있으면 새었다. `s := self.s`는 복사라 원본이 남고, `@deinit`이 있는 타입은 `move self.s`를 막으므로 바르게 쓸 길이
  `self.s = ''`뿐이었다.
- `@deinit`이 손으로 관리하는 것(원시 포인터, 핸들)만 함수가 넘겨받는다. 나머지는 컴파일러가 소유를 안다.
- 멤버가 있는 타입의 `consume`을 오류로 막는 안은 버렸다. 원시 포인터와 `str` 이름을 함께 가진 타입이 쓸 수 없게 된다.

## 규칙

- `@deinit`이 없는 타입(`^T`, `str`, 옵션 포함)은 건너뛸 것이 없으므로 보통처럼 해제한다. Rust의 `mem::forget`처럼
  붙잡아 두는 용도가 아니다.
- 멤버를 해제하므로 멤버의 빌림이 남으면 해제된 메모리를 읽는다. 그래서 `move`의 검사를 그대로 쓴다. 한 분기에서만
  `consume`하는 것도 이때 바르게 됐다(전에는 다른 분기에서 새었다).
- 멤버 일부를 옮긴 값은 `move`처럼 'Cannot move a partially moved value.' 오류다. 그런 타입에는 `@deinit`이 없어
  `consume`이 필요 없다.

## 구현

- `core.cy`의 `@destruct_members`: 구조체와 choice의 멤버만 소멸시킨다. 관리형 멤버가 없으면 호출을 만들지 않는다.
- `sema_local.semaConsumeLocal`이 소멸을 넣고 `sema_move.semaEndLocal`로 지역 변수를 끝낸다. 호출한 쪽이 빌려 준
  매개변수는 끝내기만 한다.
- 멤버의 `@deinit`에서 멈춘 fiber를 취소해도 다시 소멸시키지 않는다(`cancel_pad_skip`, `isCancelKeepFunc`).
- 시험: `memory/consume_members.cy`, `consume_borrow_alive_error.cy`, `consume_use_after_error.cy`.

관련: [param_borrow](project_param_borrow.md)
