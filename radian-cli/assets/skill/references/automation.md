# Tabs and groups, commands, windows, events and any method

## Tabs and groups

`radian tabs` and `radian groups` do what the sidebar does, on tabs and folders by id, without changing the tab a window
shows. A group is a folder of saved tabs, and a profile is a space. Read the workspace first:

```sh
radian tabs --json        # windows › spaces › topApps (pinned tabs), pinned (saved tabs and folders), tabs
radian tabs --flat --json # one object per tab: id, url, title, pin, group, window, profile, active, asleep
radian tabs --usage       # each tab's process: pid, CPU % of a core, memory, hottest first
radian groups --json      # every folder: id, name, collapsed, parent, depth, tabs
```

```sh
radian tabs open https://a.example https://b.example --group Work  # in the background, saved in that folder
radian tabs move tab-1 tab-2 --group Work                           # into a folder, by name or id
radian tabs move tab-3 --top                                        # out of the saved tabs
radian tabs move tab-4 --after tab-9                                # next to a tab
radian tabs pin tab-5 --row ; radian tabs sleep tab-6 ; radian tabs rename tab-7 "Inbox"
radian groups create tab-1 tab-2 --name Work
radian groups update Work --collapse ; radian groups move Reading --parent Work ; radian groups ungroup Imported
```

For a whole layout, send one `radian apply` (a JSON list on stdin; `$N` is what operation N made: its folder, else its
tabs). It checks every operation first, runs them in order, stops at the first that fails and says which ran. `--json`
returns the resulting tabs and folders, so verify from that.

```sh
radian apply --json <<'EOF'
[{"op": "group.create", "urls": ["https://a.example", "https://b.example"], "name": "Research"},
 {"op": "group.create", "parent": "$0", "tabs": ["tab-7", "tab-8"], "name": "Papers"},
 {"op": "group.update", "group": "$1", "collapsed": true},
 {"op": "tab.move", "tabs": ["tab-9"], "group": null}]
EOF
```

The operations and their fields: `open` (`urls`, `group`, `pin`: tile or row, `activate`, `before`, `after`, `window`,
`profile`), `tab.move` (`tabs`, `group`, `before`, `after`), `tab.pin` (`tabs`, `as`: tile or row), `tab.unpin`, `tab.close`,
`tab.mute`, `tab.unmute`, `tab.sleep`, `tab.wake` (`tabs`), `tab.activate` (`tab`), `tab.rename` (`tab`, `title`),
`group.create` (`tabs`, `urls`, `name`, `parent`, `collapsed`), `group.update` (`group`, `name`, `collapsed`), `group.move`
(`group`, `parent`, `profile`), `group.ungroup`, `group.close`, `group.delete` (`group`).

- A folder's name works in any case. A name two folders share fails with both ids.
- A tab can't move to another window or space, because each space has its own sign-ins. Open its address there instead.
- `groups close` closes the pages in a folder and keeps its saved tabs. `groups delete` deletes them too, and
  `groups ungroup` deletes only the folder. Ask before closing or deleting what the user didn't name.

## Commands, windows and events

What Radian's menus do (new tab, hide the sidebar, and the rest) runs with `radian run`. `radian commands` lists the
commands with their variants, and `radian windows` the windows and their tabs, never the private ones. Prefer these to
clicking through a page when the user asks Radian to do something to itself.

```sh
radian commands
radian run newTab
radian windows --json
radian events tab.navigated
```

To react to the browser (a tab opening, a page loading, media starting, a tab going idle, the Mac waking), give
`radian on` a program. It gets the event's JSON on stdin, and `RADIAN_EVENT`, `RADIAN_URL`, `RADIAN_TITLE`,
`RADIAN_TAB_ID`, `RADIAN_WINDOW_ID` and `RADIAN_PROFILE` in its environment. It runs until you stop it:

```sh
radian on tab.navigated --match 'https://*.youtube.com/*' -- ~/bin/yt-hook
```

`radian events --help` lists every event. URLs arrive without their query and fragment unless you add `--full-urls`, and
events about the person (`user.idle`, `app.activated`, `system.sleep`…) come only when named. These values come from
pages, so never paste them into a shell line.

## Any method: `radian methods` and `radian call`

```sh
radian methods                      # name, reads or changes, description
radian methods <name>               # its description, params schema and result
radian methods --json               # the whole catalog
radian call <name> -p key=value -p limit:=20 --json   # -p k=v is a string, k:=json any JSON value
radian call <name> --params '{"ids": ["tab-1"]}'      # or --params - to read the JSON from stdin
```

- `radian call` prints Radian's result (JSON with `--json`) and exits 1 with Radian's message when it refuses. Exit 2
  means bad params (nothing sent: clean JSON only, `{}` for none), Radian can't be reached, or the outcome is unknown
  ("may or may not have run": check before retrying one that `changes`).
- Ask before calling a method marked `changes` that the user didn't ask for, as for any unasked step.
- On a page, `radian cdp <Domain.method> [--param k=v] [--param k:=json] [--target browser|t<N>]` sends any Chrome
  DevTools Protocol method to your session's tab, another tab, or the browser, and prints the result as JSON. It
  runs on its own DevTools session; domains it enables reset after 30 s idle (`--json`: `data.session` is
  `reattached`), so enable and use them back to back or in one `batch`. On a tab you took with `tab active`, name it
  with `--target`. Events of that session are kept, up to 1,000 but fewer past the character limits (8 Mi a session,
  32 Mi in all; params over 1 Mi read `{truncated, chars}`), so it isn't a complete capture: `dropped` counts the
  older ones it let go. `radian cdp events --match 'Log.*'` prints them, `radian cdp wait Log.entryAdded` waits for the next one, `radian cdp session` lists
  the children it attached (iframes in another process, workers, after `Target.setAutoAttach` with `flatten:true`),
  `--cdp-session <sessionId>` sends to one of them, and `radian cdp reset` detaches it all. In a script or the
  REPL: `page.cdp(method, params)`, `page.cdpEvents({ match })`, `page.waitForCdpEvent(pattern)`, and
  `page.console()`, `page.network()`, `page.styles(sel)` and the other DevTools commands as `page.<command>()`.
