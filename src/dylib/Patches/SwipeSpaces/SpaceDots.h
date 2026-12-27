#import <AppKit/AppKit.h>

/// The dots below the sidebar in Compact, one for each space. Radian only makes its own there, so these are drawn
/// to its measurements.
@interface RTSpaceDots : NSView
/// Called with the number of a dot when it's clicked.
@property (nonatomic, copy) void (^pick)(NSUInteger index);
- (void)showNames:(NSArray<NSString *> *)names active:(NSUInteger)active;
@end
