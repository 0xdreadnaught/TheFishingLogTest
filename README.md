# The Fishing Log (Test)

This is a test build of [The Fishing Log](https://www.curseforge.com/wow/addons/the-fishing-log) for WoW: Forever. It is not the main addon. If you just want to fish, install that one from CurseForge and ignore this.

I use The Fishing Log and wanted to try some changes to it. This is my working copy, put here so the author and anyone who feels like testing can read the code and pull updates. None of it is official and it can break.

From build 29 it talks to the main addon, on the same channel and in the same message formats, so you sync with everyone who runs The Fishing Log. Builds before that only talked to each other. It keeps its own saved data, so your real log isn't touched.

What it's trying to show is that realm leaderboards can be right for one region and rule set without everyone having to update first. The original can't tell a PvP angler's records from a Normal angler's. The one thing this build can tell about someone on the main addon is whether an angler who is sharing with you right now is where you are, and it finds that out with `/who`. So it only puts a record on your boards once it has heard from the angler who holds it and a `/who` from your character has found them. That makes the boards fill more slowly, and you'll see fewer names than the main addon shows.

## What's different from 1.1.6

Everything here is on top of 1.1.6. I started from 1.1.4 and merged the original's 1.1.5 and 1.1.6 in when they came out, so the Tacklebox, Fishing Permits and the rest of those releases are all here. It only changes how the addon talks to other players and what it does with what it hears. The pages look and work like the original's. Earlier builds had a character panel and some layout changes; I took those out in build 28. The build by build notes are in [CHANGES.txt](CHANGES.txt).

### It's a separate addon

- It installs as "The Fishing Log (Test)" in its own folder with its own saved data. The version is the original's, 1.1.6, with a build number next to it.
- It uses its own save macros ("TFL Test 1" to "TFL Test 4") and doesn't touch the original's.
- A chat message at login says it's the test build. It also tells you once if it hears from someone on a newer build than yours.

### Who counts on your boards

- The addon works out which region and rule set your character is on and says so at login.
- When the addon hears from an angler directly (a sync, a record, a hello, anything their copy sends you) it looks them up with `/who`. If `/who` finds that exact name from your character, they're placed on your region and rule set. I tried this by hand: `/who` found a player from a character on her rule set and didn't from a character on another.
- The game only lets an addon send a `/who` while you're pressing a key or a mouse button, and about one every five seconds. So the checks go out one at a time as you click on the world, press the cast key or type `/tfl placed`. You won't see them: the answers stay out of your chat window and the Who panel, and a `/who` you type yourself always goes first.
- If `/who` doesn't find someone, they stay unplaced and get looked up again if they're still talking to you half an hour later.
- A record goes on your boards when the angler who holds it has been placed. A record someone passes on for another angler waits until that angler is placed. Nothing is thrown away, and it shows up as soon as they are.
- Bounty scores and the XP list follow the same rule.
- When the addon asks anglers for a sync, half of the ones it asks each time are the anglers whose records are waiting. It sends no more whispers than the original does. Someone who doesn't answer three times is left alone until you log in again.
- Another copy of the test build also says which region and rule set it is on, and one that says it's on yours is placed without a `/who`. If one ever says it's somewhere else, it isn't placed, and `/tfl placed` counts it. That would mean messages can cross rule sets, which is what the `/who` check is there for, so I want to know.
- `/tfl placed` shows how many anglers are placed, how many are waiting for a `/who`, how the checks are going, and how many records are waiting. `/tfl placed recheck` moves records that were already on your boards into the waiting list until their holders are placed.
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

The original keeps one pile of other people's records for your whole account. If you copy that file, the test build files all of it under the region and rule set of the first character you log in. Type `/tfl placed recheck` afterwards to take everything off the boards until the addon has placed its holder. Or copy only the character files, which hold your own journal, bests and XP.

## If you're testing

At login the addon says which region and rule set it thinks you're on, for example "You are on Americas & Oceania, PvP". I've checked that on a PvP and a Normal character. Roleplay and Hardcore I haven't, so tell me if yours is wrong. If it says it couldn't tell, type `/tfl clientdiag` and send me the lines that start with "World".

Your boards will look emptier than the main addon's. That's the point of the test: `/tfl placed` tells you how many records are waiting for their holder to be placed. If you see a name on a board that you know is on another rule set, that's the bug I most want to hear about.

The `/tfl placed` line is the thing to send me. The part about `/who` says how many checks went out, how many were answered and what set them off. If it says none were answered, or that it couldn't find your own character, the check isn't working on your client and I need to know. Same if the end of the line ever says a test build on another world reached you.

## For the author

The first real commit is 1.1.4 untouched (`18e3680`), then one commit per build. 1.1.6 untouched is `0b7232f`, merged in at build 27. This shows everything that differs from 1.1.6:

```
git diff 0b7232f HEAD -- . ':!tests' ':!README.md'
```

The version line is the original's on purpose. The build number is the `X-Build` line in the toc.

It sends what 1.1.6 sends, with two additions. `WHO`, `HERE`, `RASK` and `RACK1` end with one extra field, `!<world>,<build>,<channel>,<refused>`, where the world is one base-36 character for region and rule set (`1` is Americas PvP). 1.1.6 ignores a field it has no name for, and the `!` lets this build find it if you add fields of your own later. The other addition is one message type, `MOVE`, which a copy sends in a finder channel it is leaving because the channel has been locked. 1.1.6 has no handler for it.

The placing is `Placed.lua`, with one line in the dispatcher, one check in `MF:MergeRecord`, one in each bounty handler and one in `MF:XPStandings`. `MF:AskKnownAnglers` gives two of its four asks to anglers whose records are waiting. The region comes from `GetCurrentRegion()` and the rule set from the `PvPRuleset`, `RPRuleset` and `HardcoreRuleset` game rules (`World.lua`). I have seen it right on a PvP and a Normal character. Roleplay and Hardcore are read from the rule names.

The `/who` is `C_FriendList.SendWho` with the answer read from `WHO_LIST_UPDATE`, sent from a hook on `WorldFrame`'s `OnMouseDown`, from `PostClick` on your cast buttons, and from the slash command. Nothing is sent from a timer. The first one each session is for the player's own character, to find out which way of writing a name gets an answer. It unregisters the Who panels from the event while its own answer is out and puts `SetWhoToUi` back afterwards. All of that is written from reading another addon that does the same on this client and tested against a stand-in, so the game is the only real test of it.

It takes two things on trust: that a character name is unique within a region, and that `/who` only lists your own rule set. The second I've seen once. I tried placing players by the number in their GUID and it isn't the rule set, so that's gone.

Record books from this build carry 20 records in 80 that belong to other anglers, and a tally is whispered with each book. Both are in the formats 1.1.6 already reads.

## Tests

The tests run the real addon files against a fake game client. You need Node.

```
cd tests/lua-parser && npm ci && cd ../..
bash tests/run-all.sh
```

One of them feeds everything this build sends into an untouched copy of 1.1.6's own files and checks that it reads all of it.

They can't tell you whether two real players sync. In game I've seen two test builds find each other and start a sync, and the addon move off a locked channel to the next name. That was before build 29. Talking to the main addon, the placing, the spare channels and the move announcement have only run in these tests.
