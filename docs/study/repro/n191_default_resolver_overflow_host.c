// N-191: `n191 5000`이 panic 대신 컴파일 오류로 끝나야 한다. 기본 resolver가 4096바이트 버퍼의 크기를 보지 않는다.
// cc -I src/include n191_default_resolver_overflow_host.c zig-out/lib/libcyber.a -framework CoreFoundation -framework CoreServices
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "cyber.h"
int main(int argc, char** argv) {
    size_t n = (size_t)atoi(argv[1]);
    char* src = malloc(n + 64);
    int k = sprintf(src, "use x '");
    memset(src + k, 'A', n);
    strcpy(src + k + n, "'\nprint(1)\n");
    CLVM* vm = cl_vm_init();
    CLEvalResult res;
    CLResultCode code = cl_vm_eval(vm, (CLBytes){ .ptr = src, .len = strlen(src) }, &res);
    printf("n=%zu code=%d\n", n, (int)code);
    fflush(stdout);
    return 0;
}
