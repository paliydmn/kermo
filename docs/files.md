[Kermo documentation](../README.md#documentation)

# Files and folders

Mark, copy, move, delete, rename, link, pack and inspect files on this Mac from a panel; files on a server are in [Files on a server](server-files.md).

## Mark files

Operations act on the marked items, or on the cursor item when nothing is marked. Marked names are bold, in the accent color (in the other themes, the theme's own mark color), with a ✓ left of the icon; on the active panel's cursor they turn white. The status line counts them with their size (a folder counts once its size is known). Leaving the folder clears the marks. So does finishing F5, F6, F8, ⇧F8, Multi-Rename, Compress, Put Back and the Admin operations.

- Space, ⇧↓ and ⇧↑ toggle the mark and move the cursor down, down and up. ⌘-click toggles one item, ⇧-click marks from the cursor to the click.
- ⌘A marks all, ⇧⌘A unmarks all, `*` inverts. Marking covers only what the panel shows: hidden files (unless ⇧⌘. is on) and names the quick filter hides are never marked, and operations skip them.
- `+` (**Mark by Mask…**) and `-` (**Unmark by Mask…**) take globs separated by `;` (`*.log; *.txt`) or `re:` and a regular expression. Case is ignored. A mask never marks folders.

## Copy and move

Press F5 (⌥5) for **Copy To…** and F6 (⌥6) for **Move To…**. The dialog lists what goes — up to five items with their sizes, then “and N more” — and proposes the other panel's folder (with three or four panels, the one you used before this); a production or root server there shows its PROD or ROOT strip over the path. Edit the path: `~` works, and a relative path starts in the active folder. A copy to a production server then [asks once more](safety.md#how-a-question-asks), with ↩ on Cancel.

- A path ending in `/`, or several items, means "into this folder", made if missing. One item and a path that isn't a folder means "under this name". F6 to the same name in another case (`Foo` → `foo`) renames it, as ⇧F6 does.
- ⌘C copies the marked files, ⌘V pastes them (files copied in Finder too) and ⌥⌘V (**Move Here**) moves them. Pasting into their own folder duplicates them as `name 2`.
- With a server on either side, see [Files on a server](server-files.md).

### The operations queue

Every copy, move, Trash and delete gets a row above the key bar: files done of total, bytes, speed, time left and the current name.

- A copy on this Mac's own disk starts at once and counts the total alongside: until it's counted, the row reads `1234 · 56 MB · counting…` and the bar moves without a fraction. From a stick, a share or a disk image it counts first ("Scanning…"), as two walks would make a hard disk seek.

- **Pause** (copies and moves) and **Cancel** sit on the row. Cancel stops at once: finished items stay, a half-written file is removed.
- **Not enough room:** a copy or move that needs more than the destination has free asks once, saying how much is left to copy and how much is free: **Cancel** (↩) or **Copy Anyway** (**Move Anyway**) — it isn't refused, as Skip and Replace may make it fit. From this Mac's own disk the copy is under way by the time its size is known: it stops and asks about the rest; Cancel keeps the files copied whole. Copies on one APFS disk take no room, and a server that doesn't say what's free (no `statvfs@openssh.com`) isn't asked about.
- Jobs on this Mac run one at a time and wait as **Queued**. **Start Now** (▶▶) runs one next to the others.
- **▸** at the start of a row opens its files: the last few done, the one being copied, any that failed, and the picked items not begun yet.
- When a copy or move is done, its row shows **✓** for a moment. One that finished with errors keeps its row in red, with **Show** and **Retry Failed**, until you close it with ×; nothing stops the window.
- A move inside one volume is a rename: instant. To another volume it copies, then removes each original. One share mounted twice (`/Volumes/share` and `/Volumes/share-1`) is two volumes with the same files: a move with Overwrite onto the file itself is refused, not copied over itself and removed.
- A copy inside one APFS volume is cloned where possible, and Pause then lands between files.
- Copies keep permissions, extended attributes, ACLs and dates, and copy a symbolic link as a link. Each file is written under a hidden name and renamed when whole, so a pulled drive never leaves a cut-off file under the real name. A hidden `.dfm-partial-…` file can stay behind; the next copy into that folder removes it once it is a day old.

### When a name is taken

A dialog asks — ““config.yaml” is already in site on web-01”, with the server's PROD or ROOT strip. Two cards show what's there now and what comes, each with its size and date as the panel shows them; **Newer** marks the newer one.

- Files: **Replace**, **Skip**, **Keep Both** (the new one becomes `name 2.ext`), **Cancel**. Tick **Only replace older files** and Replace replaces only what's older, skipping the newer ones (what Overwrite if Newer did). **Compare…** opens the two in a diff (a server's file is fetched first), then asks again. **Apply to all remaining conflicts** answers the rest the same way. ↩ is Replace; on a production server ↩ is Cancel and ⌘↩ Replace.
- Folders: **Merge** (keeps existing files, asks about each clash inside), **Skip**, **Keep Both**, **Cancel**. **Apply to all remaining folders** answers the other folders the same way; a file that clashes inside is still asked about.
- A file onto a folder: **Skip**, **Keep Both**, **Replace Folder** (the folder goes to the Trash), **Cancel**. Asked every time.
- An error asks **Skip**, **Retry** or **Abort**; **Skip all further errors** stops the questions. What was skipped is kept in [Activity](#activity). On "Permission denied" see [Administrator rights](#administrator-rights).

### Activity

The **Activity** button in the toolbar (a clock going round; a ring that fills as the jobs go) or **View ▸ Activity** (⌥⌘J) lists the jobs running, the ones queued and the last 100 finished, newest first. A red ◆ on the button means one finished with errors you haven't looked at. The Dock icon says the same, seen from any app: a bar fills as the jobs go, and a red number counts the jobs that finished with errors you haven't looked at (from the last run too). Opening Activity, or × on the job's row, clears it.

- Click **▸** on a job to see its files. A finished one shows what it did, how long it took, and each file that failed with the reason.
- **Retry Failed** copies or moves the failed files again, into the folders they were going to. **Retry** next to a file does just that one. A locked server asks for Touch ID and a production server asks first, as F5 does. A retried file starts over: only **Retry** in the error dialog, while the job runs, continues a big file where it stopped.
- **Show** goes to the failed file (on a server: to its folder). **Show in Panel** goes to where the job put things. **Copy Errors** puts the list on the clipboard.
- The list is kept across restarts, in `activity.json` in Kermo's settings folder (only the first 50 failed files of each job). **Clear** empties it; × removes one entry.
- [Report On](#run-a-file) runs are there too, running and finished, with their own buttons. A copy made to run a file has no **Retry Failed**: its folder is gone once it failed — run the file again.

## Trash and delete

- F8 (⌥8, ⌘⌫, ⌦) **Move to Trash** asks nothing. ⌫ alone goes up a folder. On a server's panel the same keys are **Delete…**: Kermo asks, then deletes for good (a server has no Trash).
- In the Trash folder the same keys, and **File ▸ Put Back**, return items to where Kermo took them from. Missing folders are made and nothing is overwritten. Items Kermo didn't trash stay: use Finder. So does an item that Finder put in the Trash later under a name Kermo's item had there.
- ⇧F8 (⌥⇧8, ⌥⌘⌫, ⇧⌦) **Delete Permanently…** asks, listing what goes (↩ is Cancel, ⌘↩ deletes), then deletes without the Trash. It stops at a volume mounted inside the folder (a share, a disk image), as `rm -r --one-file-system` does: what's on it stays, and the summary names it. F6 to another volume stops there too.

> [!WARNING]
> **Delete Permanently…** and **Overwrite** can't be undone: the old file is gone.

## Undo and redo

**Edit ▸ Undo** (⌘Z) and **Redo** (⇧⌘Z) step through the last 100 file actions in the window, whichever panel they happened in.

- **Covered:** move, **Move to Trash**, **Put Back**, copy (the copies go to the Trash), **Rename…**, **Multi-Rename…** (one step), **New Folder…**, **New File…** and links (the new item goes to the Trash).
- **Not covered:** **Delete Permanently…**, Admin operations, permissions and owner, tags, extract and compress, split and combine, and everything on a server.
- Items that merged into or overwrote something aren't undone. Undo never overwrites: if the old name is taken again, it stops with an error.
- Undo of a copy or a new item moves only that item to the Trash: if it was renamed (in Finder, say) and something else now has its name, that other item stays, and Kermo says so. Undo of **Move to Trash** likewise takes only the item it moved there: another item in the Trash under that name now stays. Undo of a move goes by name and never overwrites.

## Preview

- ⌃Q (**View ▸ Quick View**) turns the other panel into a view of the cursor's item, with three tabs at its top: **Preview** (below), **Info** (see [Info](#tags-info-and-permissions)) and **Git**, which a file in a Git work tree has: its state in words (`Git: modified`) and **⌃D Git Diff**, **⌃L Git Log**, **⌃⇧A Stage**, **⌃⇧U Unstage** to click, as the keys do. Quick View keeps the tab you chose until you quit. ⌘Y opens Quick Look on the marked files, or the cursor's.
- Quick Look shows text it knows by its extension (`.txt`, `.log`, `.json`, scripts …), but a config without one it knows (`.conf`, `.env`, `.bak`, `syslog.1`, `server.key`, or no extension at all) only as an icon. Kermo looks at such a file's start and, when it's text, ⌃Q shows it itself: read-only, with F3's colors (syntax, error and warning lines, terminal colors) and line numbers if they're on in the viewer (`l`). Over 256 KB it shows the first 256 KB and says so; F3 views it all. ⌘Y shows it through a `.txt` copy with the file's own name in the title: a clone where the volume allows, else its first 4 MB. The copies are read-only, for you alone, and go when Quick Look shows something else or closes, and when you quit; Quick Look's **Open with** opens such a copy, so edit with F4.
- Binary files, and everything Quick Look shows itself (images, PDF, video …), look as before.

## Context menu

Right-click an item for its menu: Open, Open With, Quick Look, View, Edit, Get Info, Reveal in Finder, **Share…**, Open in Terminal, **Run On ▸** for a file that runs, Copy Path and Copy Name, then New File…, Rename…, Copy Here As…, Copy To…, Move To… and Move to Trash (Delete… on a server). Clicking an item outside the marked ones acts on it alone.

### Run a file

**Run On ▸** runs a program or a script in the [terminal](terminal.md): on the machine it's on (first, marked **here**), or on **This Mac** or any server Connect… lists, from a copy there. A file runs if it has its x bit (green in the list), or if it's a script by its extension — `.sh`, `.bash`, `.zsh`, `.py`, `.pl`, `.rb`, `.js`, `.php` — which runs through `bash`, `zsh`, `python3`, `perl`, `ruby`, `node` or `php`. Kermo never changes the file to run it. A file on a disk of this Mac's (not a network one) is looked at first: a script's `#!` line picks its interpreter, a Linux program can't run on This Mac and a Mac program can't run on a server (their rows say why), and a file whose bytes name no program and no `#!` doesn't run by its x bit alone (every file on a FAT disk has one). A server's file isn't read: its x bit, or its extension, is all there is. A link isn't run: run the file it points to. Run On is for one file at a time; it's also **File ▸ Run File On…** and in ⇧⌘P, which asks where when there's more than one place.

It runs in the file's folder: a shell of this Mac's at its prompt goes there first; on a server it runs in a new SSH tab each time, as the server's user — from a root panel too, never as root. On a [production server](safety.md#production-servers) Run asks every time, with ↩ on **Cancel**, and the [production log](safety.md#production-log) keeps the file's path and its SHA-256, as the server hashed it just before; the status line says when the server gave none.

**On another machine** a row says how much it copies. The copy goes through the [operations queue](#the-operations-queue) — its progress and its line in [Activity](#activity) — into a folder of its own, then runs from there: on a server in `~/.cache/kermo/run/` (not `/tmp`, often mounted `noexec`), on this Mac in `~/Library/Caches/com.dmn.dfilemanager/run/`. The folders are owner-only, the copy too (`chmod 700` on the copy, never on your file). They stay, so ↑ in the terminal runs it again; Kermo's own folders there that are more than a day old go as the next one is made — with whatever the program wrote into its folder, so have it write elsewhere what you want to keep — and nothing else there is touched. A login shell that isn't `sh` (csh, fish) is no matter: the folder is made by `sh`. A locked server of the two asks for Touch ID; a production one asks once for the copy and the run together (↩ = **Cancel**). If the copy doesn't finish, nothing runs and its folder goes. A server's file that turns out to be a Linux program isn't run on This Mac: its copy goes. A program for an older Mac or another processor may still be stopped by macOS when it runs (`Killed: 9`); Kermo doesn't sign it or take its quarantine off.

Hold ⌥ for **Run With Arguments On ▸**: the line waits in the terminal, a `cd` to the folder in front of it, for you to add arguments and press ↩. Nothing runs before your ↩, so it doesn't ask to run and goes into no log; a copy to a production server still asks first. On a server the line goes into a new SSH tab, never into one that's open — someone may be root there by now.

**Report On ▸** runs it the same way — here, or from a copy elsewhere — but without the terminal, and shows only what it printed, in a window of its own that you can leave open while you work. It gets no input: a script that reads gets end of file, not a wait. Until it ends you see what runs and for how long (⎋ stops it); after a minute it asks: **Wait 1 Min More** (↩), **Show Output** (from then on as it comes), **Stop** — and **Run in Terminal** if it said nothing yet, as a program waiting for input would. Then its output, errors in red, how it ended and how long it took: ↩ closes, ⌘C copies, ⌘S saves, ⌘R runs it again, and ✨ Explain looks at a failure (with [AI](ai.md) on). While it runs, **In Activity** — or closing the window — hides it and it runs on in [Activity](#activity); only **Stop** (⎋) stops it — and **Run in Terminal**, which runs it there instead, and quitting Kermo (which asks first). Stopping it stops what it started too (a script's `sleep`), on a server as well; what it left running in the background (`&`) after it ended on its own keeps going — on a server, one that still writes to the report keeps it open, so send its output elsewhere (`> log 2>&1 &`). On a production server it asks every time, and the production log gets the line with the file's SHA-256 as it starts, and how it ended (`"error":"stopped"` for a Stop). **File ▸ Report File On…** and ⇧⌘P do the same.

**Reports in Activity.** A running report has a card there — where it runs, for how long, its last line — with **Show** (its window again) and **Stop…** (asks first). A finished one stays in the list: ✓ or ✕, how it ended, its last line (red from stderr); **Show Report** opens its output as it was kept (read-only: ⌘C, ⌘S, ✨ Explain), **Run Again** runs the same file on the same machine (production asks again; a copy is made again, of the file as it is now). One that failed, or that you stopped, puts the red ◆ on the button and a number on the Dock icon until you open Activity; one that took over a minute and ended while Kermo wasn't in front sends a notification (its exit and time, never its output) — a click opens its report. A report Kermo was quit during says "stopped at quit", with no output kept. The last 50 are kept, each one's output its last 256 KB, from production servers too: in `reports/` in Kermo's settings folder, owner-only. Output may hold secrets — × deletes one report and its output, **Clear** all the finished ones.

## Rename, create and link

- ⇧F6 (⌥⇧6) **Rename…** renames the cursor item and preselects the name without its extension. A case-only change works; `/` is refused.
- ⇧⌘M **Multi-Rename…** renames the marked items with a live preview. **Name** and **Extension** take `[N]` name, `[N2-5]` characters 2 to 5, `[E]` extension, `[C]` counter, `[P]` parent folder, `[YMD]` and `[hms]` modification date and time. Then come **Find** and **Replace** (tick **Regex ($1 in Replace)**), **Case** and the counter's start, step and digits.
- **Rename N** stays off while a new name is invalid or taken (red). The names are applied together: swaps work, and one failure puts everything back.
- F7 (⌥7, ⇧⌘N) **New Folder…** makes nested folders from `a/b/c`. ⇧F4 (⌥⇧4) **New File…** creates an empty file and opens it in the editor. ⌘N (**File ▸ New Editor Document**) opens an empty Untitled in the editor instead, with no file anywhere until you save it; see [Viewer and editor](viewer-editor.md#untitled-and-save-as).
- ⇧F5 (⌥⇧5) **Copy Here As…** copies the cursor item next to itself under a new name: `nginx.conf` proposes `nginx.conf.bak` with `.bak` selected, so ↩ makes the backup. With several marked, it asks for a suffix (`.bak`) and adds it to each name. A folder is copied whole. A name that's taken is an error, nothing is copied and nothing is replaced. Undo moves a copy to the Trash, one copy per ⌘Z.
- ⌥⌘L **Create Symbolic Link…** and **Create Hard Link…** (**File ▸ Links**; the hard one has no key) link the cursor item, proposing the other panel's folder. A symbolic link stores the absolute path; a hard link needs a file on the same volume. ⌘J **Go to Link Target** opens the target's folder with the target selected.

## Drag and drop

Drag items to the other panel, onto a folder row or onto a sidebar place; files can also come in from Finder or go out to it or another app. Dragging a marked item takes all marks. A drop moves within one volume (or within one server) and copies to another volume or to another server; hold ⌥ to force a copy, ⌘ to force a move. Dropping into the folder the items are already in does nothing. On the ⌃O terminal a drop types paths instead ([Terminal](terminal.md)).

## Archives

↩ on an archive opens it as a read-only folder: zip, jar, war, ear, apk, ipa, tar, tgz, tbz, tbz2, txz, tzst, 7z, rar, iso, cpio, xar, and `.tar.gz`, `.tar.bz2`, `.tar.xz`, `.tar.zst`, `.tar.lz4`. Kermo lists every entry first, so a big archive takes a moment. Zip names saved in a Windows code page (Cyrillic CP866 or CP1251) are detected and shown correctly.

- Inside, ⌫ goes up, ↩ on a file extracts it to a temporary folder and opens it, and F3 views it. What ↩ opens is quarantined, so Gatekeeper checks it first: with the archive's own quarantine if it has one, as Archive Utility does, else as a download from Kermo. The copy is read-only, as the status line says: it's in a temporary folder that goes a day later, so the app says it's locked and offers to duplicate it; to keep changes, Extract it (⌥F9) first. Delete, rename, paste and drops are refused.
- **Extract…** (⌥F9, and F5 inside an archive) unpacks the marked entries (or the cursor's) into the folder you confirm, by default the other panel's. On an archive file in a normal folder F5 copies the file; ⌥F9 extracts all of it.
- Names that already exist ask **Keep Existing** (folders merge), **Overwrite** or **Cancel**. Then the archive unpacks into a hidden `.kermo-extract-…` folder there and moves out once it's all done: if it fails or you stop it, nothing of it lands, your files stay as they were, and the output window says so under tar's error.
- What a quarantined archive (a download) unpacks is quarantined too, as Archive Utility does; a clean archive's isn't.
- All of a tar (`.tar.gz`, `.tar.xz` and the like) isn't read once first just for its names: into an empty or new folder it unpacks straight in. Into a folder with things in it, it unpacks into a hidden `.kermo-extract-…` folder there; when tar is done, names that exist ask the question, and **Cancel** removes what was unpacked. If tar fails or you stop it, nothing of it lands. Where the archive has a file and the folder a folder of that name, or (with Keep Existing) the archive a folder and the folder a file or link, yours stays, and you're told.
- ↩ or F3 on one file inside a tar stops reading the archive at that file.
- ⌥F5 **Compress…** packs the marked items into a `.zip` it proposes in the other panel's folder, named after the item (or the current folder, for several). Edit the path to change it. The extension picks the format: `.zip`, `.tar.gz`, `.tgz`, `.tar.bz2`, `.tar.xz`, `.7z`. A name that exists is refused, and no `._` files are added. A name starting with `@` (Synology's `@eaDir`) is packed as itself. The archive appears only once tar has finished without an error: stopped with ⎋, short of disk space or unable to read an item, it leaves nothing under that name (the output window says why), and a file that took the name meanwhile stays as it is.
- Extract, Compress, Split and Combine run in an output window, not in the queue: no progress row, no undo.

## Split and combine

**File ▸ Split & Combine ▸ Split File…** cuts the cursor file into `name.000`, `name.001` … next to it. The size is bytes or with K, M or G (`650M`; it starts at `1G`, then keeps your last). Split refuses while any part of that name is there already (not only `.000`). **Combine Parts…** with the cursor on any part joins the set (starting at `.000` or `.001`, no gaps) into the name you confirm and never overwrites. Every part but the last must be the size of the first, and the last no bigger: otherwise they're parts of two splits, and Combine names the one that doesn't fit and joins nothing.

## Sizes, hidden files and sort

- Space on a folder marks it and counts its size. ⌥Space (**Calculate Folder Sizes**) counts every folder, and ⎋ (or **Cancel** in the status line) stops. It adds up file bytes, not disk blocks, skips volumes mounted inside (`/` counts its data once, through `/Users` and the other firmlinks), and is forgotten when you leave.
- An executable (a file with the x bit, a script or a program) has Finder's executable icon.
- **Size** shows a file's size (`310 B`, `4 KB`, `1.2 GB`) and a folder's once counted. A folder not counted yet and a special file (a named pipe, a socket, a device) leave it empty; the row's tooltip says what a special file is.
- **Modified** reads `Today 13:33`, `Yesterday 09:10`, `Oct 14 13:32` for this year and `2024-03-01` before, 24-hour. "Today" moves on at midnight. To see `2024-03-01 13:33` everywhere: `defaults write com.dmn.dfilemanager isoDates -bool true` ([options](configuration.md#options)).
- ⇧⌘. (**View ▸ Hidden Files**) shows names starting with `.` and files with the hidden flag, in every panel, and is remembered.
- Click **Name**, **Size** or **Modified** to sort, again to reverse. Folders stay first. Each folder remembers its sort. A folder of more than 5,000 items sorts in the background: the list stays as it was until it's done (`Sorting…` in the status line after a moment), and the cursor stays on its item.

## Tags, Info and permissions

- ⌃1…⌃7 toggle Finder's colors (red, orange, yellow, green, blue, purple, gray); the first marked item decides whether all gain or lose it. ⌃0 removes all tags. ⌃T **Tags…** sets them by name, comma-separated.
- ⌘I **Get Info** opens [Quick View](#preview) in the other panel on its **Info** tab, for the cursor's item (the folder itself on `..`); it follows the cursor from there. Rows, a name and its value: path, kind, size (the exact bytes, then short), owner, mode, flags, dates, inode, xattrs, quarantine, ACL and, once the cursor rests on a folder, its contents. Buttons: **chmod**, **chown**, **Hidden**, **Locked (uchg)**, **Remove Quarantine**, **Code Signature**, **MD5**, **SHA-1**, **SHA-256**. The first checksum you press reads the file once for all three; the other two then show at once. A refused change offers **Try as Administrator**. Moving the cursor or closing Quick View stops what's still on its way (a folder's size, a hash).
- On a server, Info says what the folder's listing knew — server, path, kind, size, modified, owner, mode — and asks the server nothing; **Permissions & Owner…** (⌘⌥A) changes them there.
- ⌥⌘A **Permissions & Owner…** takes `755`, `me:staff` or `644 me:staff` for the marked items. A part left as shown isn't changed. A numeric owner needs its colon (`1000:`); without it Kermo asks before taking the number as a mode. It doesn't enter folders and changes a symbolic link itself. On a server, where the server can (`lsetstat@openssh.com`: OpenSSH 8 and later on a recent system), Kermo changes each item itself — a link's owner, not its mode, never what it points to. Where it can't (an older server, or Ubuntu 20.04 and RHEL 8 for a mode), it leaves the links it listed out, and on a [root panel](root-panel.md) or a login as root it refuses and says why. When a mode change leaves links as they are, it says so.
- A right-click on a panel's column headers ticks the columns to show — Size, Modified, Permissions, Owner, Group — in every panel. Name always shows; Git comes and goes with a work tree. View ▸ **Permissions & Owner** switches the last three together. In a narrow panel columns drop out by themselves and come back when it widens; your choice stays.
- ⇧⌘R **Reveal in Finder**, ⇧⌘C **Copy Path** and ⌥⌘C **Copy Name** (one per line) act on the marked items. **File ▸ Share…** (also in the context menu) opens macOS's list for them — AirDrop, Mail, Messages and the rest; Kermo sends nothing itself. Files on this Mac only.

## Administrator rights

**File ▸ As Administrator ▸ Copy as Administrator…**, **Move as Administrator…**, **New Folder as Administrator…** and **Delete as Administrator…** ask for your password in the standard macOS dialog. They skip the queue: no progress, no undo. Copy asks before it replaces what's in the destination, Move never overwrites, and Delete runs `rm -rf` after a question that shows the command as it will run (↩ is Cancel there, ⌘↩ deletes). Before the password is asked, Copy and Move refuse what F5 and F6 refuse: a folder into itself or below it, and an item onto itself. They also refuse a destination where a link has the item's name: root would write where the link points.
