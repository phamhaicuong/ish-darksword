#ifndef ISH_DARKSWORD_DEV_H
#define ISH_DARKSWORD_DEV_H

#include <stdint.h>
#include <stddef.h>

// iSH virtual device integration header (link into libish / fs/dev.c)
// Exposes /dev/darksword inside the emulated Alpine Linux userland.

struct ds_ioctl_rw {
    uint64_t kaddr;
    uint64_t value;
};

#define DS_IOCTL_ACTIVATE   0x44530001
#define DS_IOCTL_UNSANDBOX  0x44530002
#define DS_IOCTL_KREAD64    0x44530003
#define DS_IOCTL_KWRITE64   0x44530004

// Implemented in Objective-C bridge (ish_darksword_host.m)
int ds_host_activate(void);
int ds_host_unsandbox(void);
int ds_host_kread64(uint64_t kaddr, uint64_t *val_out);
int ds_host_kwrite64(uint64_t kaddr, uint64_t val);
size_t ds_host_status_json(char *buf, size_t max_len);

#endif
