# The Fishing Log (Test)

This is a test build of [The Fishing Log](https://www.curseforge.com/wow/addons/the-fishing-log) for WoW: Forever. It is not the main addon. If you just want to fish, install that one from CurseForge and ignore this.

I use The Fishing Log and wanted to try some changes to it. This is my working copy, put here so the author and anyone who feels like testing can read the code and pull updates. None of it is official and it can break.

It only talks to other copies of the test build, so your realm is going to look empty: no records, bounties, matches or events from anyone on the main addon. It also keeps its own saved data, so your real log isn't touched.

## What's different from 1.1.6

Everything here is on top of 1.1.6. I started from 1.1.4 and merged the original's 1.1.5 and 1.1.6 in when they came out, so the Tacklebox, Fishing Permits and the rest of those releases are all here. The build by build notes are in [CHANGES.txt](CHANGES.txt).

### It's a separate addon

- It installs as "The Fishing Log (Test)" in its own folder with its own saved data. The version is the original's, 1.1.6, with a build number next to it.
- It has its own message prefix, finder channel and save macros ("TFL Test 1" to "TFL Test 4"), so it can't see the main addon and doesn't touch its macros.
- A chat message at login says it's the test build. It also tells you once if it hears from someone on a newer build than yours.

### Character panel

- Your character stays on the left third of the journal, wearing your saved fishing outfit. Drag to turn it, scroll to zoom.
- Above it is the region and rule set you're on and your rank there. Below it are your title and XP bar.
- The pages use the right two thirds.

### Record sync

- Whisper follow-ups go back to the player who asked, including when you share no guild or group with them.
- Record tallies are sent in whisper exchanges too.
- Record books also pass along a rotating share of other people's records, including people who are offline. A book is still capped at 80 records.
- You get a toast and a sound when a sync starts, and a report afterwards showing who you synced with and which records came in. `/tfl synclog` reopens the last ten. There are switches for the toast, the report and the sound in settings.

### Region and rule set

- The addon works out which region and rule set your character is on and says so at login.
- Records, standings, bounties and events are kept apart for each one and swapped when you log in somewhere else. The original keeps one pile for the whole account.
- Every message carries a one character code for the sender's region and rule set. Anything from a different one is ignored.
- If it can't tell where you are, it says so and syncs nothing.

### Logbook

- A water is only listed for a session if you caught a fish there. The original also lists every water you passed through, with 0 fish.

### Pages

- Page headings are centred under the window title. The page count is centred under the right hand page, where it used to sit in the bottom right corner behind the frame.
- Bounty: the poster is narrower and the standings stay inside the panel. Rows show the count on its own without the podium XP repeated, and the list stops at the top 100 plus your own row.
- Frenzies: the strip at the top has fixed places for the active count, the next frenzy and the countdown, so it stops moving around. "Active now" is now "Active", the search box is wider, and the "N more start in the next hour" line is gone.
- Goals: the fish picker and the goal list fit the page.

### When the finder channel is locked

The addon joins a chat channel to find other people running it. If somebody puts a password on that channel, the original keeps retrying and the game's password box keeps coming back.

- The test build closes the password box and tries the next name. There are 20 names.
- If all 20 are locked it makes a spare channel. The spare's name includes when it was made, by the server's clock.
- Copies tell each other which channel they're in and which names turned them away.
- When two open channels meet, the copy in the newer one moves to the older one.
- If someone tells your copy that the channel you're in refused them, it joins theirs, says so once in the old channel so the others follow, and leaves. It does this at most once per half hour. After that it checks the old channel for itself and goes back if it's open.
- It remembers the channel that worked and tries it first next login.
- If it can't find anyone it asks the anglers you run into, and after a few minutes it suggests heading to a major city.

### Commands for testing

- `/tfl clientdiag` has extra lines for region and rule set, channels, and the builds it has heard from.
- `/tfl channeltest` checks what the game allows on a custom channel. It also takes `slots`, `rate`, `join NAME` and `base NAME`.

### What I left alone

The version number, the launch date, the bounty fish order and the field order of every existing message are the same as 1.1.6. Sync still goes by guild, group and whisper. The channel is only used to find people.

## Install

The folder has to be named `TheFishingLogTest` or the game won't load it.

With git, from `World of Warcraft\_forever_\Interface\AddOns`:

```
git clone https://github.com/0xdreadnaught/TheFishingLogTest.git TheFishingLogTest
```

Run `git pull` in that folder to update. If you download the ZIP instead, rename the folder after unpacking, because GitHub adds `-main` to the name.

Restart the game. A `/reload` won't find a new addon. In the AddOns list turn on "The Fishing Log (Test)" and turn off the original. If both are on, the test build shuts itself off and tells you so at login.

The test build starts with an empty log. To bring yours over, log out, then copy `TheFishingLog.lua` to `TheFishingLogTest.lua` in `WTF\Account\YOURACCOUNT\SavedVariables`. Do the same in each character's `SavedVariables` folder.

The original keeps one pile of other people's records for your whole account. If you copy that file, the test build files all of it under the region and rule set of the first character you log in. If you play on more than one rule set and want clean boards, copy only the character files. Those hold your own journal, bests and XP.

## If you're testing

At login the addon says which region and rule set it thinks you're on, for example "You are on Americas & Oceania, PvP". I've only been able to check that on a PvP character, so tell me if yours is wrong. If it says it couldn't tell, type `/tfl clientdiag` and send me the lines that start with "World".

Records, bounties and events only reach people on the same region and rule set as you who are also on the test build, so expect it to be quiet until a few of you are on.

## For the author

The first real commit is 1.1.4 untouched (`18e3680`), then one commit per build. 1.1.6 untouched is `0b7232f`, merged in at build 27. This shows everything that differs from 1.1.6:

```
git diff 0b7232f HEAD -- . ':!tests' ':!README.md'
```

The version line is the original's on purpose. The build number is the `X-Build` line in the toc. It goes out as an extra last field on `WHO` and `HERE`, which is how a tester on an older build gets told to update. After it come the finder channel the sender is in and the channel names that refused them lately.

The network split is four constants: `MF.PREFIX` and `MF.CHANNEL` in `Comm.lua`, `PREFIX` in `Rework/RealmPage.lua`, and `MACRO_NAME` in `Storage.lua`. The original's own channel move in 1.1.6 is switched off here (`MF.OLD_CHANNELS` is empty), because the test build has its own channel names. Message formats are the same as 1.1.6 with three exceptions: the envelope, the extra fields on the end of `WHO` and `HERE` described above, and one new message, `MOVE`, which a copy sends in a finder channel it is leaving because the channel has been locked. The envelope: `LIVE1~<launch>~...` is now `LIVE2~<launch>~<world>~...`, where the world is one base-36 number for region and rule set (`1` is Americas PvP). That is `World.lua` plus the envelope lines in `Comm.lua`. The region comes from `GetCurrentRegion()` and the rule set from the `PvPRuleset`, `RPRuleset` and `HardcoreRuleset` game rules. I have only checked it on one PvP character. Roleplay and Hardcore are read from the rule names.

## Tests

The tests run the real addon files against a fake game client. You need Node.

```
cd tests/lua-parser && npm ci && cd ../..
bash tests/run-all.sh
```

They can't tell you how anything looks or whether two real players sync. In game I've seen two test builds find each other and start a sync, and the addon move off a locked channel to the next name. I haven't checked yet that everything in a sync arrives. The spare channels, the move announcement and the move back have only run in these tests.
