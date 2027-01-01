#import "PythonBridge.h"
#import "KernelOverlayBridge.h"
#import "DarkSwordBridge.h"
#include "pocketpy.h"

static NSMutableString *g_pyStdout = nil;
static BOOL g_pyInitialized = NO;

static void pk_print_callback(const char *text) {
    if (!g_pyStdout) {
        g_pyStdout = [[NSMutableString alloc] init];
    }
    if (text) {
        [g_pyStdout appendString:[NSString stringWithUTF8String:text]];
    }
}

static bool arg_double(int argc, py_StackRef argv, int idx, double defVal, double *out) {
    if (idx >= argc) {
        *out = defVal;
        return true;
    }
    py_f64 v = 0;
    if (!py_castfloat(py_arg(idx), &v)) return false;
    *out = (double)v;
    return true;
}

static bool arg_int(int argc, py_StackRef argv, int idx, py_i64 defVal, py_i64 *out) {
    if (idx >= argc) {
        *out = defVal;
        return true;
    }
    py_i64 v = 0;
    if (!py_castint(py_arg(idx), &v)) return false;
    *out = v;
    return true;
}

static bool hud_init(int argc, py_StackRef argv) {
    py_i64 w = 0, h = 0;
    if (!arg_int(argc, argv, 0, 0, &w)) return false;
    if (!arg_int(argc, argv, 1, 0, &h)) return false;
    BOOL ok = [[KernelOverlayBridge shared] initSurfaceWithWidth:(int)w height:(int)h];
    py_newbool(py_retval(), ok);
    return true;
}

static bool hud_clear(int argc, py_StackRef argv) {
    double r = 0, g = 0, b = 0, a = 0;
    if (!arg_double(argc, argv, 0, 0, &r)) return false;
    if (!arg_double(argc, argv, 1, 0, &g)) return false;
    if (!arg_double(argc, argv, 2, 0, &b)) return false;
    if (!arg_double(argc, argv, 3, 0, &a)) return false;
    [[KernelOverlayBridge shared] clearWithR:r g:g b:b a:a];
    py_newnone(py_retval());
    return true;
}

static bool hud_rect(int argc, py_StackRef argv) {
    double x = 0, y = 0, w = 100, h = 100;
    double r = 0, g = 255, b = 160, a = 255, lw = 3;
    if (!arg_double(argc, argv, 0, 0, &x)) return false;
    if (!arg_double(argc, argv, 1, 0, &y)) return false;
    if (!arg_double(argc, argv, 2, 100, &w)) return false;
    if (!arg_double(argc, argv, 3, 100, &h)) return false;
    if (!arg_double(argc, argv, 4, 0, &r)) return false;
    if (!arg_double(argc, argv, 5, 255, &g)) return false;
    if (!arg_double(argc, argv, 6, 160, &b)) return false;
    if (!arg_double(argc, argv, 7, 255, &a)) return false;
    bool filled = (argc > 8) ? py_tobool(py_arg(8)) : true;
    if (!arg_double(argc, argv, 9, 3, &lw)) return false;

    [[KernelOverlayBridge shared] drawRectX:x y:y w:w h:h r:r g:g b:b a:a filled:filled lineWidth:lw];
    py_newnone(py_retval());
    return true;
}

static bool hud_circle(int argc, py_StackRef argv) {
    double cx = 200, cy = 200, rad = 50;
    double r = 0, g = 255, b = 160, a = 255, lw = 3;
    if (!arg_double(argc, argv, 0, 200, &cx)) return false;
    if (!arg_double(argc, argv, 1, 200, &cy)) return false;
    if (!arg_double(argc, argv, 2, 50, &rad)) return false;
    if (!arg_double(argc, argv, 3, 0, &r)) return false;
    if (!arg_double(argc, argv, 4, 255, &g)) return false;
    if (!arg_double(argc, argv, 5, 160, &b)) return false;
    if (!arg_double(argc, argv, 6, 255, &a)) return false;
    bool filled = (argc > 7) ? py_tobool(py_arg(7)) : true;
    if (!arg_double(argc, argv, 8, 3, &lw)) return false;

    [[KernelOverlayBridge shared] drawCircleCX:cx cy:cy radius:rad r:r g:g b:b a:a filled:filled lineWidth:lw];
    py_newnone(py_retval());
    return true;
}

static bool hud_line(int argc, py_StackRef argv) {
    double x1 = 0, y1 = 0, x2 = 100, y2 = 100, lw = 3;
    double r = 0, g = 255, b = 160, a = 255;
    if (!arg_double(argc, argv, 0, 0, &x1)) return false;
    if (!arg_double(argc, argv, 1, 0, &y1)) return false;
    if (!arg_double(argc, argv, 2, 100, &x2)) return false;
    if (!arg_double(argc, argv, 3, 100, &y2)) return false;
    if (!arg_double(argc, argv, 4, 3, &lw)) return false;
    if (!arg_double(argc, argv, 5, 0, &r)) return false;
    if (!arg_double(argc, argv, 6, 255, &g)) return false;
    if (!arg_double(argc, argv, 7, 160, &b)) return false;
    if (!arg_double(argc, argv, 8, 255, &a)) return false;

    [[KernelOverlayBridge shared] drawLineX1:x1 y1:y1 x2:x2 y2:y2 lineWidth:lw r:r g:g b:b a:a];
    py_newnone(py_retval());
    return true;
}

static bool hud_text(int argc, py_StackRef argv) {
    if (argc < 3) {
        py_newstr(py_retval(), "usage: hud.text(x, y, text, size=48, r=0, g=255, b=160, a=255)");
        return true;
    }
    double x = 0, y = 0, size = 48, r = 0, g = 255, b = 160, a = 255;
    if (!arg_double(argc, argv, 0, 0, &x)) return false;
    if (!arg_double(argc, argv, 1, 0, &y)) return false;
    const char *cstr = py_tostr(py_arg(2));
    if (!cstr) return false;
    if (!arg_double(argc, argv, 3, 48, &size)) return false;
    if (!arg_double(argc, argv, 4, 0, &r)) return false;
    if (!arg_double(argc, argv, 5, 255, &g)) return false;
    if (!arg_double(argc, argv, 6, 160, &b)) return false;
    if (!arg_double(argc, argv, 7, 255, &a)) return false;

    NSString *ns = [NSString stringWithUTF8String:cstr];
    [[KernelOverlayBridge shared] drawText:ns x:x y:y fontSize:size r:r g:g b:b a:a];
    py_newnone(py_retval());
    return true;
}

static bool hud_present(int argc, py_StackRef argv) {
    const char *mode = (argc >= 1) ? py_tostr(py_arg(0)) : "app";
    NSString *nsMode = mode ? [NSString stringWithUTF8String:mode] : @"app";
    NSString *res = [[KernelOverlayBridge shared] presentWithMode:nsMode];
    py_newstr(py_retval(), res.UTF8String);
    return true;
}

static bool hud_hide(int argc, py_StackRef argv) {
    [[KernelOverlayBridge shared] hideAll];
    py_newnone(py_retval());
    return true;
}

static bool hud_surface_id(int argc, py_StackRef argv) {
    uint32_t sid = [[KernelOverlayBridge shared] surfaceID];
    py_newint(py_retval(), (py_i64)sid);
    return true;
}

static bool hud_info(int argc, py_StackRef argv) {
    NSString *info = [[KernelOverlayBridge shared] infoString];
    py_newstr(py_retval(), info.UTF8String);
    return true;
}

static bool hud_kread(int argc, py_StackRef argv) {
    py_i64 addr = 0;
    if (!arg_int(argc, argv, 0, 0, &addr)) return false;
    uint64_t val = 0;
    BOOL ok = [[DarkSwordManager shared] kread64:(uint64_t)addr valueOut:&val];
    if (!ok) {
        py_newnone(py_retval());
        return true;
    }
    py_newint(py_retval(), (py_i64)val);
    return true;
}

static bool hud_kwrite(int argc, py_StackRef argv) {
    py_i64 addr = 0, val = 0;
    if (!arg_int(argc, argv, 0, 0, &addr)) return false;
    if (!arg_int(argc, argv, 1, 0, &val)) return false;
    BOOL ok = [[DarkSwordManager shared] kwrite64:(uint64_t)addr value:(uint64_t)val];
    py_newbool(py_retval(), ok);
    return true;
}

static bool hud_find_proc(int argc, py_StackRef argv) {
    if (argc < 1) {
        py_newint(py_retval(), 0);
        return true;
    }
    const char *name = py_tostr(py_arg(0));
    if (!name) return false;
    uint64_t proc = [[DarkSwordManager shared] findKernelProcByName:[NSString stringWithUTF8String:name]];
    py_newint(py_retval(), (py_i64)proc);
    return true;
}

static bool hud_platformize(int argc, py_StackRef argv) {
    (void)argc; (void)argv;
    BOOL ok = [[DarkSwordManager shared] platformizeCurrentProcess];
    py_newbool(py_retval(), ok);
    return true;
}

static bool hud_unsandbox(int argc, py_StackRef argv) {
    (void)argc; (void)argv;
    BOOL ok = [[DarkSwordManager shared] unsandboxCurrentProcess];
    py_newbool(py_retval(), ok);
    return true;
}

static bool hud_restore_sockets(int argc, py_StackRef argv) {
    (void)argc; (void)argv;
    [[DarkSwordManager shared] restoreKernelSockets];
    py_newnone(py_retval());
    return true;
}

static bool hud_procs(int argc, py_StackRef argv) {
    py_i64 limit = 64;
    if (!arg_int(argc, argv, 0, 64, &limit)) return false;
    NSArray<NSDictionary *> *procs = [[DarkSwordManager shared] listKernelProcs:(NSUInteger)limit];
    NSMutableString *out = [NSMutableString string];
    for (NSDictionary *p in procs) {
        [out appendFormat:@"%@ %@ %@\n", p[@"pid"], p[@"proc"], p[@"name"]];
    }
    py_newstr(py_retval(), out.UTF8String);
    return true;
}

@implementation PythonBridge

+ (void)ensureInitialized {
    if (g_pyInitialized) return;
    g_pyInitialized = YES;
    g_pyStdout = [[NSMutableString alloc] init];

    py_initialize();
    py_callbacks()->print = pk_print_callback;

    py_GlobalRef hudMod = py_newmodule("hud");
    py_bindfunc(hudMod, "init", hud_init);
    py_bindfunc(hudMod, "clear", hud_clear);
    py_bindfunc(hudMod, "rect", hud_rect);
    py_bindfunc(hudMod, "circle", hud_circle);
    py_bindfunc(hudMod, "line", hud_line);
    py_bindfunc(hudMod, "text", hud_text);
    py_bindfunc(hudMod, "present", hud_present);
    py_bindfunc(hudMod, "hide", hud_hide);
    py_bindfunc(hudMod, "surface_id", hud_surface_id);
    py_bindfunc(hudMod, "info", hud_info);
    py_bindfunc(hudMod, "kread", hud_kread);
    py_bindfunc(hudMod, "kwrite", hud_kwrite);
    py_bindfunc(hudMod, "find_proc", hud_find_proc);
    py_bindfunc(hudMod, "platformize", hud_platformize);
    py_bindfunc(hudMod, "unsandbox", hud_unsandbox);
    py_bindfunc(hudMod, "restore_sockets", hud_restore_sockets);
    py_bindfunc(hudMod, "procs", hud_procs);
}

+ (NSString *)runScript:(NSString *)source {
    [self ensureInitialized];
    if (!source || source.length == 0) return @"";

    [g_pyStdout setString:@""];
    bool ok = py_exec(source.UTF8String, "<ish-darksword>", EXEC_MODE, NULL);
    if (!ok) {
        char *err = py_formatexc();
        if (err) {
            [g_pyStdout appendFormat:@"%s", err];
            py_free(err);
        }
        py_clearexc(NULL);
    }
    return [g_pyStdout copy];
}

+ (NSString *)runFile:(NSString *)path {
    NSError *err = nil;
    NSString *src = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:&err];
    if (!src) {
        return [NSString stringWithFormat:@"[-] Cannot read %@: %@", path, err.localizedDescription];
    }
    return [self runScript:src];
}

@end
