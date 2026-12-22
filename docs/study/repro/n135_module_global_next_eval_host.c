// N-135: without a session, the heap global of an imported module after the eval that loaded it ended.
#include <stdio.h>
#include <string.h>
#include "cyber.h"
static bool loader(CLVM* vm, CLSym* mod, CLBytes uri, CLLoaderResult* res) {
    if (uri.len == 4 && memcmp(uri.ptr, "gmod", 4) == 0) {
        res->src = CL_BYTES("global names []str = {}\nfn add(s str) -> int:\n  names << s\n  return names.len()");
        return true;
    }
    return cl_default_loader(vm, mod, uri, res);
}
static void run(CLVM* vm, const char* src) {
    CLEvalResult res;
    CLResultCode c = cl_vm_eval(vm, CL_BYTES(src), &res);
    printf("code=%d", (int)c);
    if (c != CL_SUCCESS) { CLBytes s = cl_vm_error_summary(vm); printf(" %.*s", (int)(s.len > 200 ? 200 : s.len), s.ptr); cl_vm_freeb(vm, s); }
    printf("\n"); fflush(stdout);
}
int main(void) {
    CLVM* vm = cl_vm_init();
    cl_vm_set_loader(vm, loader);
    run(vm, "use gmod\nprint(gmod.add('x'))");
    run(vm, "use gmod\nprint(gmod.add('y'))");
    run(vm, "use gmod\nprint(gmod.add('z'))");
    cl_vm_reset(vm);
    run(vm, "use gmod\nprint(gmod.add('w'))");
    cl_vm_deinit(vm);
    return 0;
}
