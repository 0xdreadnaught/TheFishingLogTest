# The Fishing Log (Test)

This is a test build of [The Fishing Log](https://www.curseforge.com/wow/addons/the-fishing-log) for WoW: Forever. It is not the main addon. If you just want to fish, install that one from CurseForge and ignore this.

I use The Fishing Log and wanted to try some changes to it. This is my working copy, put here so the author and anyone who feels like testing can read the code and pull updates. None of it is official and it can break.

From build 29 it talks to the main addon, on the same channel and in the same message formats, so you sync with everyone who runs The Fishing Log. Builds before that only talked to each other. It keeps its own saved data, so your real log isn't touched.

What it's trying to show is that realm leaderboards can be right for one region and rule set without everyone having to update first. The original can't tell a PvP angler's records from a Normal angler's. This build only puts a record on your boards once it can tell the angler who holds it is where you are. That makes the boards fill more slowly, and you'll see fewer names than the main addon shows.

## What's different from 1.1.6

Everything here is on top of 1.1.6. I started from 1.1.4 and merged the original's 1.1.5 and 1.1.6 in when they came out, so the Tacklebox, Fishing Permits and the rest of those releases are all here. It only changes how the addon talks to other players and what it does with what it hears. The pages look and work like the original's. Earlier builds had a character panel and some layout changes; I took those out in build 28. The build by build notes are in [CHANGES.txt](CHANGES.txt).

### It's a separate addon

- It installs as "The Fishing Log (Test)" in its own folder with its own saved data. The version is the original's, 1.1.6, with a build number next to it.
- It uses its own save macros ("TFL Test 1" to "TFL Test 4") and doesn't touch the original's.
- A chat message at login says it's the test build. It also tells you once if it hears from someone on a newer build than yours.

### Who counts on your boards

- The addon works out which region and rule set your character is on and says so at login.
- An angler is placed on your region and rule set when there's a reason to say so. Another copy of the test build says where it is. Anyone else is placed when you see them out in the world, or hear from them in guild chat, say or yell.
- The game gives every character an ID with a number in it, and the number is different on different rule sets (6800 on my Americas PvP character, 6933 on my Americas Normal one). When the game hands the addon an ID along with a name, the same number as yours places that angler. That covers players you see inside dungeons and battlegrounds, and everyone in the channel's member list if the game gives IDs there, which I haven't confirmed yet.
- A record goes on your boards when the angler who holds it has been placed, whoever passed it to you. Until then it waits. Nothing is thrown away, and it shows up as soon as its holder is placed.
- Bounty scores and the XP list follow the same rule.
- A whisper doesn't count as proof, and neither does a message on the channel, because I haven't checked whether those can cross rule sets. If they can't, this gets a lot faster.
- Standing in a city helps. Everyone you walk past is placed, so their records go straight on when they arrive.
- `/tfl placed` shows how many anglers are placed and how many records are waiting, and a second line with what the IDs it has seen say. `/tfl placed recheck` moves records that were already on your boards into the waiting list until their holders are placed.
- Records, standings, bounties and events are kept apart for each region and rule set and swapped when you log in somewhere else. The original keeps one pile for the whole account.

### Record sync

- Whisper follow-ups go back to the player who asked, including when you share no guild or group with them.
- Record tallies are sent in whisper exchanges too.
- Record books also pass along a rotating share of other people's records, including people who are offline. A book is still capped at 80 records.
- You get a toast and a sound when a sync starts, and a report afterwards showing who you synced with and which records came in. `/tfl synclog` reopens the last ten. There are switches for the toast, the report and the sound in settings.

### When the finder channel is locked

The addon joins a chat channel to find other people running it. If somebody puts a password on that channel, the original keeps retrying and the game's password box keeps coming back.

- The test build closes the password box and tries the next name. There are 20 names.
- If all 20 are locked it makes a spare channel. The spare's name includes when it was made, by the server's clock.
- Copies of the test build tell each other which channel they're in and which names turned them away. The original doesn't, so it stays where it is.
- When two open channels meet, the copy in the newer one moves to the older one.
- If someone tells your copy that the channel you're in refused them, it joins theirs, says so once in the old channel so the others follow, and leaves. It does this at most once per half hour. After that it checks the old channel for itself and goes back if it's open.
- It remembers the channel that worked and tries it first next login.
- If it can't find anyone it asks the anglers you run into, and after a few minutes it suggests heading to a major city.

### Commands for testing

- `/tfl clientdiag` has extra lines for region and rule set, who is placed, channels, and the builds it has heard from.
- `/tfl channeltest` checks what the game allows on a custom channel. It also takes `slots`, `rate`, `join NAME` and `base NAME`. These use a message prefix of their own, which the main addon doesn't listen for.

### What I left alone

The version number, the launch date, the message prefix, the channel, the envelope, the bounty fish order and the field order of every existing message are the same as 1.1.6. Sync still goes by guild, group and whisper. The channel is only used to find people.

## Install

The folder has to be named `TheFishingLogTest` or the game won't load it.

With git, from `World of Warcraft\_forever_\Interface\AddOns`:

```
git clone https://github.com/0xdreadnaught/TheFishingLogTest.git TheFishingLogTest
```

Run `git pull` in that folder to update. If you download the ZIP instead, rename the folder after unpacking, because GitHub adds `-main` to the name.

Restart the game. A `/reload` won't find a new addon. In the AddOns list turn on "The Fishing Log (Test)" and turn off the original. If both are on, the test build shuts itself off and tells you so at login.

The test build starts with an empty log. To bring yours over, log out, then copy `TheFishingLog.lua` to `TheFishingLogTest.lua` in `WTF\Account\YOURACCOUNT\SavedVariables`. Do the same in each character's `SavedVariables` folder.

The original keeps one pile of other people's records for your whole account. If you copy that file, the test build files all of it under the region and rule set of the first character you log in. Type `/tfl placed recheck` afterwards to take everything the addon can't place off the boards until it can. Or copy only the character files, which hold your own journal, bests and XP.

## If you're testing

At login the addon says which region and rule set it thinks you're on, for example "You are on Americas & Oceania, PvP". I've checked that on a PvP and a Normal character. Roleplay and Hardcore I haven't, so tell me if yours is wrong. If it says it couldn't tell, type `/tfl clientdiag` and send me the lines that start with "World".

Your boards will look emptier than the main addon's. That's the point of the test: `/tfl placed` tells you how many records are waiting for their holder to be placed. If you see a name on a board that you know is on another rule set, that's the bug I most want to hear about.

The second line of `/tfl placed` helps me most. It says which ID number your character has, what numbers it has seen on other players and in the channel list, and whether a test build on another rule set ever reached you and how. If you have characters on two rule sets, run it on each.

## For the author

The first real commit is 1.1.4 untouched (`18e3680`), then one commit per build. 1.1.6 untouched is `0b7232f`, merged in at build 27. This shows everything that differs from 1.1.6:

```
git diff 0b7232f HEAD -- . ':!tests' ':!README.md'
```

The version line is the original's on purpose. The build number is the `X-Build` line in the toc.

It sends what 1.1.6 sends, with two additions. `WHO`, `HERE`, `RASK` and `RACK1` end with one extra field, `!<world>,<build>,<channel>,<refused>`, where the world is one base-36 character for region and rule set (`1` is Americas PvP). 1.1.6 ignores a field it has no name for, and the `!` lets this build find it if you add fields of your own later. The other addition is one message type, `MOVE`, which a copy sends in a finder channel it is leaving because the channel has been locked. 1.1.6 has no handler for it.

The placing is `Placed.lua`, with one check in `MF:MergeRecord`, one in each bounty handler and one in `MF:XPStandings`. The region comes from `GetCurrentRegion()` and the rule set from the `PvPRuleset`, `RPRuleset` and `HardcoreRuleset` game rules (`World.lua`). I have seen it right on a PvP and a Normal character. Roleplay and Hardcore are read from the rule names.

The ID check is `UnitGUID` and the fourth value of `C_ChatInfo.GetChannelRosterInfo`, read where your member-list code already calls it. Only an equal number places anyone; a different one is counted and shown, in case one rule set has several.

Two things it takes on trust: that a character name is unique within a region, and that the open world, guild chat, say and yell don't mix rule sets. If a test build on another rule set is ever heard on one of those, that road stops counting and `/tfl clientdiag` says so.

Record books from this build carry 20 records in 80 that belong to other anglers, and a tally is whispered with each book. Both are in the formats 1.1.6 already reads.

## Tests

The tests run the real addon files against a fake game client. You need Node.

```
cd tests/lua-parser && npm ci && cd ../..
bash tests/run-all.sh
```

One of them feeds everything this build sends into an untouched copy of 1.1.6's own files and checks that it reads all of it.

They can't tell you whether two real players sync. In game I've seen two test builds find each other and start a sync, and the addon move off a locked channel to the next name. That was before build 29. Talking to the main addon, the placing, the spare channels and the move announcement have only run in these tests.
