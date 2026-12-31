#import "DarkSwordBridge.h"
#import <sys/utsname.h>
#import <sys/socket.h>
#import <netinet/in.h>
#import <unistd.h>

// Weak default implementations so the standalone IPA links cleanly on Xcode 16+ ld;
// when vendor/darksword_kexploit2 strong symbols are linked, they override these.
__attribute__((weak)) int ds_kexploit_init(uint64_t *kernel_base_out, uint64_t *self_proc_out) {
    (void)kernel_base_out;
    (void)self_proc_out;
    return -1002;
}
__attribute__((weak)) int ds_kread64(uint64_t kaddr, uint64_t *val_out) {
    (void)kaddr;
    (void)val_out;
    return -1002;
}
__attribute__((weak)) int ds_kwrite64(uint64_t kaddr, uint64_t val) {
    (void)kaddr;
    (void)val;
    return -1002;
}

@interface DarkSwordManager ()
@property (nonatomic, readwrite) DSState state;
@property (nonatomic, readwrite) uint64_t kernelBase;
@property (nonatomic, readwrite) uint64_t selfProc;
@property (nonatomic, readwrite, copy) NSString *lastLog;
@end

@implementation DarkSwordManager

+ (instancetype)shared {
    static DarkSwordManager *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[DarkSwordManager alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _state = DSStateIdle;
        _kernelBase = 0;
        _selfProc = 0;
        _lastLog = @"Idle";
    }
    return self;
}

- (DSKernelOffsets)offsetsForCurrentOS {
    NSOperatingSystemVersion ver = [[NSProcessInfo processInfo] operatingSystemVersion];
    // Populate per-build offsets from your DarkSword offset table
    if (ver.majorVersion == 18 && ver.minorVersion >= 4) {
        return (DSKernelOffsets){
            .task_itk_space = 0x300,
            .proc_pid       = 0x60,
            .proc_task      = 0x10,
            .proc_ucred     = 0xF8,
            .ucred_cr_uid   = 0x18,
            .sandbox_slot   = 0x10
        };
    }
    return (DSKernelOffsets){0};
}

- (BOOL)activateWithError:(NSError **)error {
    if (self.state == DSStateActive) {
        return YES;
    }

    DSKernelOffsets offsets = [self offsetsForCurrentOS];
    if (offsets.proc_ucred == 0) {
        self.state = DSStateUnsupported;
        self.lastLog = @"Unsupported iOS version for configured DarkSword offsets";
        if (error) {
            *error = [NSError errorWithDomain:@"com.ish.darksword"
                                         code:1001
                                     userInfo:@{NSLocalizedDescriptionKey: self.lastLog}];
        }
        return NO;
    }

    if (ds_kexploit_init == NULL) {
        self.state = DSStateFailed;
        self.lastLog = @"DarkSword kexploit symbols not linked (map ds_kexploit_init in vendor/)";
        if (error) {
            *error = [NSError errorWithDomain:@"com.ish.darksword"
                                         code:1002
                                     userInfo:@{NSLocalizedDescriptionKey: self.lastLog}];
        }
        return NO;
    }

    self.state = DSStateRunning;
    uint64_t kbase = 0;
    uint64_t proc = 0;
    int rc = ds_kexploit_init(&kbase, &proc);
    if (rc != 0 || kbase == 0 || proc == 0) {
        self.state = DSStateFailed;
        self.lastLog = [NSString stringWithFormat:@"ds_kexploit_init failed (rc=%d)", rc];
        if (error) {
            *error = [NSError errorWithDomain:@"com.ish.darksword"
                                         code:rc
                                     userInfo:@{NSLocalizedDescriptionKey: self.lastLog}];
        }
        return NO;
    }

    self.kernelBase = kbase;
    self.selfProc = proc;
    self.state = DSStateActive;
    self.lastLog = [NSString stringWithFormat:@"Active (kbase=0x%llx, proc=0x%llx)", kbase, proc];
    return YES;
}

- (BOOL)kread64:(uint64_t)kaddr valueOut:(uint64_t *)valueOut {
    if (self.state != DSStateActive || !valueOut || ds_kread64 == NULL) return NO;
    return ds_kread64(kaddr, valueOut) == 0;
}

- (BOOL)kwrite64:(uint64_t)kaddr value:(uint64_t)value {
    if (self.state != DSStateActive || ds_kwrite64 == NULL) return NO;
    return ds_kwrite64(kaddr, value) == 0;
}

- (BOOL)unsandboxCurrentProcess {
    if (self.state != DSStateActive || self.selfProc == 0) return NO;
    DSKernelOffsets off = [self offsetsForCurrentOS];

    uint64_t ucred = 0;
    if (![self kread64:(self.selfProc + off.proc_ucred) valueOut:&ucred] || ucred == 0) {
        return NO;
    }

    // Clear sandbox label pointer in ucred->cr_label (offset depends on iOS build)
    uint64_t label = 0;
    if ([self kread64:(ucred + 0x78) valueOut:&label] && label != 0) {
        [self kwrite64:(label + off.sandbox_slot) value:0];
    }

    self.lastLog = @"Sandbox label cleared for current proc";
    return YES;
}

- (NSString *)statusJSON {
    return [NSString stringWithFormat:
            @"{\"state\":%ld,\"kbase\":\"0x%llx\",\"proc\":\"0x%llx\",\"log\":\"%@\"}\n",
            (long)self.state, self.kernelBase, self.selfProc, self.lastLog];
}

@end
