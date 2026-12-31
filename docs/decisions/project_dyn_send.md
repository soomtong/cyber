# 트레이트 객체 `^Dyn[T]`를 spawn한 스레드로 보내기

작성일 2026-12-31. 기준 HEAD `4e73ecd5`.

상태: 구현됨(2026-12-31). 관련 결정 `project_box_send.md`(박스 전송, 8번에서 `^Dyn`을 범위에서 뺐다),
`project_send_verify.md`(N-301, 사용자 `@send`의 검사), `project_lazy_hook_bodies.md`(타입으로 찾는 hook).

## 배경

`spawn`은 인자와 결과를 `@send`로 받는 스레드의 힙에 복사한다. 박스 `^T`는 `@send_box`가 새 객체로 보내고 전송 표로
공유를 지킨다. `^Dyn[T]`는 'Expected sendable'이다. 구체 타입을 컴파일 타임에 몰라 `@send`를 고를 수 없어서다.
플러그인 · 명령 표처럼 `Array[^Dyn[Handler]]`를 일꾼 스레드에 나눠 주는 스크립트가 이 때문에 막힌다.

## 사실

- `^Dyn[T]`는 16바이트 `TraitStruct{vtable, impl}`다(`core.cy`). `vtable`은 VM 전역 표(`vm.vtables`)의 번호이고
  (type, trait)마다 하나, 컴파일 때 채운다. 같은 VM의 어느 스레드에서도 그대로 쓸 수 있다.
- `impl`은 `^S` 박스 객체 그 자체다. 객체 머리의 type id가 S다.
- 만드는 곳은 `^S` → `^Dyn[T]` 변환 하나다(`sema_lit.zig`의 `.ref_trait`). 이때 `getDeinitObjFunc(S)`로 해제 hook을
  만들고 닿게 한다. 런타임은 `@getDeinitObject(obj)`가 type id로 hook을 찾아 부른다(`@destructBox`).
- core.cy에서 런타임 type id를 컴파일 타임 타입으로 바꿀 길이 없고, trait의 구현 타입을 모두 늘어놓는 meta도 없다.
- N-301의 검사(`@send_verify`)는 `^Dyn` 필드를 모른다. 첫 워드(vtable 번호)를 객체 포인터로 읽어, 번호가 0이면 원본
  객체의 공유를 놓친다.

## 결정

1. 타입으로 찾는 전송 hook을 둔다. `deinit_obj`와 같은 모양이다.
   - core.cy `@sendObject[S](mode int, dst Ptr[void], src Ptr[Ptr[void]], out Ptr[Ptr[void]])`.
     - mode 0은 `@send_box(S, dst, src)`로 보내고 복사본을 `out`에 `@ptr_init`한다.
     - mode 1은 검사(`@send_verify`)에서 payload를 훑는다.
   - `Type.send_obj`에 두고, 바인딩 `@getSendObject(obj)`가 type id로 찾는다.
   - S가 보낼 수 없는 타입이면 hook 본문이 panic한다: 'Expected sendable: `S`. A `^Dyn[T]` holds it, so `spawn` can
     send it only at runtime.'(문구는 구현에서 다듬는다).
2. 보내는 쪽 `@send`의 `.ref_trait`: `{vtable 그대로, impl: hook(0, dst, impl)}`. 전송 표의 키가 (객체, `type.id(S)`)라
   `^S`와 `^Dyn[T]`가 같은 객체를 가리키면 복사본도 하나다.
3. 검사 시점: `@sendable(^Dyn[T])`는 통과시키고, `@send_visit`에 `SendUser`를 더한다. 숨은 S에 사용자 `@send`가 있을 수
   있어서다. 그래서 `^Dyn`을 보내는 `spawn`은 N-301 검사를 돈다. 보낼 수 없는 S는 런타임 panic이다(1번). 컴파일 타임에
   막는 것은 전체 프로그램 분석이나 trait 제약 문법이 있어야 해 이번에는 하지 않는다.
4. 검사(`@send_verify`)에 `.ref_trait`을 더한다: `impl`을 `@send_mark`하고, 처음이면 hook(1)로 payload를 훑는다. N-301의
   구멍(4번째 사실)도 이것으로 닫는다.
5. 컴파일 비용: hook을 변환마다 닿게 하면 `^Dyn`을 쓰는 모든 프로그램이 S마다 `@send_box[S]`와 그 아래 `@send`를 만든다.
   그래서 늦게 닿게 한다.
   - 변환은 S에 `Type.dyn_obj`를 켜기만 한다.
   - `@send`의 `.ref_trait` 몸이 부르는 `@send_dyn`이 처음 닿으면(`ir.reach`) 적어 둔 S의 hook을 모두 닿게 한다. 그
     뒤의 변환은 바로 닿게 한다. 순서와 무관하게 `semaReachedFuncs`의 고정점이 마무리한다.
   - 구현: 변환은 `Type.dyn_obj`만 켠다(`sema.noteDynObj`). `semaReachedFuncs`가 `@send_dyn`이 닿은 것을 보면 그
     컴파일에서 한 번 모든 타입을 훑어 hook을 닿게 한다. 그 뒤의 변환은 바로 닿게 한다.
   - 잰 것(ReleaseSafe, 50회 중앙값): 변환마다 닿게 하면 `examples/shapes.cy` 12.18 → 12.46 ms, `calculator.cy`
     9.61 → 9.82 ms(약 2%). 늦게 닿게 하면 12.41 → 12.39, 9.73 → 9.82 ms로 잡음 안이다.
   - 한계: hook은 그 타입을 보내지 않아도 만든다. 그래서 `^Dyn`에 넣은 타입의 `@send`가 잘못되면(반환 타입이 다름)
     `spawn`이 `^Dyn`을 보내는 프로그램 전체가 컴파일 오류이고, 오류 위치는 core의 hook이다. 변환 위치를 남기면 chunk가
     사라진 뒤의 REPL에서 위험해 두지 않는다.
6. 결과 경로도 같은 `@send`라 따로 할 일이 없다. hook은 받는 스레드에서 돌고, vtable 번호는 그대로 쓴다.

## 택하지 않은 것

- vtable에 숨은 칸을 두는 방식. 보내기는 trait과 무관하고, 같은 S가 trait마다 칸을 가져야 한다.
- trait에 `with Sendable` 같은 제약을 요구하는 방식. 문법과 sema가 늘고, 구현 타입마다 검사가 필요한 것은 같다. 런타임
  panic으로 먼저 열고, 필요하면 덧붙인다.
- 클로저와 함께 하는 것. 캡처 환경은 별도 문제다(`project_planned_features.md`).

## 시험

- `^Dyn[T]` 인자와 결과, `Array[^Dyn[T]]`, 같은 객체를 `^S`와 `^Dyn[T]`로 함께 보내면 한 객체.
- 서로 다른 S 둘, S에 사용자 `@send`가 있는 경우, S가 보낼 수 없을 때 panic.
- 사용자 `@send`가 `^Dyn` 원본을 값에 넣으면 섞임 panic(N-301 구멍).
- 받은 쪽에서 메서드 호출, 해제, 누수 없음. Debug · ReleaseSafe.
