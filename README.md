# Glicko-2 Matchmaking

Cross-server ranked matchmaking for Roblox, rated with Glicko-2. Players queue from the HUD, get grouped with people close to their rating, and get teleported to a reserved server of the match place.

There's no actual match yet. This repo is about the matchmaking itself, so the match place is empty.

## How it works

- Every player has a Rating, RD and Volatility. New players start at 1500, 350 and 0.06.
- Queue entries live in a MemoryStore sorted map, so players on any server can be matched together.
- Only one server forms matches at a time (a short lock in MemoryStore), so nobody ends up in two matches.
- The match window starts tight and widens with RD, volatility and time spent waiting.
- Matching runs in three passes: same region first, any region after 60 seconds, then nearest rating with no window after 90 seconds.
- Teams are split in snake order, and a match is turned down if either side has more than a 70% chance to win.
- Writes ping the other servers through MessagingService so they read the queue right away. Polling slows down while the queue is empty.
- RD grows back for every week a player is away.

## Layout

| Folder | Synced to | What's in it |
| --- | --- | --- |
| `src/server` | ServerScriptService | Services (DataManager, MemoryManager with Queue and Matchmaker), Glicko2, ProfileStore |
| `src/shared` | ReplicatedStorage | Config, packets, client controllers, the RankedQueue UI, packages and the queue row template |
| `src/client` | StarterPlayerScripts | The client entry script |
| `src/starterGui` | StarterGui | The HUD |
| `review` | not synced | Every matchmaking script in one file with notes, for reading |

## Setup

Install the tools with [Rokit](https://github.com/rojo-rbx/rokit):

```bash
rokit install
```

The Rojo plugin in Studio has to be on 7.8 to match.

To sync into an existing place, open it in Studio, then run:

```bash
rojo serve
```

and connect from the Rojo plugin. To build a fresh place file instead:

```bash
rojo build -o Matchmaking.rbxlx
```

A few things the place needs:

- It has to be published to an experience, since ProfileStore and MemoryStore need one.
- For Studio testing, turn on **Enable Studio Access to API Services** in Game Settings > Security.
- `teleport_place_id` has to be a place inside the same experience, reserved servers don't work across experiences.

## Config

Everything is in `src/shared/Shared/MemoryConfig/RankedConfig.luau`.

- `Queue.timeouts`: how long a player can wait in total, and when the cross-region and nearest-rating passes open up.
- `Queue.window`: starting window size, how much RD and volatility widen it, how fast it grows while waiting, and its cap.
- `Queue.max_win_chance`: the most one side is allowed to be favoured.
- `Matchmaking.teleport_enabled`, `teleport_place_id`, `teleport_delay`: where matched players go and how long they see MATCH FOUND first.
- `Rating`: Glicko-2 starting values, tau, and the length of a rating period.

## Testing

**In Studio.** Queueing, the monitoring menu and cancelling all work in a normal playtest. Teleporting is always skipped in Studio. To get a match on your own, start a playtest, switch the command bar to the server and add a fake player:

```lua
game:GetService("MemoryStoreService"):GetSortedMap("Queue"):SetAsync("1", {
	Type = 1,
	Region = "NA",
	Rating = 1550,
	RD = 350,
	Volatility = 0.06,
	JoinTime = os.time(),
}, 120)
```

Use your own region, or wait 60 seconds for the cross-region pass.

**Live.** Publish the place, join with two accounts and queue 1v1 on both. Both should see MATCH FOUND and get teleported 10 seconds later.

## Credits

- [Packet](https://devforum.roblox.com/t/packet-networking-library/3573907) by Suphi Kaner
- [Signal](https://gist.github.com/stravant/b75a322e0919d60dde8a0316d1f09d2f) by stravant
- [Promise](https://github.com/evaera/roblox-lua-promise) by evaera
- [Janitor](https://github.com/howmanysmall/Janitor) by Validark and howmanysmall
- [ProfileStore](https://github.com/MadStudioRoblox/ProfileStore) by loleris (MAD STUDIO)

Their licenses are in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) and the `licenses` folder.
