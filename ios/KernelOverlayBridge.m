#import "KernelOverlayBridge.h"
#import "DarkSwordBridge.h"
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <objc/message.h>

@interface KernelOverlayBridge ()
@property (nonatomic) IOSurfaceRef surface;
@property (nonatomic) int width;
@property (nonatomic) int height;
@property (nonatomic) uint32_t currentSurfaceID;
@property (nonatomic) uint32_t caContextID;
@property (nonatomic, strong, nullable) UIWindow *overlayWindow;
@property (nonatomic, strong, nullable) id remoteCAContext;
@property (nonatomic, strong, nullable) CALayer *remoteRootLayer;
@property (nonatomic, copy) NSString *activeMode;
@end

@implementation KernelOverlayBridge

+ (instancetype)shared {
    static KernelOverlayBridge *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[KernelOverlayBridge alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _activeMode = @"off";
    }
    return self;
}

- (void)dealloc {
    if (_surface) {
        CFRelease(_surface);
        _surface = NULL;
    }
}

- (BOOL)ensureSurface {
    if (self.surface) return YES;
    return [self initSurfaceWithWidth:0 height:0];
}

- (BOOL)initSurfaceWithWidth:(int)width height:(int)height {
    if (width <= 0 || height <= 0) {
        CGRect bounds = [UIScreen mainScreen].bounds;
        CGFloat scale = [UIScreen mainScreen].scale;
        if (scale <= 0) scale = 2.0;
        width = (int)(bounds.size.width * scale);
        height = (int)(bounds.size.height * scale);
        if (width <= 0) width = 1170;
        if (height <= 0) height = 2532;
    }

    if (self.surface) {
        CFRelease(self.surface);
        self.surface = NULL;
    }

    int bytesPerElement = 4;
    int bytesPerRow = (width * bytesPerElement + 63) & ~63;
    size_t allocSize = (size_t)bytesPerRow * (size_t)height;

    NSDictionary *props = @{
        (id)kIOSurfaceWidth: @(width),
        (id)kIOSurfaceHeight: @(height),
        (id)kIOSurfaceBytesPerElement: @(bytesPerElement),
        (id)kIOSurfaceBytesPerRow: @(bytesPerRow),
        (id)kIOSurfaceAllocSize: @(allocSize),
        (id)kIOSurfacePixelFormat: @((uint32_t)'BGRA'),
        (id)kIOSurfaceIsGlobal: @YES
    };

    IOSurfaceRef surf = IOSurfaceCreate((__bridge CFDictionaryRef)props);
    if (!surf) {
        return NO;
    }

    self.surface = surf;
    self.width = width;
    self.height = height;
    self.currentSurfaceID = IOSurfaceGetID(surf);

    [self clearWithR:0 g:0 b:0 a:0];
    return YES;
}

- (void)withCGContext:(void (^)(CGContextRef ctx))block {
    if (![self ensureSurface] || !block) return;

    IOSurfaceLock(self.surface, 0, NULL);
    void *base = IOSurfaceGetBaseAddress(self.surface);
    size_t bpr = IOSurfaceGetBytesPerRow(self.surface);
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(
        base,
        self.width,
        self.height,
        8,
        bpr,
        cs,
        kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little
    );
    CGColorSpaceRelease(cs);

    if (ctx) {
        // Flip to top-left origin for intuitive screen coordinates
        CGContextTranslateCTM(ctx, 0, self.height);
        CGContextScaleCTM(ctx, 1.0, -1.0);
        block(ctx);
        CGContextFlush(ctx);
        CGContextRelease(ctx);
    }
    IOSurfaceUnlock(self.surface, 0, NULL);
    [self refreshLayers];
}

- (void)refreshLayers {
    if (!self.surface) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        if (self.overlayWindow) {
            self.overlayWindow.rootViewController.view.layer.contents = (__bridge id)self.surface;
        }
        if (self.remoteRootLayer) {
            self.remoteRootLayer.contents = (__bridge id)self.surface;
        }
        [CATransaction commit];
        [CATransaction flush];
        [[NSNotificationCenter defaultCenter] postNotificationName:@"KernelOverlaySurfaceUpdated" object:self];
    });
}

- (void)clearWithR:(CGFloat)r g:(CGFloat)g b:(CGFloat)b a:(CGFloat)a {
    [self withCGContext:^(CGContextRef ctx) {
        CGContextClearRect(ctx, CGRectMake(0, 0, self.width, self.height));
        if (a > 0.001) {
            CGContextSetRGBFillColor(ctx, r / 255.0, g / 255.0, b / 255.0, a / 255.0);
            CGContextFillRect(ctx, CGRectMake(0, 0, self.width, self.height));
        }
    }];
}

- (void)drawRectX:(CGFloat)x y:(CGFloat)y w:(CGFloat)w h:(CGFloat)h
                r:(CGFloat)r g:(CGFloat)g b:(CGFloat)b a:(CGFloat)a
           filled:(BOOL)filled lineWidth:(CGFloat)lineWidth {
    [self withCGContext:^(CGContextRef ctx) {
        CGRect rect = CGRectMake(x, y, w, h);
        if (filled) {
            CGContextSetRGBFillColor(ctx, r / 255.0, g / 255.0, b / 255.0, a / 255.0);
            CGContextFillRect(ctx, rect);
        } else {
            CGContextSetRGBStrokeColor(ctx, r / 255.0, g / 255.0, b / 255.0, a / 255.0);
            CGContextSetLineWidth(ctx, lineWidth > 0 ? lineWidth : 2.0);
            CGContextStrokeRect(ctx, rect);
        }
    }];
}

- (void)drawCircleCX:(CGFloat)cx cy:(CGFloat)cy radius:(CGFloat)radius
                   r:(CGFloat)r g:(CGFloat)g b:(CGFloat)b a:(CGFloat)a
              filled:(BOOL)filled lineWidth:(CGFloat)lineWidth {
    [self withCGContext:^(CGContextRef ctx) {
        CGRect rect = CGRectMake(cx - radius, cy - radius, radius * 2.0, radius * 2.0);
        if (filled) {
            CGContextSetRGBFillColor(ctx, r / 255.0, g / 255.0, b / 255.0, a / 255.0);
            CGContextFillEllipseInRect(ctx, rect);
        } else {
            CGContextSetRGBStrokeColor(ctx, r / 255.0, g / 255.0, b / 255.0, a / 255.0);
            CGContextSetLineWidth(ctx, lineWidth > 0 ? lineWidth : 2.0);
            CGContextStrokeEllipseInRect(ctx, rect);
        }
    }];
}

- (void)drawLineX1:(CGFloat)x1 y1:(CGFloat)y1 x2:(CGFloat)x2 y2:(CGFloat)y2
         lineWidth:(CGFloat)lineWidth
                 r:(CGFloat)r g:(CGFloat)g b:(CGFloat)b a:(CGFloat)a {
    [self withCGContext:^(CGContextRef ctx) {
        CGContextSetRGBStrokeColor(ctx, r / 255.0, g / 255.0, b / 255.0, a / 255.0);
        CGContextSetLineWidth(ctx, lineWidth > 0 ? lineWidth : 2.0);
        CGContextMoveToPoint(ctx, x1, y1);
        CGContextAddLineToPoint(ctx, x2, y2);
        CGContextStrokePath(ctx);
    }];
}

- (void)drawText:(NSString *)text x:(CGFloat)x y:(CGFloat)y fontSize:(CGFloat)fontSize
               r:(CGFloat)r g:(CGFloat)g b:(CGFloat)b a:(CGFloat)a {
    if (!text) return;
    [self withCGContext:^(CGContextRef ctx) {
        UIGraphicsPushContext(ctx);
        UIColor *color = [UIColor colorWithRed:r / 255.0 green:g / 255.0 blue:b / 255.0 alpha:a / 255.0];
        NSDictionary *attrs = @{
            NSFontAttributeName: [UIFont boldSystemFontOfSize:(fontSize > 0 ? fontSize : 36.0)],
            NSForegroundColorAttributeName: color
        };
        [text drawAtPoint:CGPointMake(x, y) withAttributes:attrs];
        UIGraphicsPopContext();
    }];
}

- (NSString *)presentWithMode:(NSString *)mode {
    if (![self ensureSurface]) {
        return @"Failed to allocate IOSurface.";
    }
    NSString *m = (mode.length > 0) ? mode.lowercaseString : @"app";
    self.activeMode = m;

    if ([m isEqualToString:@"off"] || [m isEqualToString:@"hide"]) {
        [self hideAll];
        return @"Overlay hidden.";
    }

    void (^presentUI)(void) = ^{
        [self showInAppWindow];
        if ([m isEqualToString:@"kernel"]) {
            [self setupRemoteCAContextIfAvailable];
        }
    };
    if ([NSThread isMainThread]) {
        presentUI();
    } else {
        dispatch_sync(dispatch_get_main_queue(), presentUI);
    }

    NSString *pipStatus = @"";
    if (([m isEqualToString:@"kernel"] || [m isEqualToString:@"pip"]) && self.homeScreenPresenter) {
        NSString *res = self.homeScreenPresenter(self.surface, m);
        if (res.length > 0) {
            pipStatus = [NSString stringWithFormat:@" | %@", res];
        }
    }

    if ([m isEqualToString:@"kernel"]) {
        DarkSwordManager *ds = [DarkSwordManager shared];
        uint64_t sbProc = [ds findKernelProcByName:@"SpringBoard"];
        uint64_t bbProc = [ds findKernelProcByName:@"backboardd"];
        return [NSString stringWithFormat:
                @"Kernel IOSurface active (id=0x%x, %dx%d, ds_state=%ld, SpringBoard=0x%llx, backboardd=0x%llx, caContext=0x%x)%@",
                self.currentSurfaceID, self.width, self.height, (long)ds.state, sbProc, bbProc, self.caContextID, pipStatus];
    }

    return [NSString stringWithFormat:@"App HUD active (IOSurface id=0x%x, %dx%d)%@",
            self.currentSurfaceID, self.width, self.height, pipStatus];
}

- (void)showInAppWindow {
    UIWindowScene *targetScene = nil;
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if ([scene isKindOfClass:[UIWindowScene class]]) {
            targetScene = (UIWindowScene *)scene;
            break;
        }
    }
    if (!targetScene) return;

    if (!self.overlayWindow) {
        UIWindow *win = [[UIWindow alloc] initWithWindowScene:targetScene];
        win.windowLevel = UIWindowLevelAlert + 100;
        win.backgroundColor = [UIColor clearColor];
        win.userInteractionEnabled = NO;
        UIViewController *vc = [[UIViewController alloc] init];
        vc.view.backgroundColor = [UIColor clearColor];
        vc.view.layer.contentsGravity = kCAGravityResizeAspect;
        win.rootViewController = vc;
        self.overlayWindow = win;
    }
    self.overlayWindow.rootViewController.view.layer.contents = (__bridge id)self.surface;
    self.overlayWindow.hidden = NO;
}

- (void)setupRemoteCAContextIfAvailable {
    Class caCtxCls = NSClassFromString(@"CAContext");
    SEL remoteSel = NSSelectorFromString(@"remoteContextWithOptions:");
    if (!caCtxCls || ![caCtxCls respondsToSelector:remoteSel]) {
        return;
    }
    if (!self.remoteCAContext) {
        id (*msgSend)(Class, SEL, id) = (id (*)(Class, SEL, id))objc_msgSend;
        id ctx = msgSend(caCtxCls, remoteSel, @{@"CAContextDisplayId": @0});
        if (!ctx) {
            ctx = msgSend(caCtxCls, remoteSel, @{@"CAContextSecure": @NO});
        }
        if (ctx) {
            self.remoteCAContext = ctx;
            SEL ctxIdSel = NSSelectorFromString(@"contextId");
            if ([ctx respondsToSelector:ctxIdSel]) {
                uint32_t (*getId)(id, SEL) = (uint32_t (*)(id, SEL))objc_msgSend;
                self.caContextID = getId(ctx, ctxIdSel);
            }
            SEL setLevelSel = NSSelectorFromString(@"setLevel:");
            if ([ctx respondsToSelector:setLevelSel]) {
                void (*setLevel)(id, SEL, float) = (void (*)(id, SEL, float))objc_msgSend;
                setLevel(ctx, setLevelSel, 10000.0f);
            }
            CGRect bounds = [UIScreen mainScreen].bounds;
            CGFloat scale = [UIScreen mainScreen].scale;
            CALayer *layer = [CALayer layer];
            layer.bounds = bounds;
            layer.position = CGPointMake(CGRectGetMidX(bounds), CGRectGetMidY(bounds));
            layer.contentsScale = (scale > 0) ? scale : 2.0;
            layer.contentsGravity = kCAGravityResizeAspect;
            layer.contents = (__bridge id)self.surface;
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            SEL setLayerSel = NSSelectorFromString(@"setLayer:");
            if ([ctx respondsToSelector:setLayerSel]) {
                void (*setLayer)(id, SEL, CALayer *) = (void (*)(id, SEL, CALayer *))objc_msgSend;
                setLayer(ctx, setLayerSel, layer);
            }
            [CATransaction commit];
            [CATransaction flush];
            self.remoteRootLayer = layer;
        }
    }
}

- (void)hideAll {
    self.activeMode = @"off";
    if (self.homeScreenStopper) {
        self.homeScreenStopper();
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        self.overlayWindow.hidden = YES;
        self.overlayWindow = nil;
        self.remoteRootLayer = nil;
        self.remoteCAContext = nil;
        self.caContextID = 0;
    });
}

- (uint32_t)surfaceID {
    return self.currentSurfaceID;
}

- (NSString *)infoString {
    DarkSwordManager *ds = [DarkSwordManager shared];
    uint64_t sb = [ds findKernelProcByName:@"SpringBoard"];
    uint64_t bb = [ds findKernelProcByName:@"backboardd"];
    return [NSString stringWithFormat:
            @"mode=%@ surface_id=0x%x size=%dx%d caContext=0x%x ds_state=%ld SpringBoard=0x%llx backboardd=0x%llx",
            self.activeMode, self.currentSurfaceID, self.width, self.height,
            self.caContextID, (long)ds.state, sb, bb];
}

@end
