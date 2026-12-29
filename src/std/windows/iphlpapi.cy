use c
use meta

--| Windows iphlpapi.dll (IP Helper) bindings, for the `net` module.

#c.include('<winsock2.h>')
#c.include('<iphlpapi.h>')

#if meta.is_vm_target():
    #c.bind_lib('iphlpapi.dll')

--| The room for a name, `IF_MAX_STRING_SIZE` and a zero.
const NameSize = 257

#[extern]
fn if_indextoname(index r32, name Ptr[byte]) -> Ptr[byte]
