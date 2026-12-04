[Kermo documentation](../README.md#documentation)

# Viewer and editor

Read a file with the viewer (F3) and change it with the editor (F4); this page covers their keys and what they do with large, protected and changed files.

## Viewer

Press F3 (⌥3) on a file. Close it with ⎋, `q` or ⌘W, or with F3 or F10 itself (⌥3 works only in the panels); ⌘0 (**Window ▸ Main Window**) returns to the panels. Quick Look (⌘Y) is a separate preview.

The window's title is the file's name, with where it is under it: `~/Projects/site`, or on a server its saved name and folder, `web-01 · /var/log/nginx`. The Window menu lists it with both, `app.log — web-01 · /var/log/nginx`, so two files of one name read apart there. Below the text, a status line says what it shows: size and encoding, a filter in words (`lines with “error”, errors only`), `following`. Along the bottom, the key bar shows its keys, then the menu keys that work there; click a slot to do what its key does. The toolbar holds the same switches: **Text | Hex | Readable** (Readable only for the formats below), **Wrap**, **Lines** and **Follow** (lit while on), the **Filter lines** field (`&` goes there; ↩ applies it, ⎋ goes back to the text) and **All | Warnings | Errors**.

![The viewer on a service log: its colors as the program wrote them, line numbers on, the switches in the toolbar and the keys along the bottom](images/viewer-log.png)

- `h`: switch between hex and text. A file that looks binary opens as hex; `h` shows it as text. Hex shows 1 MB: the first one, or in a huge file the one at the top of the window.
- `p`: switch between readable and raw. `.plist`, `.json`, `.strings`, `.mobileconfig` and `.entitlements` files open readable (binary plists as XML; JSON is re-indented with its keys sorted). On a file that isn't valid plist or JSON, `p` shows its text as it is; on files over 4 MB it beeps.
- `w`: wrap long lines.
- ⌘F: find in the file's text (over 4 MB: only inside the window shown, see below). ⌘G finds the next match.
- `f`: follow the file like `tail -f`. It checks twice a second and scrolls along only while you are at the end, so you can scroll up and read. It keeps about the last 8 million characters; older lines drop off the top. `h` and `p` stop it. A rotated or truncated file adds a marker line.
- `&`: keep only the lines that contain the text you enter, ignoring case. `!text` keeps the lines without it; an empty entry drops the text filter. It matches the text as shown, colors aside. Followed lines are filtered too.
- `e`: errors and warnings only (the status line says `errors and warnings`), then errors only (`errors only`), then all lines again. It goes by the same words as the colors below, works with `&` and while following, and stays on through a new `&` until you cycle it off.
- `l`: line numbers, on or off; Kermo remembers. They show for a whole file up to 4 MB; for a bigger file, the last part of a server's log or while `&` or `e` filters, the status line says why they don't.

While following, scrolling up keeps the text still as lines come in and the status line says `following, paused — End resumes`.

In a log or other plain text, lines with words like error or denied show red, and lines with warn or deprecated show amber. Terminal colors in the text (`journalctl`, `docker logs`, a log written with them) show as colors instead of escape codes, and such a line keeps its own colors instead of red or amber. Over 4 MB the window shows the colors too. A `.gz`, `.bz2`, `.xz` or `.zst` log (`.zst` needs the `zstd` program) shows unpacked, the first 32 MB; if that is over 4 MB it behaves like a file over 4 MB, however small it is on disk.

On a server panel F3 downloads the file. Its title says the file's name, with the server and folder under it, and the server's chips at the end of the title bar, PROD, ROOT or LOCKED, as the editor's does. A log over 4 MB shows only its last 4 MB; `f` follows it with `tail -F` on the server and `&` filters the whole log with `grep` there.

### Files over 4 MB

Kermo maps the file and shows a 256 KB window; scrolling past an edge slides it. ⌘F finds only inside the window. These keys reach the whole file:

- `g`: ask for a position: `50%`, `1.5G`, a byte count such as `4096`, or `end`.
- Home or ⌘↑ go to the start. End or ⌘↓ go to the end, including text added since you opened the file.
- `/`: search the whole file, ignoring case, downward from the line at the top of the view. `n` finds the next hit after the last one. The search does not wrap around; a miss beeps. It reads the file as it is, so a text that color codes split (a red `ERROR` followed by `: x`) isn't found as one.

These keys work in text mode only (`g` also in hex mode), and stop while `f` follows the file or an `&` filter is on. A filter on a huge file scans all of it and shows the first 4 MB of matching lines.

## Editor

Video: [the editor in 2.1](https://youtu.be/fqrWtPnnJZg?t=4), 35 s — the toolbar, two panes, Compare, and a line run on its server.

Press F4 (⌥4) on a file. It opens text files up to 32 MB in a tab of the editor window; a binary or larger file is refused, and the message points to the viewer. F4 on a file that's already open, on this Mac or on the same server as the same user, chooses its tab: one file, one tab.

The window's title is the shown tab's file name with where it is under it, as the viewer's; the status line says the encoding and what's saved where (and, for a few seconds, a save's note), and at its right where the caret is — `Ln 12, Col 5`, what's selected (`3 lines, 120 selected`) and what Tab puts in (`Spaces: 4` or `Tabs`). The key bar shows the editor's own keys — ⎋ back to the panels, ⌃↩ and ⌃⇧↩ to the terminal — and **F1** for every key; the menu's keys are in the toolbar's tooltips.

### Toolbar and More Tools

The toolbar holds the editor's most used commands as icons: **‹** back to the panels before the title, then **Quick Open** and **Save**, **Find** and **Go to Line**, **Toggle Comment**, **Wrap**, **Invisibles** and **Final Newline** (these three lit while on), **Send** and **Execute** to the terminal, **Split Right** and **Compare**. Hover one for its name and key; it does what its menu item does, and is dimmed where that item is. A server's file adds **History**; while two texts are compared, **Previous** and **Next** change, **Copy Left**, **Copy Right** and **Stop** appear. A narrow window puts what doesn't fit under **»**.

**⌄** at the right end (**View ▸ Show More Tools**) opens a second row under the toolbar with every other command of the editor, in groups — File (New, Save As, Reopen Tab, Copy Path), Text (Indentation), Lines (Line Up, Line Down, Duplicate, Delete Line), Panes (All Tabs, Split Down, Join Panes, Move to Pane, Clone to Pane) and View (Bigger, Smaller). It stays open or closed for every editor window, after a restart too; on a narrow window its last groups give way.

Right-click the toolbar for **Customize Toolbar…** to drag icons in or out, or show them with their names: what you take out of the toolbar goes to the second row, and back. **Restore Default Set** there brings the toolbar above back.

Right-click in the text for the commands that act where you clicked: **Send to Terminal** and **Execute in Terminal**, **Toggle Comment**, **Lines ▸**, **Copy Change to Left / Right** while comparing, **Copy Path** of a file and a server file's **Server File History…**, beside Cut, Copy and Paste.

- Line numbers show in the margin.
- Syntax colors cover shell, Python, JSON, YAML, INI-style files (`.ini`, `.toml`, `.cfg`, `.properties`, `.service`), `.conf`, XML (plist, HTML, SVG), Dockerfile, Makefile and C-style languages (Swift, C, C++, JavaScript, TypeScript, Go, Rust, Java and others). The file name or a `#!` line picks the language. A text over 2 MB gets no colors. The viewer colors files by name the same way.
- ⌘F opens the find bar, which also replaces. ⌘G finds the next match.
- The caret's line is lit, and so is a bracket next to the caret with its pair.

### Typing and moving around

These work in the editor window and in the [tools' editor](tools.md#your-own-tools). Each change is one ⌘Z.

- ⌘L (**Go to Line…** in the Go menu, where the panels have Go to Path…) asks for a line, `120`, or a line and its column, `120:8` (counted as the status line's Col: a tab takes four), and flashes it.
- ↩ starts the new line at the indent of the one before, one step further after `{`, `[` or `(` — and in YAML and Python after a `:` that ends the line. Between a pair of brackets the closing one goes to a line of its own.
- Tab puts in what the file indents with: tabs, or spaces up to the next step (2 or 4, by its lines). A file with no indented lines follows its language: 2 spaces in YAML and JSON, a tab in a Makefile, else 4 spaces. YAML never gets a tab. **View ▸ Indentation** picks **Tabs**, **2 Spaces** or **4 Spaces** for the shown tab. A tab takes four columns.
- Tab on lines selected indents them all; ⇧Tab takes one step off the caret's line or the lines selected.
- ⌘/ (**Toggle Comment** in the View menu, where the panels have Filter Presets…) comments the lines out at their least indent — `#` in shell, Python, YAML, INI-style and config files and in a file with no extension (`hosts`, a crontab, an Untitled), `;` in an `.ini` file, `//` in C-style languages, `<!-- -->` in XML — or takes it off when every line that isn't blank has it. XML lines commented one by one come off one by one. JSON has no comments, and a file of an extension Kermo has no colors for gets no guess: it beeps.
- ⌥↑ and ⌥↓ move the lines up or down, ⌥⇧↓ and ⌥⇧↑ duplicate them below or above, ⇧⌘K deletes them (**Edit ▸ Lines**). With several selections (⌘-drag) they take the first one's lines. A line of a file with mixed line ends keeps its own.
- ⌘+ and ⌘− make the text bigger or smaller in every editor, line numbers too (the terminal's own keys elsewhere); Kermo remembers the size.
- ⌥Z (**View ▸ Wrap Lines**) wraps long lines at the window's edge, or lets them run on to the right; on at first, and remembered.
- **View ▸ Show Invisibles** marks spaces and tabs (→), to tell them apart in YAML or a Makefile.
- Settings › Editor & Viewer has the text size, Wrap lines and Show invisibles too.
- ⌘S (**File ▸ Save**) saves. Mode, owner, extended attributes, a UTF-8 BOM and CRLF line ends stay as they were. Where the disk won't take the file's ACL, extended attributes or flags, the save keeps its group and permissions and says in the status line what didn't come along. The new text goes into a temporary file that then replaces the old one whole, and the folder is flushed to the disk too, so a power cut right after doesn't bring the old file back. A file with more than one hard link, someone else's file, or one in a folder you can't write is written into instead, so its links and owner stay. Its old text is copied first to `~/.config/dfilemanager/saves.noindex/` (yours only). The new text then goes over it and is cut to length only at the end. If the write fails on the way (a full disk), the old text is put back and the message says so; the copy goes once the file is whole. If Kermo or the Mac stops midway, the copy stays, and every launch names it until you delete it. When there's nowhere to keep the copy, the save goes ahead and the status line says so; when the disk is full, nothing is written, since the write itself could stop midway too: free some space, or use **Save As…** to another disk.

> [!WARNING]
> A file with some invalid UTF-8 bytes shows them as �, and saving writes � in their place. A file that is not UTF-8 is read and saved as Windows-1251; if it is really UTF-8, what you type will not read back correctly. The first save of either asks **Save** or **Cancel**.

### Tabs

Every document is a tab of one editor window, under its toolbar; past about 118 pt each, the tabs scroll — with a trackpad or a mouse wheel, or by dragging a tab to the row's edge and holding it there — and the tab you open or choose comes into view. **＋** (and ⌘T there, ⌘N anywhere) opens a new Untitled; **⌄** (**View ▸ Tabs ▸ All Tabs…**) lists them all, filtered by name or place as you type. ⌃Tab or ⇧⌘] and ⌃⇧Tab or ⇧⌘[ go to the next and the previous tab; **Move Tab Left** and **Move Tab Right** (View ▸ Tabs and search, no keys) reorder them. The title, PROD / ROOT / LOCKED and the toolbar are the shown tab's; each tab has its own Undo, find bar, caret and scroll. The close button's dot means some tab has changes.

A mark before each name says where its text is:

- none — saved, or nothing changed;
- ● — changes that aren't in the file; they're kept as a draft (below);
- ↑ (amber) — a server's file saved here but not uploaded;
- **!** (red) — its draft couldn't be written: the status line says why, and **Save As…** keeps the text.

Two tabs of one name say where each is — `nginx.conf — web-01`, `run.sh — scripts` — and a tab's tooltip has the whole path. An italic name has no text yet: a server's file not opened since Kermo started, or a locked server's draft.

![The editor with four tabs — README.md — weather-app, README.md — landing-page, config.yaml and deploy.sh with ● — deploy.sh's shell script highlighted, and the status line: Unsaved changes · Draft saved 11:04](images/editor-tabs.png)

A tab's menu (a right click, ⌃-click) has **Close Tab**, **Close Other Tabs**, **Close Tabs to the Right**, **Move to Other Pane**, **Clone to Other Pane** ([two panes](#two-panes)), **Rename…**, **Copy Path** and **Reveal in Panel**. Close Other Tabs and Close Tabs to the Right (in **View ▸ Tabs** and search too) ask about each changed tab in turn, as ⌘W does; **Cancel** keeps that tab and the ones after it. Copy Path (⇧⌘C in the editor) gives a server's file as `web-01:/etc/nginx/nginx.conf`. Reveal in Panel shows the file under a panel's cursor in the main window: a server's in the panel showing that server, or the active one connects to it. An Untitled has neither, and a locked server's draft not until it's unlocked.

Drag a tab to move it along the strip; the middle button closes it as ⌘W does; a double-click where no tab is opens a new Untitled.

⇧⌘T (**Reopen Closed Tab**, in the Go menu while the editor is in front; Folder Tree's key in the panels) brings back the tab closed last, where it was, with its caret: this Mac's file as it is on disk now, a server's file not connected until you click it, and the text of a tab you closed with **Don't Save**. That text is kept in memory only, until Kermo quits. Kermo keeps the last twenty, with 64 MB of their texts at most; a file open again meanwhile just has its tab shown.

The [tools' editor](tools.md#your-own-tools) is a window of its own, as before: no tabs, no panes, no drafts; ⎋ and ⌘W close it, asking about changes.

### Two panes

⌘\ (**Split Editor Right** in **View ▸ Tabs** while the editor is in front — the terminal's split in the main window) shows the tab you're in in a second pane beside it, ⇧⌘\ (**Split Editor Down**) under it; with two panes already, the keys go to the other one. Each pane has its own tabs: ⌘N, ⌘T and **＋** open a new Untitled in the pane you're in, and F4 on a file that's open already chooses its tab wherever it is. The title, PROD / ROOT / LOCKED and the toolbar are those of the pane you're typing in; the line under the other pane's tab is paler. ⌥⌘← and ⌥⌘→ (⌥⌘↑ and ⌥⌘↓ for panes one above the other) go to the other pane; ⌃⌘ with the arrows moves the divider, or drag it.

- **Move to Other Pane** (a tab's menu, **View ▸ Tabs**, search) takes the tab across with its caret, scroll and find bar. Drag a tab onto the other pane's strip to put it where you let go, or onto its text to put it after its tabs.
- **Clone to Other Pane**, or a drag with ⌥, shows the same document in both panes: one text, one Undo, one draft, one save. What you type in one is in the other at once, ⌘Z in either undoes it, ⌘S in either saves it; each pane has its own caret, scroll, find bar, and line and column in its status line. The mark (● ↑ !) is on both tabs, and a rename from either renames the file once.

Closing one of a clone's two tabs asks nothing and keeps the changes: the document is still open in the other pane, and ⇧⌘T doesn't list it. Closing its last tab asks about changes, as always. A pane's last tab takes the pane with it; **View ▸ Tabs ▸ Join Panes** puts the second pane's tabs after the first's, a clone's two as one tab. Close Other Tabs and Close Tabs to the Right stay in their pane. ⇧⌘T brings a tab back into its pane, or into the one you're in if that pane is gone.

The panes come back after a restart: their tabs, what each shows, side by side or one above the other, where the divider was. Kermo 2.0.x, opening that session, shows every tab once in one strip.

### Compare

Compare shows two texts side by side in the two panes, their differences in color. ⇧⌘D in the editor (**View ▸ Compare ▸ Compare With…**) compares the tab you're in with:

- the tab shown in the other pane (first in the list), or another tab;
- **Saved Version**: its file as it is now — on disk, or on its server;
- **Clipboard**: the clipboard's text as it is then.

It also opens from ⇧⌘D in the panels ([Compare files](search-compare.md#compare-files)), from a server file's [history](server-files.md#file-history), from **Show Changes** before a save to a production server, from **Compare** when a server's file changed since you opened it, from a draft's **changed on disk** line, and from **Open in Compare** on a change the [AI chat proposes](ai.md#edit-a-change-as-a-diff) — the proposal is the read-only copy. The chat's **Apply to Editor** puts a change into the document as one ⌘Z (**Undo AI Change**) and saves nothing.

- **An open document is compared as it is.** Typing in it updates the comparison once you pause. It is still the one document — its draft, Undo, save — and comparing changes nothing in it: the colors are on that pane's view only (a clone in the other pane shows none).
- **Anything else is a read-only copy**: a file as it is on disk or on its server now, a kept version, the clipboard. Its tab has a lock and **Read-only** under the title. It can't be typed in, saved or renamed, has no draft, isn't kept after a restart or brought back by ⇧⌘T, and closes without a question. A copy of a file that isn't open has **Edit** in its status line: the file opens there as F4 opens it (a server's with all of F4's rules), and the comparison goes on with it.
- **Colors** go by old and new, not left and right — the version is old, the document new: removed lines gray, added lines green, changed lines amber with the characters that changed stronger. Beside the line numbers **−** marks a removed line, **+** an added one, **~** a changed one, and a bar the change the caret's in. Across from what one side lacks there's hatched space, so equal lines stand level; scrolling one side scrolls the other line by line.
- ⌥⌘↓ / ⌥⌘↑ (**Next Change** / **Previous Change**) take the caret to the next or previous change; after the last comes the first. The status line says **Change 3 of 7**, **No differences**, or **Same text — line endings differ (CRLF / LF)** when only the bytes do.
- ⌥⇧⌘← / ⌥⇧⌘→ (**View ▸ Compare ▸ Copy Change to Left** / **Copy Change to Right**) put the change the caret's in, as the other side has it, into the left or the right side: changed lines replace its lines, added ones go in where its hatched space is, removed ones go out. An arrow beside that change's line numbers does the same with a click; it shows only on a side that can be written. Only a document takes a change, as one ⌘Z — the keys go to that side, so ⌘Z undoes it there — and nothing is saved: its tab gets ● and a draft as after typing, and ⌘S saves it (on a production server, with its question). A read-only copy takes none — **Edit** opens its file first. Right after typing the comparison is a moment behind; a copy then says **Still comparing — try again**.
- The document stays in its pane and the other side opens in the other one, a pane beside it if there's one; panes one above the other are put side by side. Choosing another tab in either pane pauses the comparison (**Compare paused**); back again, it goes on. Closing or moving either side, **Join Panes**, or **View ▸ Compare ▸ Stop Comparing** ends it, and its read-only copies close.
- Texts too different to compare quickly (thousands of lines, nearly all changed) aren't colored: the status line says **Too different to compare here** and has **Show as diff -u**, which shows both texts as they are now in an output window. A file that isn't text (binary, over 32 MB) is compared as `diff -u`, as before.

Compare With… is always Kermo's own, and so is the AI chat's **Open in Compare**. **Compare files with** (`diffCommand`, [Compare files](search-compare.md#compare-files)) is for files: when it's set, ⇧⌘D in the panels, the file history, the draft's line and the save questions hand both files to that program, as before.

### Quick Open

⌘P in the editor (**Quick Open…** in the Go menu, where the panels have Jump to Folder…) lists files to open, by name as you type, in three groups:

- **Tabs** — the documents open now; ↩ shows the tab.
- **Recent** — the files the editor opened lately (F4, Quick Open, ⇧⌘T, Edit in a read-only copy), newest first, a hundred at most; a server's with its name and chips. Closing a tab keeps it here. A locked server's files aren't listed.
- **In ~/project** — the files under the shown document's repository (the folder with `.git` above it, short of your home folder), else under its folder; for an Untitled, under the active panel's folder. This Mac's only, on a local disk, and never the home folder or `/` as a whole. Hidden files, `node_modules` and the insides of packages (`.app`, `.framework`…) are left out, and a link to a folder isn't followed. The list opens at once with the tabs and Recent; the folder's files come in once read — the first 20 000, or what a second finds, as the line under the list says.

A file shows once, in the first group it's in. ↩ opens it as F4 does: an open file's tab, a server's file after its lock, with all of F4's rules. A server document's folder isn't listed: there are its tabs and Recent.

### Send to Terminal

In the editor ⌃↩ (**Edit ▸ Send to Terminal**) types the selection, or the line the caret's on, into the main window's [terminal](terminal.md); nothing runs, and the keys go there to change it and press ↩. ⌃⇧↩ (**Edit ▸ Execute in Terminal**) types it and runs it; the keys stay in the editor, and without a selection the caret moves on to the next line with something on it, so a script can be run a line at a time.

- **It goes to the file's machine.** A file on this Mac (an Untitled, the clipboard's copy too) goes to a shell here; a server's file to an SSH session on that server, as its user — a file opened as root too: Kermo never opens a root shell, so `sudo` is yours to type. A read-only copy goes where its file is, a [terminal's copy](#a-terminals-text) to that terminal's machine.
- **Only into a shell that's waiting for a line.** On this Mac, a shell at its prompt (not one running vim, `cat`, `sudo`'s password question or anything else); on a server, a session whose shell says it takes a paste (bracketed paste, as zsh and bash 5.1 and later do at a prompt) and shows no full-screen program. Kermo can't see more of a server than that: a `sudo -i` or an `ssh` onward you ran in that tab looks the same.
- **Which tab:** the one this document sent to before, while it waits for a line — so a script's own `cd` holds from line to line; else the terminal's tab of that machine (on this Mac, where Execute first `cd`s it to the file's folder, and runs nothing if the shell can't go there; a server's, for Send only); else a new tab in the file's folder. A new SSH tab is never typed into before its shell asks for text — it may be asking for a password — so Execute starts it with the text as its command, in the file's folder, then a shell, and shows it with the keys in it; Send waits up to 30 seconds for its prompt. A Send into a tab that isn't the document's own doesn't make it so: the next Execute still `cd`s it first.
- **What goes:** several lines go as one paste, only into a shell that takes a paste; else nothing is sent, and the status line says why. A control character (ESC, ⌃C…) is never sent, nor a second line while the first is on its way (a held key runs one). With several selections (⌘-drag) nothing goes.
- **Production:** Execute asks every time, ↩ being **Cancel**, and goes into the [production log](safety.md#production-log); a locked server asks for Touch ID first. Send asks nothing and logs nothing: nothing ran — what you then run in the terminal is yours, as anything typed there.

The tools' editor has neither: ⌃↩ there is the text's own.

### A terminal's text

**Open in Editor** (⌥⌘O in the [terminal](terminal.md#marks-and-the-editor)) shows a terminal pane's text in an editor tab as a read-only copy. It's named after the server (a local shell: the tab's name) and the time, “Terminal — web-01 14:02” (**Open Output in Editor**: “Output — …”), with the server and the shell's folder under the title and the server's PROD or ROOT strip. The caret is at the start of the line that was at the top of the terminal, with that line at the top.

- Find (⌘F, with regular expressions too), select and copy as in any tab. The copy is in memory only: no draft, not kept after a restart, not brought back by ⇧⌘T, and it closes without a question. Open in Editor again from the same pane replaces its copy.
- **Edit** in the status line turns it into an Untitled with that text, to change and save. From then on it is like any Untitled: it has a draft, and ⌃↩ / ⌃⇧↩ go to this Mac, not to the server.
- ⌃↩ / ⌃⇧↩ from it go to the pane's machine as the pane's user: into that pane while its shell waits for a line, else as [Send to Terminal](#send-to-terminal) picks. On production, Execute asks every time.

### Rename

A double-click on a tab's name, **Rename…** in its menu, or ⇧F6 in the editor puts a field on the tab with the name selected up to its extension. ↩ renames; ⎋ or a click elsewhere leaves it as it was.

- **This Mac's file** is renamed on disk and never over anything: a name that's taken, or a file that appears under it meanwhile, renames nothing and says so. A symbolic link is renamed itself, as in Finder. The tab, the title and the colors go by the new name; text you changed stays in the tab, and its draft follows it.
- **A server's file** is renamed as the panel's ⇧F6 renames it. A locked server asks for Touch ID before the field. On a production server a question with its strip names the old and the new name, ↩ answers **Cancel**, and the production log has a line. A tab not connected yet needs the connection, not its text. Its next ⌘S goes to the new name. Its [file history](server-files.md#file-history) stays under the old name.
- Not while the file saves or uploads, not to a name another tab has open, and not a tool's file (Kermo reads it where it is).
- **An Untitled** takes just a name, no file. Its colors follow the name (`deploy.yaml` is YAML), and ⌘S offers it in the save panel.
- ⇧F6 in a panel on a file open in a tab takes the tab along, on this Mac and on a server. On this Mac so do F6 (Move) of the file and a rename or move of a folder it's in, and ⌘Z of either; a rename made outside Kermo (Finder, `mv`) isn't followed: ⌘S then writes the old path again.

### Untitled and Save As

⌘N (**File ▸ New Editor Document**) opens an empty **Untitled 1** (2, 3…) in the editor from any Kermo window — the panels, whatever they show, the viewer, Tools, the terminal, another editor. It's UTF-8 with LF line ends; **End with a newline** in Settings › Editor & Viewer decides its final newline. It's no file until you save it (its text is kept as a draft meanwhile): ⌘S opens the save panel in the active panel's folder on this Mac (Documents when that panel is a server's, an archive or a list). The setting that sends F4 to another app doesn't apply to it, and ⇧F4 **New File…** still makes a file first.

⇧⌘S (**File ▸ Save As…**) writes the text to a file you pick and then edits that file. The text is written first, whole: if that fails, or you cancel a question on the way (the encoding's, say), the editor stays on the file it had — a server's file stays a server's, and the next ⌘S still goes up.

- A new file gets no wider permissions than the text came from: the mode of the file on this Mac, or of the server's file (owner-only when the server didn't say); an Untitled's new file follows your umask. A file you chose to replace keeps its own mode, as a save keeps it.
- A file is replaced whole or not at all, never written into. Through a symbolic link it writes the file the link points to, and the link stays. A link to a file that isn't there, a folder, or another user's file isn't written; neither is a file that appeared there after the save panel closed.
- Save As onto a file open in another tab (or in the tools' editor) writes nothing: that tab comes forward and says why.
- A server's file saved as a file on this Mac is that file from then on: no server, no chips, no **Server File History…**. A save still going up to the server finishes, and asks in this window if it has to.

A question about a document — changed on disk, the encoding, saving as administrator, closing with changes, or an upload's — first shows its tab and brings the window out of the Dock (or back, if it was closed) and to the front.

### From any app

**New editor document from any app** in Settings › General (off at first) is a shortcut that works in every app while Kermo is running, with or without windows open: ⌃⌘E unless you record another. It brings the editor window forward, with Kermo, on a new Untitled with the text in focus. If the tab shown is an Untitled you haven't typed in yet, it just goes there, so pressing it twice gives one tab. The main window stays as it was (a Kermo that starts by it opens with its main window, as at any launch). Kermo needs no permission for it (no Accessibility, no Input Monitoring): macOS hands it that one shortcut and no other key.

- **Record…**, then press the shortcut; ⎋ cancels, ⌫ turns it off, and so does the switch — on again, it's ⌃⌘E. It needs ⌃ or ⌘. A key Kermo's menus use (⌃⌘K is Connect to Server) or macOS takes first is refused, and so is one macOS refuses (another Kermo has it); the row says why in red and the shortcut you had stays. macOS doesn't always say when another app uses the same keys: if yours does nothing, record another. While a password field has the keys (or Terminal's Secure Keyboard Entry is on), macOS gives every key to that app alone, the shortcut too.
- While it's on, the shortcut is Kermo's in every app, Kermo too: **Settings › Keys** refuses it for a command, and **Reload Config** names a `keymap.json` entry that has it.
- With the shortcut on, closing every window leaves Kermo running with its icon in the Dock; watching a server puts it in the menu bar, as before. ⌘Q asks about what it would lose and writes the drafts, as with windows open.
- The Dock icon's menu has **New Editor Document** and **Show Editor** too. A click on the icon brings the main window back.
- `kermo --new` in a terminal and the address `kermo://new` do the same; `kermo://show` shows the editor as it was. They take nothing else — no file, no text — so a page or an app that opens one can only open an empty document. While a question is up (Quit's, or one on the editor window) they only bring Kermo forward with it; while Kermo quits they do nothing.
- After **Quit**, the shortcut is gone with Kermo. To start Kermo by a key too, make a shortcut in the **Shortcuts** app with the action **Open URLs** and `kermo://new`, and give it a key of its own in its details (**Add Keyboard Shortcut**).

### Drafts

What you type in the editor window is kept as a draft, not saved to the file: about half a second after you stop typing (every 2 seconds at most while you go on; a big text less often, since each draft is the whole text — 10 seconds over 1 MB, 30 over 8 MB), when you switch tabs, when another app comes to the front, and right after a save. The status line says **Unsaved changes · Draft saved 14:02**. A draft never writes the file and never uploads, checks or reloads a server's file: only ⌘S does.

Drafts are kept in `~/.config/dfilemanager/editor.noindex/`, only for documents with changes and Untitled ones with text: the text and the encoding, BOM, line ends and final newline it saves with (see [what stays on this Mac](safety.md#what-stays-on-this-mac)). When Kermo starts again — after Quit, a crash or a restart — the tabs come back in their order, with the one you were on, the Untitled numbers, the caret and the scroll; the window shows if it was open.

- A file without changes is read again. One that's gone has no tab, and the status line says so.
- A file with a draft shows the draft (●). If the file changed since, a line over the text says **changed on disk since your draft** — **Compare** (the file now beside your draft, in [Compare](#compare)), **Reload**, **Save As…**; if it's gone, **Save puts it back**, with its old permissions. A draft that's what the file has (saved right before a crash) is just open.
- A server's file without changes waits as **Not connected to web-01**: a click on its tab or ↩ opens it. Nothing connects by itself.
- A server's draft shows its text (● or ↑) with no connection. ⌘S connects — Touch ID first for a [locked server](servers.md#lock-a-server), production's question again, and a change made there since asks before it's written over. A root file's draft saves as root.
- A locked server's draft shows only its name until **Unlock to see this draft**.
- A draft that can't be read is moved to `editor.noindex/damaged/` and its tab says so (**Show in Finder**); closing the tab doesn't delete it.

After a crash, the last second or two of typing may be missing: what comes back is the last draft written. If a draft can't be written (a full disk, no permission), its tab shows a red **!**, the status line says why, Kermo tries again at the next change and every 30 seconds, and the last draft written stays; closing that tab and quitting ask about it.

One Kermo runs on your settings at a time. Opening Kermo again while one runs — from the Dock, Spotlight, `kermo` or Finder, also another copy of the app such as a test build — brings the running one forward with what you opened, and the second one quits: your drafts and saved servers stay in one place. A copy started with settings of its own (another home folder) runs beside it. If the running one can't be found, the second one starts with **Drafts off** over its tabs and in the status line, and closing and quitting ask **Save** / **Don't Save** as they used to.

### Closing and changes on disk

⌘W (**Close Tab**) closes the shown tab. Without changes it just closes, an empty Untitled too. With changes it asks “Save changes to “nginx.conf” on web-01?” — **Save** (an Untitled's **Save…** opens the save panel), **Don't Save** (⌘D: discards your edits, and the draft too) or **Cancel**, one under another as macOS lays out three. For a server's file it says what Save does there besides writing: its [check](config-checks.md), the old version kept on this Mac, the production log; on a production server ↩ is Cancel and ⌘↩ saves. Typing and then undoing everything counts as no change. A tab is gone only once the editor's session without it is written; if that fails, it stays and its status line says why.

⎋ (outside the find bar, which it closes first) goes back to the panels: an unchanged tab closes, a changed one stays as a draft, and the window hides. F4, then ⎋, leaves no tab behind.

**File ▸ Close Editor Window** (⇧⌘W) and the window's close button hide the window with all its tabs, asking nothing: their drafts are written to the disk itself first, and if that fails the window stays and says why. **File ▸ Show Editor** (⇧⌘E, also from the terminal, or **Editor** in the main window's toolbar) brings it back as it was — with no tabs, on a new Untitled; so do F4 and ⌘N. A hidden editor window doesn't keep Kermo running: closing the main window then quits, as with no other window open — unless the [shortcut from any app](#from-any-app) is on.

Quitting writes the last drafts to the disk and asks nothing about them. It names a document only when its draft couldn't be written — **Quit Anyway** (its changes are lost), **Show Editor** or **Cancel** — or while drafts are off. Its other warnings (uploads, copies, SSH sessions, terminals) are as before.

If the file changed on disk after you opened it, ⌘S asks **Overwrite**, **Reload** (drops your edits), **Save As…** (keeps both) or **Cancel**. ↩ picks **Cancel**; ⌘↩ overwrites. When you return to the window, it reloads a changed file silently if you have no edits; otherwise it asks **Keep Mine** or **Reload**. Keep Mine loses nothing — the next ⌘S asks before writing over the file — so ↩ and ⎋ keep your text, and ⌘↩ reloads.

### Ensure Final Newline

**File ▸ Ensure Final Newline**, or **Final Newline** (↵) in the toolbar, adds a newline at the end of the text on save when it is missing. The checkmark, and the toolbar's icon (lit while on), show the state for the shown tab. It starts on for config files (crontabs, dotfiles, files under `/etc`, `.conf`, `.ini`, `.yml`, `.toml` and the like) and off for other files. To set one rule for every new window, choose **End with a newline** in Settings › Editor & Viewer, or use `-bool true` (always) or `-bool false` (never):

```sh
defaults write com.dmn.dfilemanager editorFinalNewline -bool true
```

### Save as Administrator

When a save fails because the file or its folder is not yours to write, the editor asks **Save as Administrator**, with the orange ROOT strip. It shows the macOS password dialog and writes the text as root, keeping the owner, mode and hard links. If that write fails on the way (a full disk), the old text is written back and the message says nothing was changed.

- The file is checked before the password dialog, and once more as root right before writing: if it changed while the dialog was up (another size, date or file), nothing is written and the editor asks "changed on disk" as for any change.
- The text goes to root in the command itself, so nothing else running as you can change it while macOS asks for the password. A text over about 500 KB, or one that isn't UTF-8, goes through a temporary file only you can read; root copies it and writes only if the copy is exactly your text.
- Root writes over the old text and then cuts the file to length, so a full disk never leaves it empty.
- Root refuses a file that is a symlink. One swapped in between that check and the write would still be followed (that takes a signed helper to close).

### External editor and server files

**Edit files on this Mac with** in Settings › Editor & Viewer, or `defaults write com.dmn.dfilemanager editorBundleID com.apple.TextEdit`, opens that app for F4 on a local file, for ⇧F4 (new file) and for commands such as **Edit Keymap…**. An unknown bundle ID falls back to the built-in editor. Server files always use the built-in editor.

On a server panel, F4 edits a local copy that goes up on every ⌘S; see [server files](server-files.md).
