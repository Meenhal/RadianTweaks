# RadianTweaks

Small tweaks for [Radian](https://radian.to), with a page of their own in Radian's settings.

Unofficial and not affiliated with Lustral Studio. Needs Apple silicon and macOS 27. Tested with Radian 27.5.8.

## Install

Open Radian at least once first. Then, with Xcode's command line tools installed:

    make install

Quit and reopen Radian, then open **Settings > Tweaks**. If macOS blocks the change, allow your terminal under **System Settings > Privacy & Security > App Management**.

`make uninstall` puts the original Radian back.

## Updating Radian

Radian has a notice for modified copies that says they don't get updates. To update, run `make uninstall`, reopen Radian and let it update, then run `make install` again.

## What it changes

Radian's Sparkle framework gets one extra load command and an ad-hoc signature. Radian's own executable keeps its developer's signature. The original framework, the add-on and your tweak settings are in `~/Library/Application Support/RadianTweaks`.

The add-on runs inside Radian and can be replaced by any software running as you, so only install it if you're fine with that.

Tweaks is added to the list of pages Radian's settings window draws, so Radian draws and animates it like its own pages. If an update changes how that list is put together, the page is left out until RadianTweaks supports it. Tweaks that were on stay on; `make uninstall` removes them.

If Radian quits twice in a row within ten seconds of opening, the next launch has every tweak off, and **Settings > Tweaks** has a button to turn them back on.

## Adding a tweak

Add a file to `src/dylib/Tweaks`. It shows up in Settings by itself:

```objc
#import "Core/RT.h"

RT_TWEAK {
    tweak.key = @"hideAddTab";
    tweak.title = @"Hide Add Tab Button";
    tweak.section = @"Sidebar";
    RTHidesViews(tweak, @"SidebarAddTabRow");
}
```

For anything else, set `classes`, `install` and `changed` yourself. `src/dylib/Core/RT.h` explains them. A tweak whose classes are missing from the installed Radian says "Needs an update" and does nothing.

## Testing

    make dev                                            # builds into a separate copy of Radian
    dev/run demo Tweaks "Hide Add Tab Button"           # presses those, saves build/dev/demo.png

The copy has its own browsing data but shares Radian's preferences. `make dev` sets it up the first time; run `dev/prepare` again after Radian updates.
