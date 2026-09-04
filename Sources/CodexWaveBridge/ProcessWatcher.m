#import "ProcessWatcher.h"
#include <libproc.h>
#include <sys/proc_info.h>
#include <sys/sysctl.h>
#include <sys/types.h>
#include <string.h>
#include <stdlib.h>
#include <unistd.h>

@implementation ProcessWatcher

- (NSArray<NSString *> *)argumentsForPID:(pid_t)pid {
    int mib[3] = { CTL_KERN, KERN_PROCARGS2, pid };
    size_t size = 0;
    if (sysctl(mib, 3, NULL, &size, NULL, 0) < 0 || size == 0) {
        return @[];
    }

    char *buf = malloc(size);
    if (!buf) {
        return @[];
    }
    if (sysctl(mib, 3, buf, &size, NULL, 0) < 0 || size < sizeof(int)) {
        free(buf);
        return @[];
    }

    int argc = 0;
    memcpy(&argc, buf, sizeof(int));
    if (argc <= 0) {
        free(buf);
        return @[];
    }

    char *end = buf + size;
    char *p = buf + sizeof(int);
    while (p < end && *p != '\0') {
        p++;
    }
    if (p >= end) {
        free(buf);
        return @[];
    }
    p++;
    while (p < end && *p == '\0') {
        p++;
    }

    NSMutableArray<NSString *> *args = [NSMutableArray arrayWithCapacity:(NSUInteger)argc];
    for (int i = 0; i < argc && p < end; i++) {
        if (*p == '\0') {
            break;
        }
        NSString *arg = [NSString stringWithUTF8String:p];
        if (arg) {
            [args addObject:arg];
        }
        while (p < end && *p != '\0') {
            p++;
        }
        p++;
    }

    free(buf);
    return args;
}

- (void)enumerateProcesses:(void (^)(int32_t pid, NSString *path, NSArray<NSString *> *arguments, BOOL *stop))block {
    if (!block) {
        return;
    }

    int bufferSize = proc_listpids(PROC_ALL_PIDS, 0, NULL, 0);
    if (bufferSize <= 0) {
        return;
    }

    pid_t *pids = calloc((size_t)bufferSize / sizeof(pid_t), sizeof(pid_t));
    if (!pids) {
        return;
    }
    @try {

        int bytesReturned = proc_listpids(PROC_ALL_PIDS, 0, pids, bufferSize);
        if (bytesReturned <= 0) {
            return;
        }

        int pidCount = bytesReturned / sizeof(pid_t);
        pid_t selfPid = getpid();
        BOOL stop = NO;

        static NSSet<NSString *> *argumentReaders;
        static dispatch_once_t onceToken;
        dispatch_once(&onceToken, ^{
            argumentReaders = [NSSet setWithArray:@[
                @"node", @"nodejs", @"bun", @"deno", @"npx", @"pnpm", @"yarn",
                @"python", @"python3", @"cursor", @"codex", @"omp", @"claude",
                @"agy", @"antigravity", @"grok", @"cursor-agent", @"opencode", @"opencode2"
            ]];
        });

        for (int i = 0; i < pidCount; i++) {
            pid_t pid = pids[i];
            if (pid <= 0 || pid == selfPid) {
                continue;
            }

            char pathbuf[PROC_PIDPATHINFO_MAXSIZE];
            memset(pathbuf, 0, sizeof(pathbuf));

            if (proc_pidpath(pid, pathbuf, sizeof(pathbuf)) <= 0) {
                continue;
            }

            if (strstr(pathbuf, ".app/Contents") != NULL) {
                continue;
            }

            NSString *path = [NSString stringWithUTF8String:pathbuf];
            if (!path) {
                continue;
            }

            NSString *executable = path.lastPathComponent.lowercaseString;
            NSArray<NSString *> *arguments = [argumentReaders containsObject:executable]
                ? [self argumentsForPID:pid]
                : @[];
            block((int32_t)pid, path, arguments, &stop);
            if (stop) {
                return;
            }
        }
    } @finally {
        free(pids);
    }
}

@end
