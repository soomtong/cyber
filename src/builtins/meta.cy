--| Accesses the field of `rec` whose name is the string `field`.
#[bind] fn access(rec Code, field EvalStr) -> Any

--| Returns whether a build flag is set.
#[bind] fn build_flag(name str) -> bool

#[bind] fn build_mode() -> BuildMode

--| Returns a build option's value.
#[bind] fn build_option(name str) -> ?str

--| Returns the tag of a choice value.
#[bind] fn choice_tag(choice %T) -> T.Tag

--| Returns the CPU architecture that the current build targets.
#[bind] fn cpu() -> EvalStr

--| Returns the version of the Cyber compiler.
#[bind] fn full_version() -> EvalStr

#[bind] fn dump_frame()

--| Returns the endianness of the current architecture.
#[bind] fn endian() -> Endian

#[bind] fn enum_case(enum_value %T) -> EnumCase

#[bind] fn enum_int_values(%T type) -> EvalBuffer[int]

#[bind] fn enum_name_eval(enum_value %T) -> EvalStr

fn enum_name(enum_value %T) -> str:
    -- if meta.is_inline_eval():

    -- TODO: Use a LUT.
    switch enum_value:
        #for enum_values(T) |Tag|:
            case Tag:
                return #{enum_case(Tag).name}

#[bind] fn enum_values(%T type) -> EvalBuffer[T]

--| Ends a local without calling the `@deinit` of its type. Its members are deinitialized. For a `sink` method
--| that takes over what `self` manages by hand, such as a raw pointer or a handle.
#[bind] fn consume(a Code)

--| Returns the case of the enum `T` that has the integer value `val`, or an error when there is none.
fn enum_from_int(%T type, val int) -> EnumValueError!T:
    return @intToEnumResult(T, val)

--| Raises a compile error with the message `msg`.
#[bind] fn error(msg EvalStr) -> never

--| Equivalent to the compile-time expression `#{}`.
#[bind] fn eval(code Code) -> Any

--| For debugging. Returns the current event ID.
#[bind] fn event() -> int

#[bind]
fn get_closure_data(func Ptr[void]) -> ?Ptr[ClosureData]:
    kind := (as[Ptr[int]] func).*
    if kind == 2:
        return as[Ptr[ClosureData]](as[int] func + 8)
    else:
        return none

--| Returns whether a type has a `name` declaration.
#[bind] fn has_decl(parent Code, name EvalStr) -> bool

--| Returns whether the field `name` of the struct `T` has a default value (`x int = 3`).
#[bind] fn has_field_default(T type, name EvalStr) -> bool

--| Returns the default value of the field `name` of the struct `T`. The default is evaluated where this function is
--| called, as in a struct literal that leaves out the field. A field without a default value is a compile error.
#[bind] fn field_default(T Code, name EvalStr) -> Any

#[bind] fn init_choice(%T type, Tag T.Tag, payload Code) -> T

--| Equivalent to the default `T{}` initializer, even when `T` declares `@init_record`. Use it in `@init_sequence` and
--| `@init_record` to make the value.
#[bind] fn init_type(%T type, init Code) -> T

#[bind] fn is_inline_eval() -> bool

--| Returns whether an option or a reference to an option is `none`.
#[bind] fn is_none(option Code) -> bool

#[bind] fn is_result_error(result Code) -> bool

--| Whether source is being compiled for the VM.
#[bind] fn is_vm_target() -> bool

--| Loads a file at compile time. `path` is relative to the directory of the main source file, and the file must be
--| under that directory. The call is a compile error when the host sets `deny_ffi`.
#[bind] fn load(path str) -> EvalStr

--| Logs `x` to stderr at compile-time.
#[bind] fn log(x %T)

#[bind] fn mod_uri() -> EvalStr

type StructConfig:
    tuple bool = false

--| Creates a new `struct` type.
--| `StructField.offset` is ignored when computing field offsets.
#[bind] fn new_struct(init [%N]StructField, config StructConfig) -> type

--| Returns whether the current statement is reachable.
#[bind] fn reachable() -> bool

#[bind] fn stack_trace() -> str

--| Returns the operating system that the current build targets.
#[bind] fn system() -> SystemKind

--| Whether the compiler was built with `Trace`.
#[bind] fn trace_enabled() -> bool

--| Returns the pointer width of the target architecture, in bits.
#[bind] fn pointer_width() -> int

#[bind, unsafe]
fn access_choice_case(choice %T, %Tag T.Tag) -> CasePayload[T, Tag]

--| Unwraps an option type without runtime checks.
#[bind, unsafe]
fn access_option_payload(opt ?%T) -> T

#[bind, unsafe]
fn access_result_payload(res !%T) -> T

#[bind, unsafe]
fn access_result_error(res !%T) -> error

-- TODO: These should be enabled by the trace flag.
#[bind] fn trace_retains() -> int
#[bind] fn trace_releases() -> int

--| Raise compile-time error.
#[consteval]
fn unsupported() -> never:
    error('unsupported')

type BorrowInfo:
    child type

type BuildMode enum:
    case debug
    case release

#[bind] type CasePayload[ChoiceT Any, const Tag ChoiceT.Tag] = _

type ChoiceCase:
    name EvalStr
    type type

type ChoiceInfo:
    name  ?EvalStr
    cases EvalBuffer[ChoiceCase]

#[bind] type Code _

type CStructInfo:
    name   ?EvalStr
    fields EvalBuffer[StructField]

type CUnionCase:
    name EvalStr
    type type

type CUnionInfo:
    name  ?EvalStr
    cases EvalBuffer[CUnionCase]

type EnumCase:
    name EvalStr

type EnumInfo:
    name  ?EvalStr
    cases EvalBuffer[EnumCase]

type VectorInfo:
    len  int
    elem type

type FloatInfo:
    bits int

type FuncInfo:
    kind   FuncKind
    params EvalBuffer[FuncParam]
    ret    type

type FuncKind enum:
    case ptr
    case union
    case sym

type FuncParam:
    type type

type IntInfo:
    bits   int

type RawInfo:
    bits   int

type OptionInfo:
    child type

type PointerInfo:
    child type

type ResultInfo:
    child type

type StructField:
    name   EvalStr
    type   type
    offset int

    state_offset int

    --| Whether the field is declared with `-`. Only its module may use such a field.
    private bool = false

type StructInfo:
    name   ?EvalStr
    fields EvalBuffer[StructField]
    -- funcs  []funcsym_t

type BorrowTraitInfo:
    child type

type TraitInfo:
    name EvalStr
    -- funcs []funcsym_t

type RefTraitInfo:
    child type

type DynTraitInfo:
    child type

#[bind]
type type _

#[bind]
type PartialStructLayout _

#[bind]
fn (PartialStructLayout) is_field_active(state_offset int) -> bool

#[bind]
fn (PartialStructLayout) field_layout(state_offset int, state_len int) -> ?PartialStructLayout

#[bind]
fn type::@init(s str) -> type

#[bind]
fn type::field(T type, s str) -> StructField

#[bind]
fn type::fn_ret(T type) -> type

--| Returns a unique ID for this type.
#[bind]
fn type::id(T type) -> int

#[bind]
fn type::implements(T type, Trait type) -> bool

--| Returns info about a type.
#[bind]
fn type::info(T type) -> TypeInfo

--| Returns whether a type is an instance of a template.
#[bind]
fn type::is_instance_of(T type, Template Code) -> bool

--| Returns whether a type is copyable.
--| A type can be copyable if it does not implement `NoCopy` and contains members that are all copyable.
#[bind]
fn type::is_copyable(T type) -> bool

--| Returns whether the type is const eligible, which means that a constant can have this type.
#[bind]
fn type::is_const(T type) -> bool

--| Returns the type of an expression. 
#[bind]
fn type::of(expr Code) -> type

fn type::offset(T type, s str) -> int:
    return type.field(T, s).offset

#[bind]
fn type::struct_state_len(T type) -> int

--| Returns whether the type is managed.
--| Managed types either have a builtin destructor or a `@deinit` method.
#[bind]
fn type::managed(T type) -> bool

--| Returns whether a container of `T` values can run code of the program. It can when `T` or a field of `T` declares
--| `hash`, `text`, an operator or an `@` function such as `@deinit`. It also can when `T` is a function or a trait
--| value.
#[bind]
fn type::runs_script(T type) -> bool

--| Returns whether a function that takes a `T` by value runs code of the program (`@deinit`) when it drops the value.
--| Returns false for a reference (`^T`), because the caller keeps it.
#[bind]
fn type::drops_script(T type) -> bool

#[bind]
fn type::name(T type) -> EvalStr

--| Returns the runtime type name. This is only available in trace mode.
#[bind]
fn type::name_rt(id int) -> str

--| Returns the number of bytes that the type occupies.
#[bind]
fn type::size(T type) -> int

type TypeInfo enum:
    case int         IntInfo
    case raw         RawInfo
    case vector      VectorInfo
    case partial_vector VectorInfo
    case bool        void
    case choice      ChoiceInfo
    case enum        EnumInfo
    case error       void
    case float       FloatInfo
    case func        FuncInfo
    case result      ResultInfo
    case option      OptionInfo
    case ptr         PointerInfo
    case ref         PointerInfo
    case borrow      BorrowInfo
    case struct      StructInfo
    case cstruct     CStructInfo
    case cunion      CUnionInfo
    case trait       TraitInfo
    case borrow_trait BorrowTraitInfo
    case ref_trait   RefTraitInfo
    case dyn_trait   DynTraitInfo
    case type        void
    case void        void
    case never       void

type FnParamsTuple[Sig FuncSig] const:
    num_params := Sig.num_params()
    fields := [num_params]meta.StructField({name: '', type: void, offset: 0, state_offset: 0})
    for 0..Sig.num_params() |i|:
        param := Sig.param_at(i)
        fields[i] = {
            name: 'p' + str(i),
            type: param.type,
            offset: 0,
            state_offset: 0,
        }
    return meta.new_struct(fields, {tuple: true})

--| Returns whether a borrow into a `T` is marked at runtime and a write of a `T` is checked against the marks. A
--| managed type is, and so is a type that holds in place an enum with payloads, an option or a result whose payload is
--| not plain data: a function, a pointer, a borrow or another case.
#[bind]
fn type::borrow_marked(T type) -> bool
