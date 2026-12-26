#import "Sockets.h"

// The control socket: one JSON request per line, {"id", "method", "params"}, answered with {"id", "result"} or
// {"id", "error"}. The other side is radian-cli.

/// `endpoint` is what programs need to connect to DevTools.
void RTControlAccept(RTConnection *connection, NSDictionary *endpoint);
/// The page in front, as the DevTools server answers for it.
NSData *RTControlActive(void);
void RTControlClose(void);
