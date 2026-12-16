# Stool Tracker: Guild Tax addon for WoW Forever

**Stool Tracker** is a guild tax addon for **World of Warcraft: Forever**. It adds a **Guild Tax** tab to the guild window that tracks what each guild member earns, works out the tax they owe, and confirms payments made into the guild bank. It was made for the `<toilet>` guild on the US PvP server, and works for any guild.

**Download:** [Stool Tracker on CurseForge](https://www.curseforge.com/projects/1843188)

![The Guild Tax tab](screenshots/guild-tax-tab.png)

## Features

- **Tracks earnings automatically:** loot, quest rewards, vendor and auction sales, COD payments, mail and trades. The guild master chooses which of these are taxed, with mail and trades split into guild members and everyone else.
- **Flat tax rate or monthly tax brackets,** set by the guild master and shared with the whole guild.
- **Pay in the guild bank:** opening the guild bank offers to deposit what you owe. Extra counts as credit, and withdrawals count against what you've paid.
- **Confirmed payments:** officers and ranks the guild master picks confirm deposits by reading the guild bank's money log.
- **Guild master tools:** correct a member's payment, recount everyone's payments from the money log, or clear every balance to zero, all signed so other members' addons accept them.
- **Playing with the addon off:** the guild master and confirming ranks are told when a member played with the addon off, or gained gold it couldn't track. Crashes that a guildmate's addon saw don't count, and the guild master can dismiss what does.
- **Mains and alts:** characters on the same account share one tax bill, with each character's own earnings and tax shown.
- **Monthly history and overdue tax,** in Pacific time, with a breakdown of where each member's gold came from.
- **Works without the guild master online:** tax settings are signed by the guild master, so any member can pass them on and nobody can fake them. A recovery code restores the guild master's key after a reinstall.
- **Syncs through the guild:** members' addons share totals, history and payments, and new members get the guild's history automatically.

## Screenshots

| | |
|---|---|
| ![Mains and alts](screenshots/show-alts.png) | ![Where the gold came from](screenshots/earnings-breakdown.png) |
| ![Tax settings](screenshots/tax-settings.png) | ![Monthly tax brackets](screenshots/tax-brackets.png) |

## Installing

Install it from [CurseForge](https://www.curseforge.com/projects/1843188), or copy the `StoolTracker` folder to `World of Warcraft\_forever_\Interface\AddOns\` and restart the game. The folder must be named `StoolTracker`, with `StoolTracker.toc` directly inside it.

Open the guild window and click the **Guild Tax** tab on the right.

## For guild masters

1. Open **Guild Tax**, click **Change Tax**, choose the rate or brackets and what gets taxed, and click **Save**.
2. Write down the **recovery code** that appears and keep it private. After a reinstall, enter it under **Change Tax > Recovery Code**.
3. Members' addons pick up the tax from you, an officer, or other members.

## Limits

Earnings are reported by each member's own addon. The addon can't stop someone who edits their copy from under-reporting, and it can't see gold earned while it isn't running. That gold is flagged as untracked and not taxed.

## Development

The addon is plain Lua with no dependencies. The tests run outside the game with Lua 5.1, the version WoW uses:

```
lua tests/core_test.lua
lua tests/ed25519_test.lua
```

Ed25519 signatures use code adapted from [ccryptolib](https://github.com/migeyel/ccryptolib) (MIT license). See the notice in `Ed25519.lua`.
