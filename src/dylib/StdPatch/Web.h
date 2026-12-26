#import "StdPatch/StdPatch.h"

/// The web page a message came from. If its tab has moved on or closed, nothing here does anything.
@interface RTWebPage : NSObject
/// The site the page is on, like https://example.com. It's checked with the browser and not only the page.
/// Nil for a frame inside a page, and for a page people aren't typing or clicking in.
- (void)findOrigin:(void (^)(NSString *origin))done;
/// Fires a CustomEvent in the page.
- (void)send:(NSString *)event detail:(NSDictionary *)detail;
@end

BOOL RTHasWebPages(void);

/// Runs a script in every page of every tab, before the page's own, frames included. It's a function that's
/// given another function, for sending text to received. The site can't reach that one. Only one tweak can use this.
/// failed is called if Radian's browser engine turns out to be different.
void RTInstallPageScript(NSString *function, void (^received)(RTWebPage *page, NSString *text), void (^failed)(void));

/// Pages that are already open keep the script when it's turned off, so received still has to answer them.
void RTSetPageScriptOn(BOOL on);
