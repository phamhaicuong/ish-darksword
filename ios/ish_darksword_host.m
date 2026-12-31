#import "DarkSwordBridge.h"
#include "../ish-patch/ish_darksword_dev.h"
#include <string.h>

int ds_host_activate(void) {
    NSError *err = nil;
    BOOL ok = [[DarkSwordManager shared] activateWithError:&err];
    return ok ? 0 : -1;
}

int ds_host_unsandbox(void) {
    return [[DarkSwordManager shared] unsandboxCurrentProcess] ? 0 : -1;
}

int ds_host_kread64(uint64_t kaddr, uint64_t *val_out) {
    if (!val_out) return -1;
    return [[DarkSwordManager shared] kread64:kaddr valueOut:val_out] ? 0 : -1;
}

int ds_host_kwrite64(uint64_t kaddr, uint64_t val) {
    return [[DarkSwordManager shared] kwrite64:kaddr value:val] ? 0 : -1;
}

size_t ds_host_status_json(char *buf, size_t max_len) {
    if (!buf || max_len == 0) return 0;
    NSString *json = [[DarkSwordManager shared] statusJSON];
    const char *utf8 = [json UTF8String];
    if (!utf8) return 0;
    size_t len = strnlen(utf8, max_len - 1);
    memcpy(buf, utf8, len);
    buf[len] = '\0';
    return len;
}
