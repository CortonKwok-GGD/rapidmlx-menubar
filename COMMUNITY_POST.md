# Show & tell: rapidmlx-menubar — menu bar control + memory monitor for a personal Mac mini

**Repo:** https://github.com/CortonKwok-GGD/rapidmlx-menubar

Hi everyone! I've been running Rapid-MLX on my **Mac mini (16 GB)** as my
daily driver — the same machine I browse, code and chat on. Two things
kept bugging me:

1. **Starting/stopping the server was fiddly**, and if it crashed I'd only
   notice when the next request hung.
2. **Prefix cache grew silently** during long chats until Metal active
   memory ate half my RAM — and `Activity Monitor` can't show that,
   because Metal weights live in *wired* memory, not in any app's RSS.

So I built two tiny Swift menu bar tools (no Xcode, no Electron, just
`swiftc`):

**rapidmlx-ctl** — a one-click watchdog in the menu bar:
- ▶️ start server / ⏏️ stop / ⏸️ release prefix cache
- auto-restarts the server if it dies while it should be running
- ⏸️ keeps the **most recent turn warm** and frees ~90% of the cache —
  so your next follow-up stays fast. On stock Rapid-MLX it gracefully
  falls back to the built-in full clear.

**membar** — memory monitor that shows what Activity Monitor can't:
- real pressure percentage (same source as `memory_pressure`)
- per-app memory grouped by business logic
- **GPU inference memory** (from Rapid-MLX `/metrics`) — the numbers you
  can't see anywhere else on Apple Silicon

Both are config-driven (paths, ports, intervals via plist), dev/runtime
isolated, and install with one `bash install.sh` each.

**Why not a fleet dashboard?** Because this is for *personal* machines —
the Mac mini that does inference AND your office work on the same 16 GB.
If you run a dedicated 24/7 inference box, you probably don't need it;
if you're like me and your Mac is both server and workstation, it makes
life noticeably easier.

The "keep latest turn" cache release is an optional patch to Rapid-MLX
(two small methods + one endpoint — details in `rapidmlx-ctl/PATCH.md`).
I kept it optional so the tools work against stock Rapid-MLX too. Happy
to upstream the patch if there's interest.

MIT licensed. Feedback and PRs welcome!
