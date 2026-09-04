#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface ProcessWatcher : NSObject

- (void)enumerateProcesses:(void (^)(int32_t pid, NSString *path, NSArray<NSString *> *arguments, BOOL *stop))block;

@end

NS_ASSUME_NONNULL_END
