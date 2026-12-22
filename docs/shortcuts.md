[Kermo documentation](../README.md#documentation)

# Keyboard shortcuts

Every shortcut in Kermo, grouped by what it does. Press F1 in the app for the list of command shortcuts, generated from your current keymap.

Keys are written as on the Mac's menus: ⌃ Control, ⌥ Option, ⇧ Shift, ⌘ Command, always in that order (⌃⌥⇧⌘), so ⇧⌘P means Shift, Command and P together. A slash separates the keys of paired actions: "Copy / Move: F5 / F6".

- **Find any command** with ⇧⌘P: it is listed with its first shortcut. (The viewer and editor keys and mouse marking aren't commands, so search doesn't list them.)
- **Function keys:** F1–F10 and ⇧F4, ⇧F5, ⇧F6, ⇧F8 also work as ⌥ plus the digit (⌥0 is F10, ⌥⇧6 is ⇧F6), because Mac function keys control media by default. The other F-key shortcuts (⇧F2, ⇧F10, ⌥F1, ⌥F5, ⌥F7, ⌥F9, ⌥F10) have no digit twin: use fn, or remap them.
- **Text fields** (path entry, the command line, dialogs) take the usual ⌘X, ⌘C, ⌘V, ⌘A and ⌘Z.
- **Questions:** ⎋ is Cancel. On a production server and for what can't be undone, ↩ is Cancel too and **⌘↩** does the action; the question's last line says so ([how a question asks](safety.md#how-a-question-asks)).
- **Layouts:** shortcuts are bound to physical keys, so they work with any keyboard layout (the ISO § key counts as `` ` ``). Menus show the characters of your current layout, so on a layout that moves Latin letters (Dvorak, AZERTY) a letter shortcut in a menu follows the letter.
- **Remap:** in **Settings › Keys** (⌘,) click a key and press the new one; or choose **Kermo ▸ Configuration ▸ Edit Keymap…**, then **Reload Config** (see [Configuration](configuration.md#keymap)).

> [!NOTE]
> One shortcut clashes with macOS: ⌃1…⌃7 (Finder tags) switch desktops once you have several. Turn that off in System Settings ▸ Keyboard ▸ Keyboard Shortcuts, or remap the command. ⌘M minimizes the window, as everywhere on the Mac.

## Search and help

| Action | Keys |
|---|---|
| Search commands, servers, folders and files | ⇧⌘P, F9, ⌥9 |
| In search: go into a server, its list, a row's actions / back a level | ⇥ / ⌫ (empty field), ⎋ |
| In search: open in the other panel / the row's menu | ⌘↩ / ⌃↩ |
| Keyboard shortcuts cheat sheet (over a viewer or an editor: its keys) | F1, ⌥1 |
| Settings | ⌘, |
| Find a menu command by name | **Help** menu's search field |

## Panels, tabs and navigation

| Action | Keys |
|---|---|
| Next panel / panel N | Tab / ⌘1…⌘4 |
| Add / close a panel (2–4; F5 and F6 target the previously active one) | ⌥⌘N / ⌥⌘W |
| Show / hide the Places sidebar | ⌃⌘S |
| Activity: running, queued and finished copies, moves and deletes | ⌥⌘J |
| Keyboard focus to the sidebar (↑↓ choose, ↩ open, ⎋ back to the panel) | ⌃⇧S |
| New tab / close tab (or click its ×) | ⌘T / ⌘W |
| Next / previous tab | ⌃⇥, ⇧⌘] / ⌃⇧⇥, ⇧⌘[ |
| Tabs with the mouse: move / close / menu | drag / middle button / right-click |
| Swap panels / open the same folder in the other panel | ⌘U / ⌥= |
| Go to a folder (bookmarks and frequent folders) | ⌘P |
| Bookmark this folder (again: remove the bookmark) | ⌘D |
| Path entry with Tab completion (or a click on an empty spot of the path bar) | ⌘L, ⇧⌘G |
| Up / back / forward | ⌫, ⌘↑ / ⌘[ / ⌘] |
| Home / computer root | ⇧⌘H / ⇧⌘↑ |
| Directory tree (←/→ collapse/expand, ↩ open) | F10, ⌥0, ⌥F10, ⇧⌘T |
| Open / enter an `.app` bundle | ↩ (or the keypad's ⌤) / ⌘↓ |
| Follow a link's target | ⌘J |
| Show hidden files / refresh | ⇧⌘. / ⌘R |
| Volumes (↩ on a gray one mounts it) / eject | ⇧⌘V, ⌥F1 / ⌥⌘E |
| Back to the panels from a viewer or editor | ⌘0 |

## Marking, filtering and finding

| Action | Keys |
|---|---|
| Mark files (Midnight Commander style) | Space, ⇧↑ / ⇧↓, ⌘-click, ⇧-click |
| Mark all / unmark all / invert | ⌘A / ⇧⌘A / `*` |
| Mark / unmark files by mask (folders are never touched) | `+` / `-` |
| Quick filter (text, `*.glob`, `re:`) / presets and recent filters | `/` / ⌘/ |
| Find files (name, content, Spotlight) | ⌘F, ⌥F7 |
| Calculate directory sizes: all / one | ⌥Space / Space (⎋ stops) |
| Quick View in the other panel / Quick Look | ⌃Q / ⌘Y |

## Files

| Action | Keys |
|---|---|
| View / edit | F3, ⌥3 / F4, ⌥4 |
| Context menu of the cursor's item (on `..`: of the folder) | ⇧F10, Menu (a PC keyboard's) |
| Copy / move | F5, ⌥5 / F6, ⌥6 |
| Rename / batch rename | ⇧F6, ⌥⇧6 / ⇧⌘M |
| Copy here under another name (`x.conf.bak`; several marked: a suffix each) | ⇧F5, ⌥⇧5 |
| New folder / new file | F7, ⌥7, ⇧⌘N / ⇧F4, ⌥⇧4 |
| Move to Trash (on a server: Delete…, after asking) | F8, ⌥8, ⌘⌫, ⌦ |
| Delete permanently | ⇧F8, ⌥⇧8, ⌥⌘⌫, ⇧⌦ |
| Put Back (restore an item Kermo moved to the Trash) | ⌘⌫ or F8 in the Trash |
| Undo / redo (this Mac's files; not a server's, not permanent delete) | ⌘Z / ⇧⌘Z |
| Info in Quick View: permissions, owner, xattr, ACL, hashes, signature (a server's file too) | ⌘I |
| Permissions and owner (chmod, chown; also on a server) | ⌥⌘A |
| Copy files / paste / move here | ⌘C / ⌘V / ⌥⌘V |
| Copy path / name | ⇧⌘C / ⌥⌘C |
| Reveal in Finder / open Terminal here | ⇧⌘R / ⌥⌘T |
| Create a symbolic link | ⌥⌘L |
| Open an archive as a folder / extract / create | ↩ / F5, ⌥F9 / ⌥F5 |
| Finder tags: color / remove all / edit | ⌃1…⌃7 / ⌃0 / ⌃T |

**Create Hard Link…** (**File ▸ Links**), **Split File…** and **Combine Parts…** (`.000`, `.001`, …; **File ▸ Split & Combine**) are in search too, without a key.

## Compare and Git

| Action | Keys |
|---|---|
| Compare folders recursively (marks differences) | ⇧F2 |
| Synchronize folders (two-way or mirror → / ←; also with a server) | ⌥⌘S |
| Compare two files side by side (two marked, the cursor and the same name in the other panel, or both cursors; also a server's) | ⇧⌘D |
| Git: only changes / all changes as a list / diff against HEAD | ⌃G / ⌃⇧G / ⌃D |
| Git: log of the file / blame (in the viewer) | ⌃L / ⌃⇧L |
| Git: stage / unstage the marked files | ⌃⇧A / ⌃⇧U |
| Git: switch or create a branch / commit | ⌃B / ⌃⇧C |

## Servers, terminal and commands

| Action | Keys |
|---|---|
| Connect to a server in a file panel (SFTP; `~/.ssh/config`, `user@host:/path`, or `smb://` `nfs://` `afp://`) | ⌃⌘K |
| New SSH session: a shell on a server in the terminal (inside the terminal, ⌘K clears it) | ⌘K |
| Server panel as root / as its user again | ⌃⌘R / ⌃⇧⌘R |
| The Tools window (on the active panel's server); in it, a server's tab N | ⌃⌘T; ⌘1…⌘9 |
| Monitor: the Tools window on the watched servers, problems first | ⌃⌘M |
| The [AI chat](ai.md#the-chat): show it and go to it; from it, hide it | ⌃⌘I |
| [Add to Chat](ai.md#whats-selected-into-the-chat): what is selected — in the terminal (else its last command with the output), the editor (else its document), a panel's marked files (else the one under the cursor) | ⇧⌘I |
| Terminal: a command and its output to the AI chat | ⌥-click its line |
| In the AI chat: send / a new line / stop the answer | ↩ / ⇧↩ / ⎋ |
| A dashboard table's row: its menu / its ↩ action (a double-click too) / copy it as shown | ⌃↩ or ⇧F10 / ↩ / ⌘C |
| A dashboard chart, once clicked: the sample before, after / a minute (an hour on 24h and 7d) / Log for This Time / Focus / a step back — the series list, the stretch, Focus, Back to Live | ← → / ⇧← ⇧→ / ↩ / F / ⎋ |
| The terminal in a drawer under the panels (the active panel follows `cd`): open, go to it from a panel, hide it from the terminal; press ⌃O twice quickly to send ⌃O to the terminal | ⌃O |
| The terminal over the panels' room too, and back into its drawer | ⌃⇧O |
| Terminal text bigger / smaller | ⌘+ or ⌘= / ⌘− |
| Terminal: selecting copies; a right-click pastes (⇧-right-click in mc, htop and the like) | select / right-click |
| Terminal: split the tab, the new session to the right / below | ⌘\\ / ⇧⌘\\ |
| Terminal: the pane to the left, right, above, below | ⌥⌘← ⌥⌘→ ⌥⌘↑ ⌥⌘↓ |
| Terminal: move the pane's divider | ⌃⌘← ⌃⌘→ ⌃⌘↑ ⌃⌘↓ |
| Terminal: the current pane over the whole tab, and back | ⇧⌘↩ |
| Terminal: reopen the tab closed last (in the panels ⇧⌘T is the Folder Tree) | ⇧⌘T |
| Terminal: rename a tab | double-click |
| Terminal: an SSH session that ended — a new one / close its tab, or stop reconnecting | ↩ / ⎋ |
| Terminal: [marks](terminal.md#marks-and-the-editor) — the last command, the one before / the next / copy the command's output | ⌘↑ / ⌘↓ / ⇧⌘A |
| Terminal: the pane's text (the selection, the scrollback and the screen) in the editor, read-only | ⌥⌘O |
| Terminal: open the [path or address](terminal.md#links) under the mouse — a file in the editor at its line, a folder in a panel, http(s) in the browser / show the path in a panel | ⌘-click / ⌥⌘-click |
| Terminal: select from the last click to here (scrolled meanwhile too); with a selection, move its end | ⇧-click |
| User command menu / command line | F2, ⌥2 / ⌘E |
| Insert the cursor's name / the marked items' full paths into the command line, or into the shell while the terminal is open | ⌃↩ / ⌃⇧↩ |

In the command line, ↑↓ browse its history. On a local panel ↩ runs the line in the ⌃O shell (your aliases, colors, `sudo`, history), ⇧↩ in an output window, ⌘↩ in Terminal. On a server panel ↩ and ⇧↩ run it over ssh in an output window, and ⌘↩ opens an SSH tab with the command.

**File ▸ As Administrator ▸ Copy as Administrator…**, **Move as Administrator…**, **New Folder as Administrator…**, **Delete as Administrator…** and **Root Shell in Terminal** (also in search) work on this Mac's files. See [Administrator rights](files.md#administrator-rights).

## Viewer and editor

| Action | Keys |
|---|---|
| Viewer: find / wrap / hex / plist and JSON / follow (`tail -f`) / close | ⌘F / `w` / `h` / `p` / `f` / ⎋, F3, F10, `q`, ⌘W |
| Viewer: show only lines with / without text | `&` |
| Viewer: errors and warnings, errors only, all lines / line numbers | `e` / `l` |
| Services…: status / log / edit unit / restart / copy name / menu / in the other panel | ↩ / ⌘L / ⌘E / ⌘R / ⌘C / ⌃↩ or ⇧F10 / ⌘↩ |
| Containers…: log / restart / copy name / in the other panel | ↩ / ⌘R / ⌘C / ⌘↩ |
| Services in a panel: status / log / edit unit / restart / stop / copy name / mark / filter / menu / back | ↩ / ⌘L / F4 / ⌘R / F8 / ⌘C / Space / `/` / ⌃↩ or ⇧F10 / ⌫ |
| Containers in a panel: log / restart / copy name | ↩ / ⌘R / ⌘C |
| A server's overview: open a row / in the other panel / SSH there / its files as root / leave the server; from a server's `/` | ↩ / ⌘↩ / ⌃O / ⌃⌘R / ⌫; ⌫ |
| Server ▸ Overview | ⇧⌘O |
| A folder (or a list's row) in the other panel | ⌘↩ |
| A list in a panel: its keys / another list of its server / its log next door / a command on its server | ⇧/ (?) / ⇧; (:) / ⌘L / ⌘E |
| Ports (Forward Port…): forward / copy address / in the other panel; in a panel: forward / copy address / menu | ↩ / ⌘C / ⌘↩; ↩ / ⌘C / ⌃↩ |
| Viewer, files over 4 MB: go to (`50%`, `1.5G`, `end`) / start, end / search the whole file, next result | `g` / Home or ⌘↑, End or ⌘↓ / `/`, `n` |
| Editor: new document (Untitled, from any Kermo window) / save / save as / find and replace | ⌘N / ⌘S / ⇧⌘S / ⌘F |
| Editor: new document from any app (off at first: Settings › General) | ⌃⌘E, or the key you record ([from any app](viewer-editor.md#from-any-app)) |
| Editor: new tab / close tab / next, previous tab / hide the window (tabs kept) / back to the panels | ⌘T / ⌘W / ⌃Tab or ⇧⌘], ⌃⇧Tab or ⇧⌘[ / ⇧⌘W / ⎋ |
| Editor: show it (File ▸ Show Editor, the toolbar's Editor; from the terminal too) | ⇧⌘E |
| Editor: go to line / comment out or back / bigger, smaller text / wrap lines | ⌘L / ⌘/ / ⌘+, ⌘− / ⌥Z |
| Editor: rename the tab's file (or name an Untitled) / copy its path / reopen the tab closed last | ⇧F6 or a double-click on the tab / ⇧⌘C / ⇧⌘T |
| Editor: [two panes](viewer-editor.md#two-panes), the tab you're in beside / below (with two: the other pane) | ⌘\\ / ⇧⌘\\ |
| Editor: the other pane, side by side / one above the other / move the divider | ⌥⌘← ⌥⌘→ / ⌥⌘↑ ⌥⌘↓ / ⌃⌘ arrows |
| Editor: [compare](viewer-editor.md#compare) the tab with another tab, its saved version or the clipboard / next, previous change while comparing / copy the change into the left, right side | ⇧⌘D / ⌥⌘↓, ⌥⌘↑ / ⌥⇧⌘←, ⌥⇧⌘→ |
| Editor: [quick open](viewer-editor.md#quick-open) a tab, a recent file or one in the document's repository | ⌘P |
| Editor: [send](viewer-editor.md#send-to-terminal) the line or selection to the terminal / run it there | ⌃↩ / ⌃⇧↩ |
| Editor: move lines up, down / duplicate them below, above / delete them / indent, outdent the lines selected | ⌥↑, ⌥↓ / ⌥⇧↓, ⌥⇧↑ / ⇧⌘K / Tab, ⇧Tab |
| Output window: stop, then close / run again / copy all / save / [send to a tool](tools.md#send-to) | ⎋ / ⌘R / ⌘C / ⌘S / F2 |

The keys for large files work only in text mode, not while the file is followed (`f`) or filtered (`&`); in hex mode only `g` works. More in [Viewer and editor](viewer-editor.md).

Standard app keys such as ⌘Q, ⌘H and ⌘G (find next in the editor), and the cursor keys (↑↓, Home, End, PgUp, PgDn), aren't listed.

## Appearance

| Action | Keys |
|---|---|
| Theme: System, Midnight Commander, Far Manager, Solarized Dark / Light, Dracula, Nord, Gruvbox Dark, Monokai, One Dark, Tokyo Night, Catppuccin Mocha, GitHub Light | **View ▸ Theme…** |
