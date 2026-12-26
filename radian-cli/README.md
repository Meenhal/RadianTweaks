# The radian command

This is a changed copy of [Ardia's command line tool](https://github.com/ardia-browser/plugins/tree/8a64a37/plugins/cli) 0.12.2, commit `8a64a37`, under the [Apache License 2.0](LICENSE). It isn't made or supported by Ardia.

What's different:

- It's called `radian`, talks to RadianTweaks, and page commands don't need `browse` in front of them.
- These are gone: usage counting, updating itself, feedback, computer use, themes, config, plugins, userscripts, hooks files, other computers, folder icons and colors, the separate launcher, and everything for Linux and Windows.
- The help and the skill for agents are written for Radian.
- `--lean` works through DevTools, because Radian has no filter of its own.

`vendor/axe.min.js` is [axe-core](https://github.com/dequelabs/axe-core) 4.10.3, unchanged, under the [Mozilla Public License 2.0](vendor/axe-core-LICENSE). The finished program contains [Bun](https://github.com/oven-sh/bun/blob/main/LICENSE.md).

`make build/radian` in the folder above builds it.
