#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <IOSurface/IOSurfaceRef.h>

NS_ASSUME_NONNULL_BEGIN

@interface KernelOverlayBridge : NSObject

@property (nonatomic, copy, nullable) NSString * (^homeScreenPresenter)(IOSurfaceRef _Nullable surface, NSString *mode);
@property (nonatomic, copy, nullable) void (^homeScreenStopper)(void);

+ (instancetype)shared;

- (BOOL)initSurfaceWithWidth:(int)width height:(int)height;
- (void)clearWithR:(CGFloat)r g:(CGFloat)g b:(CGFloat)b a:(CGFloat)a;
- (void)drawRectX:(CGFloat)x y:(CGFloat)y w:(CGFloat)w h:(CGFloat)h
                r:(CGFloat)r g:(CGFloat)g b:(CGFloat)b a:(CGFloat)a
           filled:(BOOL)filled lineWidth:(CGFloat)lineWidth;
- (void)drawCircleCX:(CGFloat)cx cy:(CGFloat)cy radius:(CGFloat)radius
                   r:(CGFloat)r g:(CGFloat)g b:(CGFloat)b a:(CGFloat)a
              filled:(BOOL)filled lineWidth:(CGFloat)lineWidth;
- (void)drawLineX1:(CGFloat)x1 y1:(CGFloat)y1 x2:(CGFloat)x2 y2:(CGFloat)y2
         lineWidth:(CGFloat)lineWidth
                 r:(CGFloat)r g:(CGFloat)g b:(CGFloat)b a:(CGFloat)a;
- (void)drawText:(NSString *)text x:(CGFloat)x y:(CGFloat)y fontSize:(CGFloat)fontSize
               r:(CGFloat)r g:(CGFloat)g b:(CGFloat)b a:(CGFloat)a;

- (NSString *)presentWithMode:(NSString *)mode;
- (void)hideAll;
- (uint32_t)surfaceID;
- (NSString *)infoString;

@end

NS_ASSUME_NONNULL_END
