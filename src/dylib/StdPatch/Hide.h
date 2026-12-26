#import "StdPatch/StdPatch.h"

void RTInstallHide(RTPatch *patch);
void RTApplyHide(RTPatch *patch);
NSString *RTVerifyHide(RTPatch *patch);

/// How small something is when it starts to fade in, around its middle.
CATransform3D RTShrunk(CALayer *layer);
