# enum · choice의 `with Trait` (2026-11-28)

상태: 구현됨. 사용자 결정(2026-11-28): Coin Flip Simulation 예제에서 막힌 뒤 "지금 넣음"(권고), "ok to go".

## 계기

`examples/coin_flip.cy`가 결과를 `type Side enum: case heads, case tails`로 두고 `Display`(`project_display_trait.md`)로
`H T H`를 찍으려 했다. 그러나 `with`는 struct(와 파싱만 하는 C union)에서만 받았다. enum 본문의 `with Display`는
'Expected case keyword.'였다.

## 비교

- Rust: `impl Trait for Enum`은 struct와 같다. 구현은 타입 선언 밖에 둔다.
- Swift: `enum Side: CustomStringConvertible`. 선언 머리에 프로토콜을 적는다.
- Zig: enum · union에도 메서드를 둘 수 있고 `format`은 구조적이다.
- Nim: `$` proc 오버로드라 타입 종류를 가리지 않는다.

## 결정

1. enum과 choice(payload 있는 enum, 템플릿 enum 포함)는 struct처럼 본문 첫머리의 `with Trait` 줄로 trait을 구현한다.
   구현 검사, default method, `type.implements`, 템플릿 제약, `^Dyn[T]` · `&Dyn[T]`가 struct와 같다.
2. `with`는 케이스 앞에만 온다. 케이스 뒤에 오면 'A `with` line comes before the cases of an enum.' 오류다. struct가
   `with`를 필드 앞에 두는 것과 같다.
3. choice의 `Tag` enum에는 케이스만 있고 trait은 없다(`type.implements(Shape.Tag, Display)`는 `false`).
4. payload 없는 enum의 `with NoCopy`는 오류다: 'An enum without payloads cannot implement `NoCopy`: each use of a case
   copies it.'. 케이스(`Side.heads`)는 상수라 쓸 때마다 복사되므로 어떤 쓰임도 'Cannot copy'였다. choice는 payload가
   자원일 수 있어 받는다.

## 구현

- `src/ast.zig` `EnumDecl.impls`, `src/parser.zig` `parseEnumDecl`(struct의 `parseImplDecls`를 쓴다),
  `src/builtins/cy.cy` `EnumDecl`(레이아웃).
- `src/types.zig`: `Enum` · `Choice`의 `impls_ptr` · `impls_len`, `Type.impls()` · `Type.implementsTrait()`,
  `freeImpls`.
- `src/sema_type.zig`: `resolve_enum_type` · `resolve_choice_type`가 `resolve_type_impls`를 부른다. `implements`가 enum
  · choice를 본다.
- impl을 쓰는 다음 코드가 `struct_t`만 받던 한정을 풀었다: `compiler.resolveImplFuncs`(`implTraitNode`) ·
  `hasFailedImpl`, `bc_emit.reserveVtables` · `fillVtables`, `global_init.collectIndirectTargets`, `sema_lit`의 `Dyn`
  변환.
- tree-sitter 문법(cyber.nvim)은 타입 본문에서 field · case · `with`를 순서 없이 받으므로 고칠 것이 없었다.
  `cyber fmt`는 그대로 둔다.
- 테스트는 `src/test/types/trait_enum.cy`와 오류 셋(`trait_enum_missing_error` · `trait_enum_after_case_error` ·
  `trait_enum_no_copy_error`)이다. 매뉴얼은 "Traits." 절이다.
