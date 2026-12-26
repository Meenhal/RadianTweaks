#import "Sockets.h"
#import <CommonCrypto/CommonDigest.h>
#import <netinet/in.h>
#import <netinet/tcp.h>
#import <stdatomic.h>
#import <sys/socket.h>
#import <sys/stat.h>
#import <sys/un.h>

enum { kLongestLine = 1 << 20, kLongestRequest = 16 << 10, kMostUnsent = 512 << 20 };
static const uint64_t kLongestMessage = 256 << 20;

static dispatch_queue_t Queue(void) { return dispatch_queue_create("com.radiantweaks.socket", DISPATCH_QUEUE_SERIAL_WITH_AUTORELEASE_POOL); }

/// Takes as long as it needs whatever the strings are, so the time doesn't tell how much of a guess is right.
static BOOL SameSecret(NSString *a, NSString *b) {
    NSData *left = [a dataUsingEncoding:NSUTF8StringEncoding], *right = [b dataUsingEncoding:NSUTF8StringEncoding];
    if (!left || left.length != right.length) return NO;
    return timingsafe_bcmp(left.bytes, right.bytes, left.length) == 0;
}

#pragma mark Connections

@interface RTConnection () {
@protected
    NSMutableData *_input;
@private
    int _socket;
    dispatch_source_t _reader;
    dispatch_queue_t _writes;
    BOOL _shut;  // on _writes
    _Atomic(size_t) _unsent;
}
/// Takes what it can from _input. NO ends the connection.
- (BOOL)parse;
- (void)write:(NSData *)data;
- (void)deliver:(NSData *)message;
@end

@implementation RTConnection

- (instancetype)initWithSocket:(int)socket {
    if (!(self = [super init])) return nil;
    int yes = 1;
    setsockopt(socket, SOL_SOCKET, SO_NOSIGPIPE, &yes, sizeof(yes));
    struct timeval patience = { .tv_sec = 30 };
    setsockopt(socket, SOL_SOCKET, SO_SNDTIMEO, &patience, sizeof(patience));
    _socket = socket;
    _input = [NSMutableData data];
    _writes = Queue();
    _reader = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, socket, 0, Queue());
    // The source keeps the connection until it's cancelled.
    dispatch_source_set_event_handler(_reader, ^{ [self read]; });
    dispatch_source_set_cancel_handler(_reader, ^{
        dispatch_async(self->_writes, ^{
            self->_shut = YES;
            close(socket);
        });
        dispatch_async(dispatch_get_main_queue(), ^{
            void (^closed)(void) = self.closed;
            self.received = nil;
            self.closed = nil;
            if (closed) closed();
        });
    });
    return self;
}

- (void)start { dispatch_activate(_reader); }

- (void)read {
    static const size_t kChunk = 256 << 10;
    NSUInteger had = _input.length;
    _input.length = had + kChunk;
    ssize_t count = recv(_socket, (char *)_input.mutableBytes + had, kChunk, MSG_DONTWAIT);
    int error = errno;
    _input.length = had + MAX(count, 0);
    if (count < 0 && (error == EAGAIN || error == EINTR)) return;
    if (count <= 0 || ![self parse]) dispatch_source_cancel(_reader);
}

- (BOOL)parse { return NO; }

- (void)deliver:(NSData *)message {
    dispatch_async(dispatch_get_main_queue(), ^{ if (self.received) self.received(message); });
}

- (void)write:(NSData *)data {
    if (atomic_fetch_add(&_unsent, data.length) > kMostUnsent) return dispatch_source_cancel(_reader);
    dispatch_async(_writes, ^{
        __block BOOL failed = self->_shut;
        [data enumerateByteRangesUsingBlock:^(const void *bytes, NSRange range, BOOL *stop) {
            for (size_t done = 0; !failed && done < range.length;) {
                ssize_t count = send(self->_socket, (const char *)bytes + done, range.length - done, 0);
                if (count > 0) done += count;
                else if (errno != EINTR) failed = YES;
            }
            *stop = failed;
        }];
        atomic_fetch_sub(&self->_unsent, data.length);
        if (failed) dispatch_source_cancel(self->_reader);
    });
}

- (void)send:(NSData *)message { [self write:message]; }
- (void)close { dispatch_async(_writes, ^{ dispatch_source_cancel(self->_reader); }); }

@end

#pragma mark Lines

@interface RTLines : RTConnection
@end
@implementation RTLines

- (BOOL)parse {
    const char *bytes = _input.bytes;
    NSUInteger start = 0;
    for (const char *end; (end = memchr(bytes + start, '\n', _input.length - start)); start = end - bytes + 1)
        if (end > bytes + start) [self deliver:[NSData dataWithBytes:bytes + start length:end - bytes - start]];
    [_input replaceBytesInRange:NSMakeRange(0, start) withBytes:NULL length:0];
    return _input.length <= kLongestLine;
}

- (void)send:(NSData *)message {
    NSMutableData *line = [message mutableCopy];
    [line appendBytes:"\n" length:1];
    [self write:line];
}

@end

#pragma mark WebSockets

typedef NS_ENUM(uint8_t, Opcode) { More = 0, Text = 1, Binary = 2, Close = 8, Ping = 9, Pong = 10 };

@interface RTWebSocket : RTConnection {
@public
    int port;
    NSString *path, *token;
    NSData *(^answer)(NSString *path);
    void (^accepted)(RTConnection *);
@private
    BOOL _open, _ended;
    NSMutableData *_message;  // the parts so far
}
@end
@implementation RTWebSocket

- (BOOL)respond:(NSString *)status headers:(NSString *)headers body:(NSData *)body {
    NSMutableData *response = [[[NSString stringWithFormat:@"HTTP/1.1 %@\r\n%@\r\n", status, headers] dataUsingEncoding:NSUTF8StringEncoding] mutableCopy];
    if (body) [response appendData:body];
    [self write:response];
    return YES;
}

- (BOOL)refuse:(NSString *)status {
    [self respond:status headers:@"Content-Length: 0\r\nConnection: close\r\n" body:nil];
    _ended = YES;
    [self close];
    return YES;
}

- (BOOL)greet {
    NSData *blank = [NSData dataWithBytesNoCopy:"\r\n\r\n" length:4 freeWhenDone:NO];
    NSRange end = [_input rangeOfData:blank options:0 range:NSMakeRange(0, _input.length)];
    if (end.location == NSNotFound) return _input.length <= kLongestRequest;
    NSString *request = [[NSString alloc] initWithData:[_input subdataWithRange:NSMakeRange(0, end.location)] encoding:NSUTF8StringEncoding];
    [_input replaceBytesInRange:NSMakeRange(0, NSMaxRange(end)) withBytes:NULL length:0];
    NSArray<NSString *> *lines = [request componentsSeparatedByString:@"\r\n"], *first = [lines.firstObject componentsSeparatedByString:@" "];
    if (first.count != 3 || ![first[0] isEqual:@"GET"]) return [self refuse:@"400 Bad Request"];
    NSMutableDictionary<NSString *, NSString *> *headers = [NSMutableDictionary dictionary];
    for (NSString *line in lines) {
        NSRange colon = [line rangeOfString:@":"];
        if (line != lines.firstObject && colon.length) headers[[line substringToIndex:colon.location].lowercaseString] = [[line substringFromIndex:colon.location + 1] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    }
    // A website can reach 127.0.0.1 too. It can't leave out Origin on a WebSocket, or know the token.
    NSString *host = [NSString stringWithFormat:@"%d", port];
    BOOL local = [headers[@"host"] isEqual:[@"127.0.0.1:" stringByAppendingString:host]] || [headers[@"host"] isEqual:[@"localhost:" stringByAppendingString:host]];
    NSURLComponents *address = [NSURLComponents componentsWithString:first[1]];
    NSString *given = nil;
    for (NSURLQueryItem *item in address.queryItems) if ([item.name isEqual:@"token"]) given = item.value;
    if (!local || headers[@"origin"] || !SameSecret(given, token)) return [self refuse:@"403 Forbidden"];
    if ([address.path isEqual:path]) return [self open:headers[@"sec-websocket-key"]];
    _ended = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        NSData *body = self->answer(address.path);
        [self respond:body ? @"200 OK" : @"404 Not Found"
              headers:[NSString stringWithFormat:@"Content-Type: application/json\r\nContent-Length: %lu\r\nConnection: close\r\n", body.length]
                 body:body];
        [self close];
    });
    return YES;
}

- (BOOL)open:(NSString *)key {
    if (!key) return [self refuse:@"426 Upgrade Required"];
    NSData *joined = [[key stringByAppendingString:@"258EAFA5-E914-47DA-95CA-C5AB0DC85B11"] dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char digest[CC_SHA1_DIGEST_LENGTH];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    CC_SHA1(joined.bytes, (CC_LONG)joined.length, digest);  // what the protocol uses
#pragma clang diagnostic pop
    NSString *accept = [[NSData dataWithBytes:digest length:sizeof(digest)] base64EncodedStringWithOptions:0];
    _open = YES;
    dispatch_sync(dispatch_get_main_queue(), ^{ self->accepted(self); });
    return [self respond:@"101 Switching Protocols" headers:[NSString stringWithFormat:@"Upgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: %@\r\n", accept] body:nil];
}

- (void)send:(NSData *)message opcode:(Opcode)opcode {
    uint8_t head[10] = { 0x80 | opcode };
    size_t size = 2;
    uint64_t length = message.length;
    if (length < 126) head[1] = length;
    else {
        int bytes = length < 65536 ? 2 : 8;
        head[1] = bytes == 2 ? 126 : 127;
        for (int i = 0; i < bytes; i++) head[size++] = length >> (8 * (bytes - 1 - i));
    }
    NSMutableData *frame = [NSMutableData dataWithCapacity:size + message.length];
    [frame appendBytes:head length:size];
    [frame appendData:message];
    [self write:frame];
}

- (void)send:(NSData *)message { [self send:message opcode:Text]; }

- (BOOL)parse {
    if (!_open && !_ended && ![self greet]) return NO;
    if (_ended) _input.length = 0;
    if (_ended || !_open) return YES;
    NSUInteger used = 0;
    BOOL fine = YES;
    for (;;) {
        uint8_t *bytes = (uint8_t *)_input.mutableBytes + used;
        NSUInteger left = _input.length - used, head = 2;
        if (left < head) break;
        uint64_t length = bytes[1] & 0x7F;
        int extra = length == 126 ? 2 : length == 127 ? 8 : 0;
        head += extra + 4;
        if (left < head) break;
        if (extra) length = 0;
        for (int i = 0; i < extra; i++) length = length << 8 | bytes[2 + i];
        // Programs have to mask what they send.
        if (!(bytes[1] & 0x80) || bytes[0] & 0x70 || length > kLongestMessage || _message.length + length > kLongestMessage) { fine = NO; break; }
        if (left < head + length) break;
        const uint8_t *mask = bytes + head - 4;
        uint8_t *data = bytes + head;
        for (uint64_t i = 0; i < length; i++) data[i] ^= mask[i & 3];
        BOOL last = bytes[0] & 0x80;
        Opcode opcode = bytes[0] & 0x0F;
        used += head + length;
        if (opcode == Ping) [self send:[NSData dataWithBytes:data length:length] opcode:Pong];
        else if (opcode == Close) {
            [self send:[NSData dataWithBytes:data length:MIN(length, 2)] opcode:Close];
            _ended = YES;
            [self close];
            break;
        } else if (opcode <= Binary) {
            if (last && !_message) [self deliver:[NSData dataWithBytes:data length:length]];
            else {
                if (!_message) _message = [NSMutableData data];
                [_message appendBytes:data length:length];
                if (last) {
                    [self deliver:_message];
                    _message = nil;
                }
            }
        }
    }
    [_input replaceBytesInRange:NSMakeRange(0, used) withBytes:NULL length:0];
    return fine;
}

@end

#pragma mark Listeners

@implementation RTListener {
    dispatch_source_t _source;
}

- (instancetype)initWithSocket:(int)socket accepted:(void (^)(int client))accepted {
    if (!(self = [super init])) return nil;
    _source = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, socket, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(_source, ^{
        int client = accept(socket, NULL, NULL);
        if (client < 0) return;
        fcntl(client, F_SETFD, FD_CLOEXEC);  // Radian starts other programs, which mustn't get it
        accepted(client);
    });
    dispatch_source_set_cancel_handler(_source, ^{ close(socket); });
    dispatch_activate(_source);
    return self;
}

static int Listen(int family, const struct sockaddr *address, socklen_t size) {
    int listener = socket(family, SOCK_STREAM, 0);
    if (listener < 0) return -1;
    fcntl(listener, F_SETFD, FD_CLOEXEC);
    if (!bind(listener, address, size) && !listen(listener, 64)) return listener;
    close(listener);
    return -1;
}

+ (instancetype)lines:(NSString *)path accepted:(void (^)(RTConnection *))accepted {
    struct sockaddr_un address = { .sun_family = AF_UNIX };
    if (strlcpy(address.sun_path, path.fileSystemRepresentation, sizeof(address.sun_path)) >= sizeof(address.sun_path)) return nil;
    unlink(address.sun_path);
    mode_t mask = umask(077);
    int listener = Listen(AF_UNIX, (struct sockaddr *)&address, sizeof(address));
    umask(mask);
    if (listener < 0) return nil;
    return [[self alloc] initWithSocket:listener accepted:^(int client) {
        uid_t user;
        gid_t group;
        if (getpeereid(client, &user, &group) || user != getuid()) return (void)close(client);
        RTLines *connection = [[RTLines alloc] initWithSocket:client];
        accepted(connection);
        [connection start];
    }];
}

+ (instancetype)webSockets:(NSString *)path token:(NSString *)token answer:(NSData *(^)(NSString *))answer accepted:(void (^)(RTConnection *))accepted {
    struct sockaddr_in address = { .sin_family = AF_INET, .sin_addr.s_addr = htonl(INADDR_LOOPBACK) };
    int listener = Listen(AF_INET, (struct sockaddr *)&address, sizeof(address));
    if (listener < 0) return nil;
    socklen_t size = sizeof(address);
    getsockname(listener, (struct sockaddr *)&address, &size);
    int port = ntohs(address.sin_port);
    RTListener *made = [[self alloc] initWithSocket:listener accepted:^(int client) {
        int yes = 1;
        setsockopt(client, IPPROTO_TCP, TCP_NODELAY, &yes, sizeof(yes));
        RTWebSocket *connection = [[RTWebSocket alloc] initWithSocket:client];
        connection->port = port;
        connection->path = path;
        connection->token = token;
        connection->answer = answer;
        connection->accepted = accepted;
        [connection start];
    }];
    made->_port = port;
    return made;
}

- (void)close { dispatch_source_cancel(_source); }

@end
