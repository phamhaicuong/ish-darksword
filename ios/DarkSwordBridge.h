#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, DSState) {
    DSStateIdle = 0,
    DSStateRunning,
    DSStateActive,
    DSStateUnsupported,
    DSStateFailed
};

typedef struct {
    uint64_t task_itk_space;
    uint64_t proc_pid;
    uint64_t proc_task;
    uint64_t proc_ucred;
    uint64_t ucred_cr_uid;
    uint64_t sandbox_slot;
} DSKernelOffsets;

@interface DarkSwordManager : NSObject

@property (nonatomic, readonly) DSState state;
@property (nonatomic, readonly) uint64_t kernelBase;
@property (nonatomic, readonly) uint64_t selfProc;
@property (nonatomic, readonly, copy) NSString *lastLog;

+ (instancetype)shared;

/// Initialize offset table for the current iOS build and run the DarkSword kexploit chain.
- (BOOL)activateWithError:(NSError * _Nullable * _Nullable)error;

/// Read 64-bit value from kernel virtual address (requires DSStateActive).
- (BOOL)kread64:(uint64_t)kaddr valueOut:(uint64_t *)valueOut;

/// Write 64-bit value to kernel virtual address (requires DSStateActive).
- (BOOL)kwrite64:(uint64_t)kaddr value:(uint64_t)value;

/// Escape app sandbox by patching current proc's ucred/sandbox label.
- (BOOL)unsandboxCurrentProcess;

/// Platformize current process by copying launchd's AMFI slot to our ucred->cr_label (from Fl0rk/MINDO).
- (BOOL)platformizeCurrentProcess;

/// Restore corrupted KRW socket refcounts & filter pointers so closing app won't panic.
- (void)restoreKernelSockets;

/// List running kernel procs (pid, proc_addr, name) walked via kread64.
- (NSArray<NSDictionary *> *)listKernelProcs:(NSUInteger)limit;

/// Read/write arbitrary virtual memory of another process via pmap page-table walk (PA -> kread/kwrite).
- (BOOL)readRemoteMemoryForProc:(uint64_t)proc vaddr:(uint64_t)vaddr size:(size_t)size outData:(NSData * _Nullable * _Nullable)outData;
- (BOOL)writeRemoteMemoryForProc:(uint64_t)proc vaddr:(uint64_t)vaddr data:(NSData *)data;

/// Walk kernel proc list via kread64 to locate a process by name (e.g. "SpringBoard", "backboardd").
- (uint64_t)findKernelProcByName:(NSString *)name;

/// Return human-readable status JSON for /dev/darksword.
- (NSString *)statusJSON;

@end

NS_ASSUME_NONNULL_END
