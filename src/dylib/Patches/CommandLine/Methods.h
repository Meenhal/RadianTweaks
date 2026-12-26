#import "Sockets.h"
@class RTRadianTab;

// What programs can ask for on the control socket. Each file that adds methods has one function here.

/// Give a result, or the code and text of a problem.
typedef void (^RTReply)(id result, NSString *problem, NSString *message);
typedef void (^RTMethod)(NSDictionary *parameters, RTReply reply);

void RTAddMethod(NSString *name, NSString *area, NSString *description, BOOL changes, NSDictionary *parameters, RTMethod method);
NSDictionary *RTSchema(NSArray<NSString *> *required, NSDictionary *properties);

/// true or false in JSON. Comparisons are numbers to @().
#define RTFlag(...) ((__VA_ARGS__) ? @YES : @NO)

/// Nil unless it's text with something in it.
NSString *RTText(id value);

/// Ends every connection, and lets programs in again if they were.
void RTRestartCommandLine(void);

void RTAddLayoutMethods(void);
void RTAddCommandMethods(void);
void RTAddFileMethods(void);
/// Deletes what those made, and the description of the connection.
void RTRemoveFiles(void);

void RTSubscribe(RTConnection *connection, NSDictionary *parameters, RTReply reply);
void RTEndEvents(void);
