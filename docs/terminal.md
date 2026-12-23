[Kermo documentation](../README.md#documentation)

# Terminal and SSH sessions

A shell inside Kermo, local or on a server, that stays in step with the panels.

Video: [the terminal in 2.1](https://youtu.be/fqrWtPnnJZg?t=39), 46 s — marks, ⌘-click on a path, Open in Editor, Zoom Pane.

## Open the terminal

- **⌃O** opens the terminal as a drawer under the panels: your login shell on a local panel, the server's SSH session on a server panel. The panels stay in view, and the active one follows the shell's `cd`. Drag the line above the drawer to change its height; Kermo keeps it, also after a restart.
- **⌃⇧O** (**View ▸ Maximize Terminal**) gives the terminal the panels' room too, as ⌃O did before the drawer; press it again to put the terminal back in its drawer. A command that needs the panels (Connect to a folder, Show in Activity, a tag in the sidebar) puts it back too.
- **The focus decides where keys go.** Click in the terminal (or press ⌃O from a panel while the drawer is open) and keys go to it: the key bar shows the terminal's keys and the panels' commands rest. Click a panel (or press ⌘1–⌘4) and the panels work as without a terminal, with their key bar and the command line. Clicking the sidebar or searching in between changes nothing.
- **⌃O** with the keys in the terminal hides it; the active panel goes to the shell's folder. Press **⌃O twice quickly** to send ⌃O to the program in the terminal.
- The drawer's top row has its tabs and four buttons: **⋯** (the pane's [marks and Open in Editor](#marks-and-the-editor), as **View ▸ Terminal Pane** has them), **Split** (⌘\\), **Maximize** (⌃⇧O; **Restore** while maximized) and **Hide** (⌃O).
- While the keys are in the terminal, the [key bar](window.md#key-bar) shows its keys: **⌃O Hide Terminal**, **⌃⇧O Maximize**, **⌘T New Tab**, **⌘W Close Tab**, the splits, **⌘↑ Prev Mark**, **⌘↓ Next Mark**, **⇧⌘A Copy Output**, **⌃⇥** for the next tab, **⌘1**–**⌘4** back to a panel and the rest; holding ⌥⌘ shows the pane keys, ⌃⌘ the divider keys.
- **⌘K** opens a shell on a server in a new tab ([Servers and SSH](servers.md)). Inside the terminal, ⌘K clears it.
- **⌘+** and **⌘−** change the text size.

While the keys are in the terminal:

- Clicking a local place in the sidebar runs `cd` there in the shell.
- **⌃↩** types the active panel's cursor name and **⌃⇧↩** its marked items' full paths into the shell (from a panel they go into the command line).
- Files dropped on the terminal are typed into its shell as quoted paths (a local shell only: a server can't see this Mac's files).

From the editor, ⌃↩ types the line or the selection into a shell of the file's machine and ⌃⇧↩ runs it there ([Send to Terminal](viewer-editor.md#send-to-terminal)): only into a shell waiting for a line, else into a new tab.

### Copy and paste with the mouse

As in PuTTY: **selecting text copies it** — a drag, a double-click on a word, a triple-click on a line — and **a right-click pastes** the clipboard where the cursor is. ⌘C and ⌘V work as before.

- In a program that reads the mouse itself (mc, htop, vim with `mouse=a`, Claude Code), a right-click is the program's: **⇧-right-click** pastes there. **⇧-drag** selects text in the terminal, and the selection is copied when you let go of the button.
- **⌥-drag** selects a block: the same columns of each line, in any program.
- The wheel and the trackpad scroll such a program, and less, man or `git log` too, as in Terminal.app. With ⌥ held, the wheel scrolls the terminal's own scrollback instead (⇧ too, on a trackpad: macOS turns ⇧ with a mouse wheel into sideways scrolling); a full-screen program (vim, mc, less) has none, so nothing moves.
- A program can put text into the clipboard itself (OSC 52): Claude Code does when you select its text, and so do tmux and vim. It works in local and SSH tabs, in the tab in front. A program can't read the clipboard this way.
- A shell that asked for bracketed paste (zsh, bash 5.1 and later) runs nothing pasted until you press ↩. Pasting several lines into a **production** server's SSH tab, or one logged in as `root@`, into a shell that didn't ask for it (`sh`, an old bash), asks first: “Paste 5 lines into web1?”, with its PROD or ROOT strip, the lines themselves and ↩ on Cancel. What goes in is the text it showed, even if the clipboard changed meanwhile.
- Selecting replaces what the clipboard held. To keep it, turn either part off: `terminalCopyOnSelect`, `terminalRightClickPaste` ([Options](#options)).

### Find and select

- **⌘F** opens a find bar over the terminal. It searches the scrollback and the screen as you type; **Aa**, **.\*** and **Word** match case, take a regular expression, match whole words. ↩ finds the next one and ⇧↩ the one before, as the bar's arrows do; ⎋ closes it. ⌘G finds the next one from the find field and from the text, the bar open or closed. A match is selected but never copied: the clipboard keeps what you copied.
- **More than the window shows:** drag past the window's top or bottom edge — the scrollback scrolls, and the selection grows with it until you let go. Or click where it starts, scroll to where it ends and ⇧-click there, as in Terminal.app: with nothing selected, a ⇧-click selects from the last click, and the selection is copied once. With a selection, a ⇧-click moves its end. The last click is forgotten when the lines move under it, as [marks](#marks-and-the-editor) are (⌘K, `clear`, a width change), or when its line is redrawn. A click in vim, less, mc or htop isn't remembered: they have the whole screen. A selection stays on its text as new lines come in; a program that redraws the screen under it (`clear`) drops it. ⌘A selects the whole scrollback and screen, and copies it.

### Links

Hold **⌘** and point at a path or a web address in the terminal: it's underlined, and **⌘-click** opens it. Only what the line shows opens, and nothing it names is run. Without ⌘ a click is a click, and nothing is looked up as the mouse moves.

- **A path** opens in Kermo's [editor](viewer-editor.md) at its line: `src/app.py:42`, Rust's `src/main.rs:10:5`, grep's `src/a.py:42:def f():`, Python's `File "/app/x.py"`, `ls -l /etc/nginx/nginx.conf`. A name is a link only with a `/` in it: `./app.py` is, `app.py:42` isn't. A folder opens in a panel. A file over 32 MB opens in the viewer (F3) instead. **⌥⌘-click** shows the file or folder in a panel, under the cursor.
- **In an SSH tab** a path is the server's file, never this Mac's file of the same name (`/etc/hosts`, `~/.ssh/config`). It opens there as the tab's user, as F4 opens a server's file: a locked server asks for Touch ID first, a production one asks before a save, root's file says it needs a root panel to save. `~/` is the server's home. A big log opens as F3 opens it, its last part; a big file that isn't text opens nothing, as it would come whole. A relative path (`./x`, `src/x.c`) starts from the folder the server's shell told (OSC 7: fish says it, zsh and bash only with a line in their setup); without it, a relative path opens nothing.
- **In a local tab** a relative path starts from the shell's folder (as macOS knows it, not what a program printed); `~/` is your home. With another editor set for this Mac's files (**Edit files on this Mac with** in Settings › Editor & Viewer) the file opens there, not at its line. While `ssh` (or `mosh`, `docker`, `podman`, `kubectl`) runs in a local tab, what it shows is another machine's: no path opens, web addresses do.
- **A path with spaces:** the underline may run on to the end of the line (`Saved to /tmp/out file.txt and more`): the longest part that's there opens (`/tmp/out file.txt`).
- **`http://`, `https://` and `mailto:`** open in your browser and mail app. `file:` is a path (in an SSH tab, the server's). Other schemes (`ssh:`, `git://`, `ftp://`, `tel:`, `magnet:`…) open nothing: each is another app started by text from a server.
- **A link with a hidden target** (OSC 8, as `ls --hyperlink` prints them: the text shows one thing, the target may be another) opens nothing; with ⌘ held, pointing at it shows where it leads.
- Nothing to open beeps: no such file, a relative path with no folder to start from, a `$HOME/x` path (a server's variable is the server's), an invisible character in the text.
- In vim with `mouse=a`, mc or htop, ⌘-click is the terminal's: the program doesn't get it.

## Marks and the editor

Each ↩ you type at a shell marks the line it was typed on, as in Terminal.app: nothing is set up on the server and nothing is sent there. Not in vim, less, mc or another program that has the whole screen. The marks are in Kermo's memory only.

- **⌘↑** (**View ▸ Terminal Pane ▸ Previous Mark**) goes to the last command, then to the one before. Its line moves to the top of the terminal as far as it scrolls, and a short bar beside it shows where you are. **⌘↓** goes to the next one, and after the last back to the bottom. If you scrolled by hand, they go from the top line in view. In the panels, ⌘↑ and ⌘↓ are Go's as before; in the terminal ⌫ is the shell's.
- **⌥-click** a command's line (with the [AI](ai.md#whats-selected-into-the-chat) set up) attaches the command and its output to the chat; **View ▸ Terminal Pane ▸ Add Command and Output to Chat** does it for the one ⌘↑ / ⌘↓ went to, else the last. **Explain Last Command** does the same and asks why it failed.
- With the AI set up, a command that ends with an error gets **✨ Explain · exit N** at the tab's lower right — when the shell says how each command ended (OSC 133 with the exit code: fish 4, the iTerm2, WezTerm and kitty shell integrations). See [✨ Explain what failed](ai.md#-explain-what-failed).
- **⇧⌘A** (**View ▸ Terminal Pane ▸ Copy Output of Last Command**) copies what a command printed: the one ⌘↑ / ⌘↓ went to, else the last one that printed anything. A long line the terminal wrapped is one line again; spaces at the ends of lines and empty lines at the end are left out. With nothing to copy it beeps, and the clipboard stays as it was.
- Marks go when the lines move under them: ⌘K, `clear`, `reset`, a change of the terminal's width (a split, Join, the window's width), or a lower drawer that cuts rows (a full scrollback of 10,000 lines; a screen with empty lines under the prompt drops them too). ⌃L drops the marks on the screen it cleared, and the oldest go with the scrollback. A mark never lands on another command's line.
- zsh, bash 5.1 and later and fish say when they're at their prompt (bracketed paste), so there a ↩ pressed while a command runs, in `read` or at a password question isn't marked. In other shells (sh, an older bash) every ↩ outside a full-screen program is: harmless, a mark is only a place to go. Once a zsh, bash 5.1 or fish has run in a tab, an older shell started from it there (`ssh` to an old server, `exec bash`) gets no marks. Kermo's own lines count as typed: ⌘E ↩'s line, Execute in Terminal's, the `cd` a sidebar click types.
- Copy Output takes everything up to the next command's line: with a prompt of two lines (powerlevel10k, starship), the prompt's upper line comes at the end of the copy. In bash a last output line without a line break shares its row with the prompt and is left out (zsh puts the break in). A line that both clears and prints, such as `clear && make`, keeps a mark on a row of its own output: Copy Output then gives that output from there on.
- A shell that marks its own prompts (OSC 133: fish 4, a zsh or bash set up for it) adds those prompts as stops for ⌘↑ / ⌘↓ where there are no marks, for example above a width change.

**⌥⌘O** (**View ▸ Terminal Pane ▸ Open in Editor**) opens the pane in the [editor](viewer-editor.md#a-terminals-text) as a read-only copy: the selection if there is one, else the scrollback and the screen; with vim, mc or less running, the screen. **Open Output in Editor** does the same with Copy Output's text.

## Tabs

- **A tab is named after where it is:** `nginx` for a local shell in that folder, `web-01 · nginx` for a server's — once its shell has said the folder ([Shell integration](#shell-integration)); before that, or in the home folder, `web-01`. Two tabs with one name get a number: `web-01`, `web-01 (2)`. The tooltip has the whole path and the title the program set.
- **Rename:** double-click the tab, or **Rename Terminal Tab…** in its menu or ⇧⌘P. ↩ keeps the name, ⎋ or a click elsewhere doesn't, an empty name gives the tab its own back. A production or root tab keeps its chip whatever its name is.
- **The mouse:** drag a tab to move it, the middle button closes it, a right-click opens its menu: Close Other Tabs, Close Tabs to the Right, Rename, Duplicate, Join, Reconnect, Notify When Done, Reopen Closed Tab. **View ▸ Tabs** has the moving and closing ones for the tab in front. Closing several tabs asks once if something is still running in any of them.
- **When the tabs don't fit,** the row scrolls and **+N** at its right end says how many aren't in view; a click lists every tab.
- **⇧⌘T** (**Reopen Closed Tab**) brings back the tab closed last, up to twenty of them: its panes, their folders, its name. A local one is a new shell there; an SSH one connects again (a locked server asks for Touch ID first). What was on the screen and what was running are gone. A shell that ended by itself (`exit`, ⌃D) isn't kept.
- **After a restart** the tabs come back in the same order, with their panes and names. A local shell starts when you first show its tab, in the folder it was in, or in the nearest one that's still there, and the tab says so. SSH sessions come back not connected: nothing is sent to a server until you ask. Panes start at equal sizes.

## When a session ends

A tab whose `ssh` ended stays, with what was on its screen, and says why. **↩** or its **Reconnect** button starts a new session in the same folder, ⎋ closes the tab.

- **A dropped connection comes back by itself** (Wi-Fi changed, the Mac slept, the server restarted): the tab says *connection lost — reconnecting…* and its dot becomes a ring. Kermo tries five times, further and further apart, and only while this Mac has a network; a server's tabs share one try. **↩** tries now, **⎋** stops, and locking the screen ends the tries under way.
- **It's a new session.** What ran in the old one has ended with it, unless it ran in tmux, screen or the like; the tab says `[new session on web-01 in /srv/app]`. Nothing is typed into it.
- **Never by itself:** to a production server, as root, or to a server locked with Touch ID (unless you unlocked it within the last five minutes) — there you press ↩. Nor after `exit`, after Disconnect, when the login was never through, within three seconds of something typed in the tab, or a second time within a minute.
- **It never asks for a password by itself:** only a key or a saved password is used. A server that refuses the login or shows another host key isn't tried again.
- **Reconnect All SSH Sessions** (the **Server** menu, a tab's menu, or **Reconnect All (3)** in the tab when more than one is off) starts every ended session, production's and root's too. A server's first session logs in, its others use that connection, so you're asked once a server.
- To turn it off: **Reconnect dropped SSH sessions** in Settings › Terminal ([Options](#options)).

## Notify When Done

While a long command runs, choose **Notify When Done** (the pane's **⋯**, the tab's menu, **View ▸ Terminal Pane**, or ⇧⌘P): the tab gets an hourglass, and when the command ends macOS tells you which tab it was in, how long it took and, if the shell says it (OSC 133, as for [✨ Explain](ai.md#-explain-what-failed)), its exit code. A click on the notification shows the pane.

- It's for that one command. Choose it again to turn it off.
- **The command line is never in the notification:** it may hold a password, and notifications show on a locked screen. A local command's program is named (`make`), without its arguments.
- With that pane in front of you there's no notification: you see it end.
- On a server without that exit code the notification says *ready for input*: a command that stopped to ask something looks the same as one that finished.
- On a server the shell has to say when it's back at its prompt: zsh, bash 5.1 and later and fish do. For another one Kermo says so instead of guessing. In a local tab with `ssh` running in it, what happens over there can't be seen: use an SSH tab.
- If the connection is lost meanwhile, the notification says that, and that it isn't known whether the command finished.

## Sessions side by side

One tab can show up to four sessions at once: run a command in one and watch a log in another, without switching tabs. It works as the split in VS Code's terminal.

- **⌘\\** splits the tab: a new session to the right of the current one. **⇧⌘\\** puts it below instead. The first split picks the way; later splits in that tab follow it.
- A new pane on a server is another SSH session to that server. It uses the connection that's already open, so it doesn't log in again. It starts in the folder the server's shell reported ([Shell integration](#shell-integration)), else in your home folder there. A local pane is a shell in the same folder.
- **⌥⌘←** **→** (side by side) or **⌥⌘↑** **↓** (one above another) move to the next pane, and so does a click. Keys go to the pane with the bold title and the colored line in its header. A production server's header is purple and a `root@` login's is orange.
- Drag a divider to resize, or press **⌃⌘** with an arrow. A double-click on a divider makes the panes the same size.
- **⇧⌘↩** (**View ▸ Terminal Pane ▸ Zoom Pane**) shows the current pane over the whole tab, as tmux's zoom does; press it again to put it back where it was. The other panes keep their sizes meanwhile, so their programs don't redraw. Splitting, **⌥⌘** with an arrow, **⌃⌘** with an arrow, Join and closing a pane put the zoomed pane back first. When the zoomed pane gets wider (panes side by side), its [marks](#marks-and-the-editor) go; taller keeps them.
- **⌘W** or the header's × closes one pane. The tab's × closes all its panes and asks once if any of them is still running something. The question is a sheet on the window, as for one pane.
- **View ▸ Tabs ▸ Join Tab…**, or **Join with Current Tab** in another tab's right-click menu, moves that tab's sessions into the current tab. **Move Pane to New Tab** (in the header's right-click menu, or **View ▸ Tabs**) takes a pane out into its own tab.
- **A tab you can't see says what happened in it:** an ellipsis (…) in the accent color when its program printed something, a bell when it rang (BEL: a finished build's `printf '\a'`, a shell's complaint). A bell in a tab you can't see makes no sound. A pane under another pane's zoom counts too. The mark goes when you show the tab. A reconnecting SSH session's login text counts as output; Kermo's own lines in the tab don't.

## Shell integration

The terminal sets `TERM_PROGRAM=Kermo`, so Apple's Terminal.app hook in `/etc/zshrc` doesn't load. A few lines in `~/.zshrc` bring it back, only inside Kermo:

```zsh
# ~/.zshrc — in Kermo's ⌃O terminal: the panel follows `cd`, the tab is named after the folder,
# and the ` cd` the app types stays out of your history.
if [[ $TERM_PROGRAM == Kermo ]]; then
  setopt HIST_IGNORE_SPACE
  source /etc/zshrc_Apple_Terminal   # Terminal.app's own `update_terminal_cwd` (OSC 7); nothing else without TERM_SESSION_ID
fi
```

Without it the panel still follows the shell's folder when you hide the terminal (⌃O), and the tab gets its folder's name when it's shown or switched to. With it, both update on every `cd`. fish and bash aren't checked.

## Touch ID for sudo

**File ▸ As Administrator ▸ Enable Touch ID for sudo** (also in ⇧⌘P) lets `sudo` in a terminal on this Mac take your fingerprint instead of your password. Kermo asks first, then writes `/etc/pam.d/sudo_local` — macOS's `sudo_local.template` with its `pam_tid.so` line on — and macOS asks for your password once to write it. A `sudo_local` of your own keeps its lines; the Touch ID line goes after them (one that is a symlink, kept by nix-darwin or the like, is left alone). The file survives macOS updates; new terminal windows use it. If it's on already, Kermo says so and asks nothing.

- **Turning it off:** `sudo rm /etc/pam.d/sudo_local` (or put `#` before the `pam_tid.so` line in it).
- **In tmux or screen** Touch ID needs [pam_reattach](https://github.com/fabianishere/pam_reattach): `brew install pam-reattach`, then the line `auth optional /opt/homebrew/lib/pam/pam_reattach.so` in `sudo_local` before the `pam_tid.so` one.

## Options

Set them in Settings › Terminal, or with `defaults write com.dmn.dfilemanager <key> <value>`:

| Key | Meaning |
|---|---|
| `terminalFont` | Font of the terminal, for example `'MesloLGS NF'` for Powerlevel10k or Starship prompt icons. SF Mono by default. |
| `terminalFontSize` | Its size, 13 by default, 9–36. The same ⌘+ / ⌘− change, saved automatically. |
| `terminalOptionIsMeta` | `true` by default: ⌥ is Meta (⌥B and ⌥F in zsh). `false` lets ⌥ type your layout's characters (`@`, `\|`, `[`, `]`). |
| `terminalCopyOnSelect` | `true` by default: a selection goes to the clipboard as it's made. `false`: only ⌘C copies. |
| `terminalRightClickPaste` | `true` by default: a right-click pastes. `false`: it does nothing, as before. |
| `terminalAutoReconnect` | `true` by default: a dropped SSH session [comes back by itself](#when-a-session-ends), except on production, as root and on a locked server. `false`: it waits for ↩. |
| `terminalBundleID` | The app that ⌥⌘T and ⌘↩ open on this Mac's folders, for example `com.googlecode.iterm2`. Terminal.app by default. On a server panel both open an SSH tab in Kermo. |
