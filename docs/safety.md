[Kermo documentation](../README.md#documentation)

# Safety on servers

What Kermo does to keep a server safe from a slip, and what it keeps on your Mac. Kermo has no telemetry. Its network traffic is the ssh connections you open, the `smb://`, `nfs://` or `afp://` shares you mount (macOS does that), [computers nearby](servers.md#connect) looked for on your own network while a Connect picker is open, once you've asked for that, and [one request a day to GitHub](install.md#updates) for the latest release, which **Kermo ▸ Configuration ▸ Check for Updates Automatically** turns off. GitHub counts those requests; how many there were is the one number we see.

## Production servers

[Mark a server as production](servers.md#mark-a-server-as-production) and Kermo treats everything you do there with more care:

- **Purple, not red.** A production server carries a purple PROD chip wherever it shows: the path bar, panel and terminal tabs, server pickers, tunnels, Run on Servers, Activity and the title bars of the viewer and the editor (menus say PROD in purple). Purple also marks its icon in the sidebar, the line under an active panel's path bar there (a root panel's too), the line under its tab in front, and its name after F5 and F6 in the key bar when they copy or move there. Red is kept for what failed; orange is a [root panel](root-panel.md).
- **Changes ask first**, in a question with the server's purple PROD strip ([how a question asks](#how-a-question-asks)). That covers saving a file (the first save in an editor; later saves there don't ask again), reverting a version, copying, moving, deleting, renaming, changing permissions, extracting, synchronizing and reloading a service. A new folder is created without a question, but it is logged; the questions for a name (new file, rename, permissions) show the strip over the field. A rename from an [editor tab](viewer-editor.md#rename) types the name on the tab, which has no strip, so a question with it follows ↩. A rename never replaces a file that's there.
- **Dangerous commands ask.** A command from ⌘E, F2 or the user menu asks (“Run this command on web-01?”, the command under it as it will run) when any command in the line (after `;`, `&&`, `||`, `|`, inside `$(…)`) is `rm`, `mv`, `chmod`, `chown`, `dd`, `truncate`, `shred`, `unlink`, `find` with `-delete` or `-exec`, `rsync --delete`, `git clean`, `git reset --hard` or `systemctl stop` / `restart` / `disable` / `mask` / `kill`, also behind `sudo`, `env`, `xargs` and the like, or when it writes over a file with `>`. Any other command runs without a question, and is logged. [Run on Servers…](commands.md#run-on-several-servers) asks once for all the production servers it runs on, with ↩ on **Cancel**.
- **Safe defaults.** On every production question ↩ answers **Cancel**; the action takes **⌘↩**. A copy that lands where a save would be [checked first](config-checks.md#copies-arent-checked) (`sudoers`, `sshd_config` …) says so in its question.
- **A log of what you did.** See below.
- **Opening a tunnel doesn't ask:** a tunnel changes nothing on the server by itself.

## How a question asks

Every question before a change reads the same way, top to bottom:

1. **The title** names the action and where: “Delete 2 items on web-01 permanently?”, “Restart nginx on web-01?”.
2. **A strip** with the place's chip: purple PROD for a production server, orange ROOT for a [root panel](root-panel.md) or an administrator's command on this Mac. Nowhere else.
3. **What exactly**: up to five items with their size, as the panel shows it (a folder's once counted), then “and 12 more”.
4. **The command**, in a mono box, exactly as it will run, when a command runs: a restart, a reload, ⌘E and F2 on a production server, Run on Servers, the administrator's delete. A line over it says how it runs: “Runs on web-01 as root, through the server's sudo.”
5. **What follows**, in a sentence: “A server has no Trash. This can't be undone.”
6. **Safe keys.** On a production server, and for what can't be undone (deleting for good, overwriting, deleting a saved server or tunnel), ↩ answers **Cancel** and the action takes **⌘↩**; a line of keys under the question says so. Elsewhere ↩ is the action, as in any dialog. ⎋ is always Cancel.
7. **The button** says what it does — Delete, Restart, Run, Copy — and is red only for what can't be undone.

Questions about a window are sheets on that window. Only quitting, which is about the whole app, asks in a window of its own.

## Production log

On a production server, what Kermo does there goes into `~/.config/dfilemanager/audit.jsonl`, one JSON line each:

- saves and reverts (a failed check shows as its exit status and what became of the file; a passed or skipped check leaves nothing in the line);
- commands (⌘E, F2, Run on Servers…, the editor's Execute in Terminal, [Run On](files.md#run-a-file) with the file's `sha256` — not what's typed in the terminal itself);
- copies, moves and deletes (F5, F6, F8, Synchronize);
- renames, permissions, new folders, extracting and reloads;
- a key added with Copy SSH Key to Server…;
- [tools'](tools.md) actions (`"action": "tool ufw delete"`), with what was sent, its secrets and the sudo password as `•••`.
- what the [AI](ai.md#what-asks-every-time) did there — the chat's model or an agent in Kermo's terminal: commands (Server Info's look too), saves, copies, Tools actions — marked `"by": "ai"`.

Each line has the time, the server as you wrote it and, as `identity`, the user, host and port ssh really reaches (an alias resolved), the paths, the command and its exit status. There is no exit status for a command handed to Terminal, and a reload stopped with ⎋ says it may have run. `"root": true` marks what ran as root from a root panel: saves, copies, moves, deletes, renames, permissions, new folders and reloads. Commands and extracting always run as the user and carry no `root`. If a line can't be written, the status line says so once.

Read the log with `grep` or `jq`, or choose **Server ▸ Production Log** (or search for it).

> [!WARNING]
> A command line may hold a secret (`mysql -pXXX`, a token in a `curl` header). The file is owner-only, but it's a plain file on this Mac. Turn the log off in Settings › Servers & Safety, or with `defaults write com.dmn.dfilemanager auditLog -bool false`.

## What stays on this Mac

| Where | What | Protection |
|---|---|---|
| `~/.config/dfilemanager/` | Settings, saved servers (no passwords), the production log | Folder `0700`, files `0600` |
| `~/.config/dfilemanager/saves.noindex/` | A file's text from before an [in-place save](viewer-editor.md#editor), while that save runs; left only when it was cut short | Owner-only, out of Spotlight and Time Machine; each launch names a copy left there |
| `~/.config/dfilemanager/history.noindex/` | Versions of the server files you saved, `.env` and keys included | Owner-only, out of Spotlight and Time Machine; [turn it off](server-files.md#file-history) |
| `~/.config/dfilemanager/editor.noindex/` | The editor's tabs (paths, servers, never a password) and the [drafts](viewer-editor.md#drafts) of what isn't saved yet — a secret you typed included, until you save it or Don't Save | Owner-only (folder `0700`, files `0600`), out of Spotlight and Time Machine; not encrypted. Don't Save removes the file, not what an SSD or a snapshot may keep |
| `~/.config/dfilemanager/ai/` | The last 50 [AI chats](ai.md#chats-on-this-mac): what went to your provider, secrets as `•••`, never your key | Folder `0700`, files `0600`; [turn it off](ai.md#chats-on-this-mac) |
| Login Keychain | "Kermo: host" (ssh password), "Kermo sudo: host" (sudo password), "Kermo AI: address" (your [AI provider's key](ai.md#your-own-ai), for that address only) | Keychain; each only if you chose to save it |
| Memory | The sudo password for 5 minutes after its last use | Forgotten at screen lock, sleep and **Disconnect** |

Server passwords are never put on a command line or in a file. A [locked server](servers.md#lock-a-server) asks for Touch ID or the Mac password before you use it, by its saved address, an `~/.ssh/config` alias of it or any other way of writing it ssh takes to the same user, host and port. An IP address and its DNS name stay two servers to Kermo: save the one you use, or give the other the same lock. When `ssh -G` can't tell where an address goes (a broken `~/.ssh/config`), Kermo takes it for the locked or production server it may be: it asks for Touch ID (an unlock of its own, not the server's), shows PROD and writes the log — a question too many, never one too few.

A file from a server or an archive that **↩** opens in another app is quarantined first, as a browser's download is, so Gatekeeper asks before a script or app runs ([server files](server-files.md#open-and-edit), [archives](files.md#archives)).

## What listens on this Mac

Only [SSH tunnels](tunnels.md) listen, temporary ones too, and only on `127.0.0.1` and `::1`. Any program or user on this Mac can connect to such a port, so keep a tunnel to a production database off when you don't need it.

With [agents in Kermo's terminal](ai.md#switch-it-on-and-connect-claude-code) allowed (off until you switch it on), Kermo also listens on a socket file in a folder only you can open — not a network port — and lets in only programs started in its own terminal tabs.

Any page or app can open a `kermo://` address. Kermo answers only `kermo://new` (an empty editor document) and `kermo://show` (the editor as it was): no path, text or setting rides on one, and any other address does nothing. The [shortcut from any app](viewer-editor.md#from-any-app) is that one key, registered with macOS: Kermo asks for no Accessibility or Input Monitoring permission and sees no other key.
