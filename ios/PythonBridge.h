#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface PythonBridge : NSObject

+ (void)ensureInitialized;
+ (NSString *)runScript:(NSString *)source;
+ (NSString *)runFile:(NSString *)path;

@end

NS_ASSUME_NONNULL_END
