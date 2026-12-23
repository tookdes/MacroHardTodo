#import "MHTWebDAVClient.h"

const NSUInteger MHTDAVLimit = 64u * 1024u * 1024u;

NSError *MHTDAVError(NSString *reason) {
    return [NSError errorWithDomain:@"MHTWebDAV" code:1 userInfo:@{NSLocalizedDescriptionKey:reason}];
}

static BOOL Fail(NSError **error, NSString *reason) {
    if (error) *error = MHTDAVError(reason);
    return NO;
}

static NSString *Trim(NSString *s) {
    return [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

static BOOL Matches(NSString *s, NSString *pattern) {
    return [s isKindOfClass:[NSString class]] &&
        [s rangeOfString:pattern options:NSRegularExpressionSearch].location != NSNotFound;
}

static NSString *Validator(NSString *tag) {
    // A single nonempty opaque tag. Never replay wildcard, lists or control bytes.
    tag = Trim(tag);
    return Matches(tag, @"\\A(?:[Ww]/)?\"[!#-~]+\"\\z") ? tag : nil;
}

// The modern NSData Base64 methods aren't available on iOS 6.
static NSString *Basic(NSString *user, NSString *password) {
    NSData *bytes = [[NSString stringWithFormat:@"%@:%@", user, password ?: @""] dataUsingEncoding:NSUTF8StringEncoding];
    const unsigned char *p = bytes.bytes;
    static const char table[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    NSMutableData *encoded = [NSMutableData dataWithLength:4 * ((bytes.length + 2) / 3)];
    char *out = encoded.mutableBytes;
    for (NSUInteger i = 0; i < bytes.length; i += 3) {
        unsigned n = p[i] << 16;
        if (i + 1 < bytes.length) n |= p[i + 1] << 8;
        if (i + 2 < bytes.length) n |= p[i + 2];
        *out++ = table[n >> 18];
        *out++ = table[(n >> 12) & 63];
        *out++ = i + 1 < bytes.length ? table[(n >> 6) & 63] : '=';
        *out++ = i + 2 < bytes.length ? table[n & 63] : '=';
    }
    return [@"Basic " stringByAppendingString:[[NSString alloc] initWithData:encoded encoding:NSASCIIStringEncoding]];
}

static NSString *Header(NSHTTPURLResponse *response, NSString *name) {
    NSDictionary *headers = response.allHeaderFields;
    for (NSString *key in headers) {
        if ([key caseInsensitiveCompare:name] == NSOrderedSame && [headers[key] isKindOfClass:[NSString class]])
            return Trim(headers[key]);
    }
    return nil;
}

static NSTimeInterval RetryDelay(NSString *value) {
    NSTimeInterval delay = 2;
    if (Matches(value, @"\\A[0-9]+\\z")) delay = [value doubleValue];
    else if (value.length) {
        NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
        formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        formatter.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
        formatter.dateFormat = @"EEE, dd MMM yyyy HH:mm:ss zzz";
        delay = [[formatter dateFromString:value] timeIntervalSinceNow];
    }
    return MIN(30, MAX(2, delay));
}

// Each connection owns a fresh delegate. Schedule it on the worker's run loop
// so neither delegate callbacks nor bounded backoff need the main thread.
@interface MHTDAVResponse () <NSURLConnectionDataDelegate>
@property (nonatomic, strong) NSURL *target;
@property (nonatomic) BOOL insecure;
@property (nonatomic) BOOL done;
@property (nonatomic, copy) NSString *failure;
@property (nonatomic, copy) NSString *retryAfter;
@property (nonatomic, strong) NSMutableData *buffer;
@end

@implementation MHTDAVResponse
- (BOOL)connectionShouldUseCredentialStorage:(NSURLConnection *)connection { return NO; }

- (NSCachedURLResponse *)connection:(NSURLConnection *)connection willCacheResponse:(NSCachedURLResponse *)response {
    return nil;
}

- (NSURLRequest *)connection:(NSURLConnection *)connection willSendRequest:(NSURLRequest *)request
            redirectResponse:(NSURLResponse *)response {
    if (!response && [request.URL isEqual:_target]) return request;
    self.failure = @"WEBDAV_REDIRECT";
    return nil;
}

- (void)connection:(NSURLConnection *)connection willSendRequestForAuthenticationChallenge:(NSURLAuthenticationChallenge *)challenge {
    NSURLProtectionSpace *space = challenge.protectionSpace;
    BOOL server = [space.authenticationMethod isEqual:NSURLAuthenticationMethodServerTrust] && !space.isProxy &&
        [_target.scheme.lowercaseString isEqual:@"https"] && [space.host.lowercaseString isEqual:_target.host.lowercaseString] &&
        space.port == (_target.port ? _target.port.integerValue : 443);
    if (server && !_insecure) {
        [challenge.sender performDefaultHandlingForAuthenticationChallenge:challenge];
    } else if (server && _insecure && space.serverTrust && challenge.previousFailureCount == 0) {
        [challenge.sender useCredential:[NSURLCredential credentialForTrust:space.serverTrust] forAuthenticationChallenge:challenge];
    } else {
        // Basic was sent preemptively. Never try a proposed, cached or proxy credential.
        self.failure = @"WEBDAV_AUTH";
        [challenge.sender cancelAuthenticationChallenge:challenge];
    }
}

- (void)connection:(NSURLConnection *)connection didReceiveResponse:(NSURLResponse *)response {
    if (![response isKindOfClass:[NSHTTPURLResponse class]] || ![response.URL isEqual:_target]) {
        self.failure = @"WEBDAV_RESPONSE";
        return;
    }
    NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
    _status = http.statusCode;
    _etag = [Validator(Header(http, @"ETag")) copy];
    self.retryAfter = Header(http, @"Retry-After");
    if (response.expectedContentLength > (long long)MHTDAVLimit) self.failure = @"WEBDAV_TOO_LARGE";
    self.buffer = [NSMutableData data];
}

- (void)connection:(NSURLConnection *)connection didReceiveData:(NSData *)data {
    if (_failure || _status != 200) return;
    if (data.length > MHTDAVLimit - _buffer.length) self.failure = @"WEBDAV_TOO_LARGE";
    else [_buffer appendData:data];
}

- (void)connection:(NSURLConnection *)connection didFailWithError:(NSError *)error {
    if (!_failure) self.failure = @"WEBDAV_NETWORK";
}

- (void)connectionDidFinishLoading:(NSURLConnection *)connection {
    _body = _buffer;
    _done = YES;
}

- (void)perform:(NSURLRequest *)request current:(BOOL (^)(void))current {
    self.target = request.URL;
    NSURLConnection *connection = [[NSURLConnection alloc] initWithRequest:request delegate:self startImmediately:NO];
    if (!connection) { self.failure = @"WEBDAV_NETWORK"; return; }
    NSRunLoop *loop = [NSRunLoop currentRunLoop];
    [connection scheduleInRunLoop:loop forMode:NSDefaultRunLoopMode];
    [connection start];
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:90];
    while (!_done && !_failure) {
        @autoreleasepool {
            if (!current()) self.failure = @"CONFIG_CHANGED";
            else if (deadline.timeIntervalSinceNow <= 0) self.failure = @"WEBDAV_TIMEOUT";
            else [loop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
        }
    }
    [connection cancel];
    [connection unscheduleFromRunLoop:loop forMode:NSDefaultRunLoopMode];
}
@end

@implementation MHTWebDAVClient {
    NSString *_test, *_base, *_data, *_auth;
    BOOL _insecure;
    BOOL (^_current)(void);
}

+ (BOOL)validateSettings:(NSDictionary *)settings secrets:(NSDictionary *)secrets error:(NSError **)error {
    NSString *raw = settings[@"webdavUrl"] ?: @"", *user = settings[@"webdavUser"] ?: @"";
    if (![raw isKindOfClass:[NSString class]] || ![user isKindOfClass:[NSString class]] ||
        Matches(user, @"[:\\p{Cc}]")) return Fail(error, @"INVALID_CONFIG");
    if (raw.length) {
        // Check the literal authority too: older NSURL parsers accept empty userinfo
        // and can disagree about backslashes, percent escapes and port delimiters.
        NSURL *url = [NSURL URLWithString:raw];
        if (!Matches(raw, @"(?i)\\Ahttps?://(?:[a-z0-9._-]+|\\[[0-9a-f:.]+\\])(?::[0-9]{1,5})?(?:/[^?#\\\\\\s\\p{Cc}]*)?\\z") ||
            !url.host.length || url.user || url.password || url.query || url.fragment ||
            (url.port && (url.port.integerValue < 1 || url.port.integerValue > 65535))) return Fail(error, @"WEBDAV_URL");
        if (![url.scheme.lowercaseString isEqual:@"https"] && ![secrets[@"webdavAllowInsecure"] isEqual:@YES])
            return Fail(error, @"WEBDAV_HTTPS_REQUIRED");
    }
    if ((!raw.length || !user.length) && ([settings[@"webdavAutoSyncOnChange"] isEqual:@YES] ||
        [secrets[@"webdavPassword"] length] || [secrets[@"webdavPassphrase"] length])) return Fail(error, @"CONFIG_MISSING");
    if ([settings[@"webdavEncrypt"] isEqual:@YES] && ![secrets[@"webdavPassphrase"] length])
        return Fail(error, @"MHT1_PASSPHRASE_REQUIRED");
    return YES;
}

- (instancetype)initWithSettings:(NSDictionary *)settings secrets:(NSDictionary *)secrets
                         current:(BOOL (^)(void))current error:(NSError **)error {
    if (!(self = [super init]) || ![MHTWebDAVClient validateSettings:settings secrets:secrets error:error]) return nil;
    NSString *url = settings[@"webdavUrl"], *user = settings[@"webdavUser"];
    if (!url.length || !user.length || ![secrets[@"account"] isEqual:@[url, user]]) {
        Fail(error, @"CONFIG_MISSING");
        return nil;
    }
    NSRange lastSlash = [url rangeOfString:@"/" options:NSBackwardsSearch];
    if ([url.lowercaseString hasSuffix:@".json"] && lastSlash.location > NSMaxRange([url rangeOfString:@"://"])) {
        _data = url;
        _base = _test = [url substringToIndex:NSMaxRange(lastSlash)];
    } else {
        _test = [url hasSuffix:@"/"] ? url : [url stringByAppendingString:@"/"];
        _base = [_test stringByAppendingString:@"MacroHardTodo/"];
        _data = [_base stringByAppendingString:@"data.json"];
    }
    _auth = Basic(user, secrets[@"webdavPassword"]);
    _insecure = [secrets[@"webdavAllowInsecure"] isEqual:@YES];
    _current = [current copy];
    return self;
}

- (MHTDAVResponse *)request:(NSString *)method url:(NSString *)url body:(NSData *)body
                   headers:(NSDictionary *)headers error:(NSError **)error {
    if (body.length > MHTDAVLimit) { Fail(error, @"WEBDAV_TOO_LARGE"); return nil; }
    NSURL *target = [NSURL URLWithString:url];
    if (!target || target.user || target.password || target.query || target.fragment) {
        Fail(error, @"WEBDAV_URL");
        return nil;
    }
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:target
        cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:45];
    request.HTTPMethod = method;
    request.HTTPShouldHandleCookies = NO;
    request.HTTPBody = body;
    [request setValue:_auth forHTTPHeaderField:@"Authorization"];
    [request setValue:@"identity" forHTTPHeaderField:@"Accept-Encoding"];
    for (NSString *key in headers) [request setValue:headers[key] forHTTPHeaderField:key];
    for (NSUInteger attempt = 0; _current(); attempt++) {
        MHTDAVResponse *result = [[MHTDAVResponse alloc] init];
        result.insecure = _insecure;
        [result perform:request current:_current];
        if (result.failure) { Fail(error, result.failure); return nil; }
        NSInteger status = result.status;
        if (status == 429 && attempt < 2) {
            NSDate *until = [NSDate dateWithTimeIntervalSinceNow:RetryDelay(result.retryAfter)];
            while (_current() && until.timeIntervalSinceNow > 0) [NSThread sleepForTimeInterval:0.1];
            continue;
        }
        // A 202 is pending and a 207 may contain per-resource failures. Neither
        // proves a PUT committed, so never cache its ETag or mark a file uploaded.
        BOOL accepted = [method isEqual:@"PUT"] ? (status == 200 || status == 201 || status == 204) :
            (status >= 200 && status < 300);
        if (accepted || ([method isEqual:@"GET"] && (status == 404 || status == 304)) ||
            ([method isEqual:@"PUT"] && status == 412) || ([method isEqual:@"MKCOL"] && status == 405)) return result;
        Fail(error, [NSString stringWithFormat:@"WEBDAV_HTTP_%ld", (long)status]);
        return nil;
    }
    Fail(error, @"CONFIG_CHANGED");
    return nil;
}

- (BOOL)testConnection:(NSError **)error {
    NSString *xml = @"<?xml version=\"1.0\" encoding=\"utf-8\"?><d:propfind xmlns:d=\"DAV:\"><d:prop><d:resourcetype/></d:prop></d:propfind>";
    return [self request:@"PROPFIND" url:_test body:[xml dataUsingEncoding:NSUTF8StringEncoding]
        headers:@{@"Depth":@"0", @"Content-Type":@"application/xml; charset=utf-8"} error:error] != nil;
}

- (BOOL)createCollections:(NSError **)error {
    if (![_test isEqual:_base] && ![self request:@"MKCOL" url:_test body:nil headers:nil error:error]) return NO;
    return [self request:@"MKCOL" url:_base body:nil headers:nil error:error] && [self createAttachments:error];
}

- (BOOL)createAttachments:(NSError **)error {
    return [self request:@"MKCOL" url:[_base stringByAppendingString:@"attachments"] body:nil headers:nil error:error] != nil;
}

- (MHTDAVResponse *)getDatabaseIfNoneMatch:(NSString *)etag error:(NSError **)error {
    NSString *tag = Validator(etag);
    MHTDAVResponse *get = [self request:@"GET" url:_data body:nil headers:tag ? @{@"If-None-Match":tag} : nil error:error];
    if (get.status == 304 && (!tag || (get.etag && ![get.etag isEqual:tag]))) {
        Fail(error, @"WEBDAV_CONFLICT");
        return nil;
    }
    return get;
}

- (MHTDAVResponse *)putDatabase:(NSData *)body creating:(BOOL)creating etag:(NSString *)etag error:(NSError **)error {
    NSMutableDictionary *headers = [NSMutableDictionary dictionary];
    headers[@"Content-Type"] = body.length && *(const char *)body.bytes == '{' ? @"application/json" : @"application/octet-stream";
    if (creating) headers[@"If-None-Match"] = @"*";
    else if ([Validator(etag) hasPrefix:@"\""]) headers[@"If-Match"] = etag;
    return [self request:@"PUT" url:_data body:body headers:headers error:error];
}

- (NSData *)download:(NSString *)relativePath error:(NSError **)error {
    MHTDAVResponse *get = [self request:@"GET" url:[_base stringByAppendingString:relativePath] body:nil headers:nil error:error];
    if (get && get.status != 200) { Fail(error, @"ATTACHMENT_DOWNLOAD"); return nil; }
    return get.body;
}

- (BOOL)upload:(NSData *)data path:(NSString *)relativePath error:(NSError **)error {
    MHTDAVResponse *put = [self request:@"PUT" url:[_base stringByAppendingString:relativePath] body:data
        headers:@{@"Content-Type":@"application/octet-stream"} error:error];
    if (put.status == 412) return Fail(error, @"ATTACHMENT_CONFLICT");
    return put != nil;
}
@end
