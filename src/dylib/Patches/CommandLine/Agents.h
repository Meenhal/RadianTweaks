#import <AppKit/AppKit.h>
@class RTBrowserWindow, RTRadianTab, RTSavedItem;

// The switch that keeps agents to the tabs they opened, in a folder of their own. Everything programs can ask for goes
// through the first few of these.

/// If that's on.
BOOL RTAgentsApart(void);
/// The tabs and saved tabs programs may know about. All of them while it's off.
NSArray<RTRadianTab *> *RTTabsForAgents(RTBrowserWindow *window);
NSArray<RTSavedItem *> *RTSavedForAgents(RTBrowserWindow *window);
/// The agents' folder in a space, if there's one now.
NSString *RTAgentFolder(RTBrowserWindow *window, NSInteger space);

/// A program opened this tab, or a page of one did.
void RTAgentOpened(NSString *tab);
/// A program is done with this saved tab, which isn't open.
void RTAgentClosed(NSString *saved);
/// These went into this folder of the agents' own.
void RTAgentFiled(NSArray<NSString *> *tabs, NSString *folder);
/// Looks soon whether there's something to put away.
void RTTidyAgents(void);
