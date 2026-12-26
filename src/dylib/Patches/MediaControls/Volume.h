#import <AppKit/AppKit.h>

/// The volume of what's playing in the page of a tab, given by the view that holds the page. macOS and the browser
/// engine don't have one for tabs, so this changes the page's own players. Answers with -1 if there's none it can reach,
/// like one in a frame of another site.
void RTFindVolume(NSView *container, void (^done)(double volume));
/// For the page that was found last.
void RTSetVolume(double volume, void (^done)(void));
