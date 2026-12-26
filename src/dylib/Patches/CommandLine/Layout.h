#import <Foundation/Foundation.h>
@class RTBrowserWindow;

// Changes to folders for Agents.m. They wait until no program is changing something.

/// Puts tabs in the agents' folder of the space they're in, and makes it if there's none.
void RTFileAgentTabs(NSArray<NSString *> *tabs, RTBrowserWindow *window, BOOL collapsed, void (^done)(BOOL worked));
/// Takes a saved tab out of the sidebar. NO if it can't now, because its folder is closed for example.
BOOL RTForgetSaved(NSString *saved, RTBrowserWindow *window);
/// With everything in it.
void RTDeleteFolder(NSString *folder, RTBrowserWindow *window);
