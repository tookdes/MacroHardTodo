#import "MHTLogger.h"
#import <errno.h>
#import <fcntl.h>
#import <stdio.h>
#import <sys/stat.h>
#import <unistd.h>

static NSString *SafeText(NSString *text) {
    NSString *line = [[text componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]] componentsJoinedByString:@" "];
    // Redact before truncation: a long userinfo field may end beyond the limit.
    line = [line stringByReplacingOccurrencesOfString:@"(//)[^/\\s?#]*@" withString:@"$1"
                                            options:NSRegularExpressionSearch range:NSMakeRange(0, line.length)];
    line = [line stringByReplacingOccurrencesOfString:@"(?i)\\b(Basic|Bearer)\\s+\\S+" withString:@"$1 [REDACTED]"
                                            options:NSRegularExpressionSearch range:NSMakeRange(0, line.length)];
    // Discard the tail for assignments, including quoted JSON, headers, and
    // nested objects. Splitting on spaces/commas can leak part of a value.
    NSRange secret = [line rangeOfString:@"(?i)-----BEGIN [^-]*PRIVATE KEY|(?:pass(?:word|phrase|wd)|secret|token|authorization|cookie|api[-_ ]?key|private[-_ ]?key|credential|uploadedAttachments|lastEtag|webdavAllowInsecure)s?[\"']?\\s*[:=]"
                                  options:NSRegularExpressionSearch];
    if (secret.location != NSNotFound) line = [[line substringToIndex:secret.location] stringByAppendingString:@"[REDACTED]"];
    return line;
}

@implementation MHTLogger
+ (void)logAtRoot:(NSString *)root level:(NSString *)level scope:(NSString *)scope message:(NSString *)message {
    @try {
        @synchronized ([MHTLogger class]) {
            struct stat st;
            if (!root.length || lstat(root.fileSystemRepresentation, &st) || !S_ISDIR(st.st_mode)) return;
            NSString *dir = [root stringByAppendingPathComponent:@"logs"];
            if (mkdir(dir.fileSystemRepresentation, 0700) && errno != EEXIST) return;
            if (lstat(dir.fileSystemRepresentation, &st) || !S_ISDIR(st.st_mode)) return;
            NSString *path = [dir stringByAppendingPathComponent:@"app.log"];
            NSDateFormatter *format = [[NSDateFormatter alloc] init];
            format.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
            format.dateFormat = @"yyyy-MM-dd HH:mm:ss.SSS";
            NSString *tag = level.uppercaseString;
            if (![@[@"INFO", @"WARN", @"ERROR", @"DEBUG"] containsObject:tag ?: @""]) tag = @"INFO";
            NSString *line = [NSString stringWithFormat:@"[%@] [%@] [%@] %@", [format stringFromDate:[NSDate date]],
                              tag, SafeText(scope ?: @"ios"), SafeText(message ?: @"")];
            if (line.length > 2000) {
                NSRange end = [line rangeOfComposedCharacterSequenceAtIndex:1986];
                line = [[line substringToIndex:end.location] stringByAppendingString:@"...[truncated]"];
            }
            NSData *bytes = [[line stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding];
            if (!lstat(path.fileSystemRepresentation, &st)) {
                if (!S_ISREG(st.st_mode) || st.st_nlink != 1) return;
                if (st.st_size + (off_t)bytes.length > 512 * 1024 &&
                    rename(path.fileSystemRepresentation, [path stringByAppendingString:@".1"].fileSystemRepresentation)) return;
            } else if (errno != ENOENT) return;
            int fd = open(path.fileSystemRepresentation, O_WRONLY | O_APPEND | O_CREAT | O_NOFOLLOW, 0600);
            if (fd < 0) return;
            NSUInteger offset = 0;
            while (offset < bytes.length) {
                ssize_t n = write(fd, (const char *)bytes.bytes + offset, bytes.length - offset);
                if (n < 0 && errno == EINTR) continue;
                if (n <= 0) break;
                offset += n;
            }
            close(fd);
        }
    } @catch (NSException *exception) {
        // Diagnostics must not affect persistence or sync.
    }
}
@end
