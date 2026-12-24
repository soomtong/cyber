# 스택 이동 때의 스택 포인터 패치 구멍 (2026-11-08, F-10)

## 배경

VM 스택은 `Value[]` 하나이고 `growStackAuto`가 1.5배로 재할당한다. `alloc.resize`가 제자리에서 실패하면 새 배열로
복사한다. 그러면 슬롯 안의 "스택 안을 가리키는 포인터"(`&x` borrow, `[&]T` 등 `is_stack_ptr()` 타입)를 새 주소로 고쳐
써야 한다.

고치는 일은 두 단계로 나뉜다. bc_gen은 호출 지점마다 현재 proc의 포인터 레지스터 비트집합(`ptr_layouts`)을 `ptr_table`에
남긴다(`push_site_ptr_layout`). `growStackPrecise`는 프레임을 거슬러 올라가며 각 프레임의 호출 지점 pc로 레이아웃을 찾아
`patch_frame_ptrs`로 고친다. 그런데 두 군데가 빠져 있었다(발견 이슈 F-10).

- 걷기 루프가 `while (frame.frame_type() != .init)`이라 main 프레임(fp 0)에 닿으면 패치 없이 끝났다. main의 `p := &x`가
  깊은 호출 뒤 해제된 옛 스택을 읽었다(`0xAAAAAAAAAAAAAAAA`).
- `ptr_table` 항목은 `pushCall`(`call` · `call_host`)과 `gen_next` · `gen_end`(`a2236c78`)만 올렸다. `call_ptr` ·
  `call_union` · `call_trait`로 부른 호출이 스택을 키우면 호출자 프레임의 포인터(borrow 매개변수 포함)가 그대로였다.

## 결정

`c94f1569`.

- `growStackPrecise`의 루프를 `while (true)`로 바꾸고, 레이아웃 패치를 먼저 한 뒤 `.init`이면 끝낸다. pc가 null인
  프레임(호스트에서 들어온 경우)은 레이아웃 조회를 건너뛴다.
- `gen_call_ptr` · `gen_call_union` · `gen_call_trait`가 명령을 낸 pc로 `push_site_ptr_layout`을 부른다. 레이아웃은
  `reserve_reg`가 잡은 모든 레지스터(인자 임시 포함)를 덮으므로, `f(&x)`처럼 인자로 넘긴 borrow도 호출자 레이아웃에서
  고쳐진다.
- extern 함수 포인터 호출(`genCallExternPtr`, `call_host`)은 레이아웃을 남기지 않는다. C 코드 자체는 VM 스택을 키우지
  않기 때문이다. 다만 C에서 스크립트 함수를 다시 부르는 경로가 있다. `#[extern]` 바인딩이 만드는 래퍼(`src/cgen.zig`
  `genExternToVmFunc`)가 `host_call_func`(`cgen.zig`, TCC에 등록은 `src/builtins/c.zig`)를 거쳐
  `Thread.callFunc2`(`src/thread.zig`)로 VM을 다시 돌린다. 그 안의 호출이 스택을 키우면 바깥 프레임도 걷게 된다(아래
  "남은 것").

## 검증

- behavior 테스트 `functions/stack_grow_ptr_patch.cy`는 다음 경우를 본다.
  - main 프레임의 `&x`와 `rec(20000)`.
  - 매 단계로 넘긴 `&int`를 바닥에서 읽기.
  - `Func[Fn1]`(`call_union`) · `Fn1`(`call_ptr`) · `&Dyn[Trait]`(`call_trait`)을 거친 깊은 호출 뒤의 `p.*`.
- 수정 전 CLI 재현은 main이 `-6148914691236517206`, 세 간접 호출이 모두 `-6148914691236497205`였다(기대 20043). 인자
  전달은 원래 정상이었다(20042).
- 재할당이 제자리 확장으로 끝나면 이동이 없어 구멍이 드러나지 않는다. 테스트는 macOS · Linux에서 20000 프레임이 이동을
  일으키는 것에 기댄다(옛 04장 §7.1과 같은 크기).

## wasm32의 4바이트 포인터 (2026-11-16, F-156)

- wasm32는 값 칸이 8바이트, 포인터가 4바이트라 구조체가 4바이트 필드 둘을 한 칸에 담는다(`Two{a &int, b &int}`는
  8바이트, `[3]&int`는 12바이트). 그런데 표시와 보정이 모두 이것을 몰랐다. 표시는 "포인터 필드는 8바이트 정렬"을 가정해
  오프셋 4의 포인터를 놓쳤고, 보정은 칸 전체를 덮어 같은 칸의 다른 필드를 지웠다.
- `PtrSlot`의 남는 비트를 `ptr_hi`로 썼다. `ptr`은 칸 전체(64비트) 또는 아래 4바이트, `ptr_hi`는 위 4바이트를 뜻한다.
  개수 세기(`gen_pop_locals` 등)는 `PtrSlot.any()`로 칸 단위로 센다.
- `mark_stack_ptr_bytes`는 바이트 오프셋을 따라가고 포인터 크기(`@sizeOf(usize)`, 바이트 코드는 컴파일한 곳에서 돈다)
  정렬로 판정한다. 태그가 있는 옵션 · result · choice는 태그가 8바이트라 늘 칸 경계에서 시작한다. 4바이트 원소 벡터는
  둘째 원소가 0을 세므로 원소를 다 본다.
- 보정은 32비트에서 해당 절반만 바꾸고 나머지 절반은 그대로 둔다. 나머지 절반은 다른 필드이거나 쓰레기다.
- 검증: native는 포인터가 8바이트라 변화가 없다. 수정 전 wasm은 `functions/packed_borrow_stack_grow.cy`에서 'Expected
  78, found 120'이었고, `concurrency/scope_block_borrow_cancel.cy`에서 trap이 났다.

## wasm32에서 절반마다 다른 case (2026-11-16, F-159)

- 칸의 아래 절반이 한 case의 포인터이고 위 절반이 다른 case의 포인터일 수 있다(`case one &int`,
  `case mix Mix{n i32, p Ptr[int]}`). 조건을 칸 단위로 합치면 `mix`에서 `n`이 보정된다. `PtrSlot`은 조건 한 벌(검사
  둘)뿐이라 절반별 조건을 담지 못했다.
- `PtrSlot.split`을 더했다. `back0`에서 1비트를 가져왔고 `max_back`은 14비트다. `split`이면 `back0`의 태그 하나만 보고,
  아래 절반은 `tags0`, 위 절반은 `tags1`의 case에서 포인터다. 둘째 조건(`back1`)은 버린다. 더 많은 경우에 보정하는
  쪽이고, 값의 범위 검사는 그대로다.
- `merge_ptr_slots`는 두 표시를 다음과 같이 합친다.
  - 표시한 절반이 같으면 전과 같다(64비트는 늘 이쪽).
  - 절반이 다르고 조건이 같으면 한 구조체의 두 필드라 표시만 합친다.
  - 절반이 다르고 조건도 다르면 `split`이다. 같은 태그 아래가 아니면 조건 없이 합친다(전과 같은 대체 경로).
- 검증: wasm CLI(`zig build cli -Dtarget=wasm32-wasi`,
  `wasmtime run --dir=.::/ --dir=<repo>/zig-out/bin::/zig-out/bin`)로 탐침을 돌렸다.

## 취소 패드 (2026-11-16, F-158)

- 취소된 fiber의 패드는 위 프레임부터 돈다. 패드가 부른 `@deinit`이 스택을 옮기면 자기 패드를 기다리는 아래 프레임도
  보정돼야 한다. 그 패드의 `@deinit`이 borrow를 읽기 때문이다. 두 곳이 빠져 있었다.
  - `unwindFiber`가 반환 주소를 패드 시작으로 바꾼 프레임은 `ptr_table`에 없는 pc로 찾아졌다. 이제 패드 시작 pc에 지점의
    레이아웃을 기록한다(`gen_cancel_pads`의 `push_site_ptr_layout(c, pad_pc)`). 멈춘 fiber의 맨 위 프레임(`Fiber.pc`가
    패드 시작)도 같다.
  - 패드 안 호출 지점은 `num_ptr_locals = 0`에서 시작해 임시 레지스터가 포인터일 때만 기록됐다. 그것도 몸체 끝에 남은
    builder 내용으로 기록됐다. 이제 `CancelSite`가 지점의 builder와 `num_ptr_locals`를 복사해 두고 패드 생성 전에
    되살린다.
- 패드를 같이 쓰는 조건(`cancel_sites_share_pad`)에 레이아웃이 같을 것을 더했다. 패드 시작의 레이아웃이 하나여야 하기
  때문이다.
- 검증: 수정 전 ReleaseSafe는 `concurrency/fiber_cancel_stack_grow.cy`에서 `0xAAAA…`(해제된 옛 스택)를 읽었다.

## 남은 것

- C 콜백으로 VM에 다시 들어간 뒤 스택이 옮겨질 때 그 바깥 프레임이 모두 보정되는지는 확인하지 않았다(재현하지 않은
  위험). 짚이는 곳은 셋이다.
  - `CALL_HOST`(`src/vm.c`)는 `t->c.pc`를 NULL로 두고 호스트 프레임을 연다. `callFunc2`는 콜백 프레임의 반환 pc로 로컬
    `end` 명령(`retPcPtr = &end`)을 넣는다. 둘 다 `ptr_table`에 없는 pc라 `growStackPrecise`의 걷기는 그 프레임에서
    레이아웃 조회를 건너뛴다(`if (pc)`).
  - `genCallExternPtr`(`src/bc_gen.zig`)의 `call_host` 지점에는 레이아웃이 없다. extern 함수 포인터를 부른 프레임의
    borrow는 그 C 코드가 콜백으로 스택을 키우면 고쳐지지 않을 수 있다.
  - 걷기가 호스트 프레임을 지나 호출자 프레임과 그 호출 지점 pc로 제대로 이어지는지 테스트가 없다.

  재현되면 `FrameInfo.prev_context`가 호출 지점 pc를 돌려주게 하고 `genCallExternPtr`에도 `push_site_ptr_layout`을
  붙이는 방식을 정해야 한다.

## `cunion` (2026-12-16, N-89)

- `mark_stack_ptr_bytes` · `may_hold_stack_ptr`에 `c_union` 분기가 없었다. 그래서 case에 담은 스택 주소(`R.p(&x)`)가
  스택 이동 뒤 옛 스택을 가리켰다(트리 · MIR 두 경로 같음).
- 활성 case를 알 수 없으므로 모든 case의 포인터 자리를 조건 없이 표시한다(choice는 태그 조건). 보정은 값이 옮겨진 범위
  안일 때만 일어나므로, 같은 자리의 정수 case는 그 범위의 값일 때만 바뀐다. C에서 포인터를 정수 case로 읽는 꼴이면
  오히려 맞는 값이다.
- 스택 주소 저장을 sema에서 거절하는 안은 `cunion`의 C 호환 용도(포인터 case)를 막으므로 택하지 않았다.
- 시험 `types/cunion_stack_grow.cy`는 지역 변수, `[2]Ptr` case, 구조체 필드, 매개변수, 정수 case 보존, 오프셋 8 포인터
  case를 본다. 벡터 · 옵션 · choice 안의 cunion과 중첩 cunion도 본다.
