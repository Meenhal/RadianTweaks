#import <Foundation/Foundation.h>

// The two ways in for programs on this Mac: a Unix socket with a JSON message per line, and a WebSocket on 127.0.0.1.
// Everything here is called on the main thread, and calls back on it.

@interface RTConnection : NSObject
@property (nonatomic, copy) void (^received)(NSData *message);
@property (nonatomic, copy) void (^closed)(void);
- (void)send:(NSData *)message;
/// Sends what's left first.
- (void)close;
@end

@interface RTListener : NSObject
/// Only programs of the same user get in. Nil if it can't be made.
+ (instancetype)lines:(NSString *)path accepted:(void (^)(RTConnection *))accepted;
/// `path` is the WebSocket's. `answer` gives the body for any other address, or nil if there's none. Both need the token.
+ (instancetype)webSockets:(NSString *)path token:(NSString *)token answer:(NSData *(^)(NSString *path))answer accepted:(void (^)(RTConnection *))accepted;
@property (nonatomic, readonly) int port;
/// Its connections stay open.
- (void)close;
@end
