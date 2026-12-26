#import <AppKit/AppKit.h>
@class RTBrowserWindow, RTRadianTab;

// What people can do to tabs, done by Radian itself, so its sidebar follows. None of it brings Radian to the front.

/// Radian's windows without the private ones, the one used last first.
NSArray<RTBrowserWindow *> *RTNormalWindows(void);
RTRadianTab *RTTabWithIdentifier(NSString *identifier, RTBrowserWindow **window);
RTBrowserWindow *RTWindowWithIdentifier(NSString *identifier);

/// Opens it in this space of the window. Nil and -1 are the window used last and the space it's showing.
/// `done` gets nil if it didn't open.
void RTOpenTab(NSString *url, BOOL active, RTBrowserWindow *window, NSInteger space, void (^done)(NSString *identifier));
/// Calls `done` once `ready` is YES, or gives up after a few seconds.
void RTWaitUntil(BOOL (^ready)(void), void (^done)(BOOL ready));

// These are NO if Radian can't do that to this tab.
BOOL RTCloseTab(RTRadianTab *tab);
BOOL RTShowTab(RTRadianTab *tab);
BOOL RTPinTab(RTRadianTab *tab, BOOL pinned);
/// Puts it at this place in its window's list of tabs.
BOOL RTMoveTab(RTRadianTab *tab, NSInteger index);
BOOL RTMuteTab(RTRadianTab *tab, BOOL muted);
/// Radian keeps the page of the tab that's showing, and of ones that are in use.
BOOL RTSleepTab(RTRadianTab *tab);
/// Loads its page without showing it.
BOOL RTWakeTab(RTRadianTab *tab, RTBrowserWindow *window);
