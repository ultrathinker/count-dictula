/* Downloads the speech models that do not come with the program. See host.h. */
#include "host.h"

#import <CommonCrypto/CommonDigest.h>
#import <Foundation/Foundation.h>

@interface DictulaFetch : NSObject <NSURLSessionDataDelegate>
@property(strong) NSMutableData *data;
@property(strong) NSURLSession *session;
@property(copy) NSString *sha256;
@property uint64_t size;
@property double shown;
@property(atomic) uint32_t state;
@property(atomic) uint64_t done;
@end

@implementation DictulaFetch
- (void)endWith:(uint32_t)state {
    if (self.state == DICTULA_FETCH_RUNNING) self.state = state;
    [self.session invalidateAndCancel];
    dictula_ui_wake();
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveResponse:(NSURLResponse *)response
    completionHandler:(void (^)(NSURLSessionResponseDisposition))answer {
    (void)session;
    (void)task;
    bool good = [response isKindOfClass:NSHTTPURLResponse.class] && ((NSHTTPURLResponse *)response).statusCode == 200;
    answer(good ? NSURLSessionResponseAllow : NSURLSessionResponseCancel);
    if (!good) [self endWith:DICTULA_FETCH_WRONG_FILE];
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
    (void)session;
    (void)task;
    if (self.state != DICTULA_FETCH_RUNNING) return;
    if (self.data.length + data.length > self.size) {
        [self endWith:DICTULA_FETCH_WRONG_FILE];
        return;
    }
    [self.data appendData:data];
    self.done = self.data.length;
    double now = NSProcessInfo.processInfo.systemUptime;
    if (now - self.shown > 0.06) {
        self.shown = now;
        dictula_ui_wake();
    }
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    (void)session;
    (void)task;
    if (self.state != DICTULA_FETCH_RUNNING) return;
    if (error || self.data.length != self.size) {
        [self endWith:DICTULA_FETCH_NO_CONNECTION];
        return;
    }
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(self.data.bytes, (CC_LONG)self.data.length, hash);
    NSMutableString *hex = [NSMutableString string];
    for (size_t i = 0; i < sizeof hash; i++) [hex appendFormat:@"%02x", hash[i]];
    [self endWith:[hex isEqualToString:self.sha256] ? DICTULA_FETCH_READY : DICTULA_FETCH_WRONG_FILE];
}
@end

static DictulaFetch *g_fetch; /* guarded by @synchronized on the class */

static DictulaFetch *current(void) {
    @synchronized(DictulaFetch.class) { return g_fetch; }
}

/* Makes `next` the current download and returns the one before. */
static DictulaFetch *replace(DictulaFetch *next) {
    @synchronized(DictulaFetch.class) {
        DictulaFetch *before = g_fetch;
        g_fetch = next;
        return before;
    }
}

void dictula_fetch_stop(void) {
    @autoreleasepool {
        DictulaFetch *before = replace(nil);
        before.state = DICTULA_FETCH_NONE;
        [before.session invalidateAndCancel];
    }
}

void dictula_fetch_start(const uint8_t *url, size_t url_len, uint64_t size, const uint8_t *sha256, size_t sha256_len) {
    dictula_fetch_stop();
    @autoreleasepool {
        NSString *text = [[NSString alloc] initWithBytes:url length:url_len encoding:NSUTF8StringEncoding];
        DictulaFetch *fetch = [[DictulaFetch alloc] init];
        fetch.sha256 = [[NSString alloc] initWithBytes:sha256 length:sha256_len encoding:NSUTF8StringEncoding];
        fetch.size = size;
        fetch.state = DICTULA_FETCH_WRONG_FILE;
        NSURL *address = [text hasPrefix:@"https://"] ? [NSURL URLWithString:text] : nil;
        if (address && size > 0 && size < 512u << 20) {
            fetch.state = DICTULA_FETCH_RUNNING;
            fetch.data = [NSMutableData dataWithCapacity:size];
            NSURLSessionConfiguration *plan = NSURLSessionConfiguration.ephemeralSessionConfiguration;
            plan.timeoutIntervalForRequest = 15;
            plan.HTTPAdditionalHeaders = @{@"User-Agent" : @"CountDictula", @"Accept-Encoding" : @"identity"};
            fetch.session = [NSURLSession sessionWithConfiguration:plan delegate:fetch delegateQueue:nil];
            [[fetch.session dataTaskWithURL:address] resume];
        }
        replace(fetch);
    }
}

uint32_t dictula_fetch_state(void) {
    @autoreleasepool {
        DictulaFetch *fetch = current();
        return fetch ? fetch.state : DICTULA_FETCH_NONE;
    }
}

uint64_t dictula_fetch_done(void) {
    @autoreleasepool { return current().done; }
}

size_t dictula_fetch_take(uint8_t *out, size_t cap) {
    @autoreleasepool {
        DictulaFetch *fetch = current();
        if (fetch.state != DICTULA_FETCH_READY || fetch.data.length > cap) return 0;
        size_t size = fetch.data.length;
        memcpy(out, fetch.data.bytes, size);
        replace(nil);
        return size;
    }
}
