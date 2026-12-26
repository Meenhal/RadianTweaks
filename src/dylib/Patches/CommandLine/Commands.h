#import <Foundation/Foundation.h>
@class RTBrowserWindow;

/// Picks from one of Radian's menus for this window, without bringing it to the front.
void RTRunMenuItem(NSString *menu, NSString *title, RTBrowserWindow *window, void (^done)(BOOL ran));
