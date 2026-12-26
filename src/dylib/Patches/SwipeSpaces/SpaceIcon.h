#import <AppKit/AppKit.h>

/// Changes the space's icon in the toolbar the way Compact changes the one in its sidebar. Radian just swaps it.
/// Call this when another space shows, before that's drawn.
void RTAnimateSpaceIcon(NSWindow *window);
