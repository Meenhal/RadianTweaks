#import "Sockets.h"
@class RTRadianTab;

// Chrome DevTools Protocol for programs, through the messages CEF takes for each page. CEF only has connections to
// pages, so what the protocol calls the browser is put together from those and from Radian itself. Private windows
// are left out of everything.

void RTDevToolsAccept(RTConnection *connection);
/// Ends every program's connection.
void RTDevToolsClose(void);
/// The protocol's id for the browser.
NSString *RTDevToolsBrowser(void);
/// Its id for a tab's page. Nil while the tab is asleep or not ready.
NSString *RTTargetOfTab(RTRadianTab *tab);
/// How much time the process of a tab's page has used, which tells which process that is. 0 if there's none.
void RTProcessTimeOfTab(RTRadianTab *tab, void (^done)(double seconds));
