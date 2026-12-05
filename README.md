# Mirabella's Calendar

An event calendar addon for **World of Warcraft: Forever**. Plan raids, dungeons,
battlegrounds and anything else for your guild or a group of friends: one-time or
recurring events, sign-ups with roles, a bench, auto-invite, reminders and
in-game notifications. The interface is in English, with Polish available in the settings.

## Installation

1. In the Battle.net app select **World of Warcraft: Forever**, click the gear next to
   *Play* and choose **Show in Explorer** (Windows) or **Show in Finder** (macOS).
2. Open `Interface/AddOns` in that folder (create it if missing).
3. Copy the whole `MirabellasCalendar` folder there, so you end up with
   `Interface/AddOns/MirabellasCalendar/MirabellasCalendar_Forever.toc`.
4. Start the game and enable the addon in the AddOns list on the character screen.

Everyone who should see events needs the addon installed. Addons cannot talk to
players who don't have the addon.

## Quick start

| What | How |
|---|---|
| Open the calendar | `/mcal` or click the minimap button |
| New event | **New event** button, `/mcal new`, or right-click a day |
| Groups, codes, join requests | **Groups** button, `/mcal groups`, or Shift-click the minimap button |
| Join a group with a code | `/mcal join XXXX-XXXX-XXXX` |
| Settings (language, notifications) | **Options**, `/mcal config`, or right-click the minimap button |
| Force a sync | `/mcal sync` |

### Events
- Types: raid, dungeon, battleground, PvP, other. WoW: Forever raids and dungeons
  are preset with their size and default role limits (Upper Blackrock Spire is 10 players).
  The dungeon list is split into *Endgame* (level 50+) and *Leveling*.
  Choosing *PvP* presets a 10-player PvP event. *Custom* lets you fill in anything.
- Repeat: one-time, daily, weekly (pick weekdays, every N weeks), monthly
  (same day, or the same weekday, e.g. "2nd Thursday"). A series can end on a date,
  after N times, or never.
- Times are entered and stored in **realm (server) time**. The settings can switch
  the displayed times to your local time.
- A single date of a series can be cancelled without touching the rest.

### Sign-ups
- **Sign up** (with role Tank / Healer / DPS), **Maybe** or **Decline**, with an optional note.
- When a role or the whole raid is full, later sign-ups go to the **bench**.
  Order is first come, first served.
- The organizer or an officer can remove a player, or move a player from the bench to confirmed.
- **Invite signed-up players** invites all confirmed players and turns the party
  into a raid when needed.

### Alts (signing up another of your characters)
- In the settings (**Options**, section *My characters*), tick the characters you want
  to share as alts. A character appears there after you log in on it once with the addon.
- Each ticked character has to log in once more to confirm the link. The list shows
  *confirmed* or *waiting: log in on this character once*. A link counts only when both
  characters have confirmed it, so nobody can link a character from another account.
- Then the event window has a **Sign up as** choice: e.g. sign up your level 60 warrior
  while playing your mage. Characters below the dungeon's level are greyed out.
- One person keeps one spot: signing up another of your characters takes the previous
  one off that date.
- Reminders show on every linked character ("you signed up as ..., log in on that character").
- Accepted guests (and members of custom groups) can link alts too: an officer's addon
  adds the confirmed alt automatically. An officer can still remove it, and it won't be re-added.
- Your groups can see which characters are your alts. Only ticked characters are shared.

### Permissions
- Anyone in a group can create events.
- Only the creator and officers can edit, cancel or delete an event.
- **Guild officers:** by default the two highest ranks. The guild master can change this
  in *Groups* ("Officers: this rank and above").
- **Custom groups:** the creator is an officer and can make others officers.

### Groups and join codes
- **Your guild** is a group automatically.
- **Custom groups** (friends) can be created in *Groups*.
- Every group can have a **join code**. Someone with the code types
  `/mcal join CODE`, and an officer accepts or declines in *Groups*.
- People from outside the guild who are accepted become **permanent guests** of the
  guild group. They see guild events until an officer removes them.
- An officer can generate a new code at any time; the old one stops working.
- The **Members** tab (in *Groups*) shows everyone in the group, for every member to see:
  - **With the addon:** one line per person, with their linked alts joined by **+**,
    online status, or when they were last seen with the addon (within 30 days).
  - **Without the addon:** guild members who haven't been seen with the addon.
    Only guild members see this part (guests can't read the guild roster).
  - Who has the addon is shared between players, so someone who just logged in sees it too.

### Notifications (each can be switched on or off in the settings)
- Chat message with a clickable **[Open]** link
- Popup with quick buttons (Tank / Healer / DPS / Maybe / No)
- Minimap button with a counter of events waiting for your answer
- The minimap button pulses gold while there are new events you haven't looked at
  (stops when you open the calendar)
- The game's taskbar/Dock icon blinks on a new event when the game is in the background
- Sound
- Reminder N minutes before events you signed up for (default 15)

## How syncing works

There is no server. Every player's addon keeps a copy of their groups' events and
passes them on to others:

- A change (new event, edit, sign-up) is sent immediately to everyone in the group
  who is online. They see it within seconds.
- **The event creator does not need to be online.** When you log in, anyone online
  who has newer data sends it to you, and you send back what they're missing.
- A change spreads once its author and another member with the addon are online at
  the same time. In an active guild that happens almost immediately.
- A background sync every 5 minutes repairs anything that was missed.

Guild members sync over the guild channel. Guests and custom groups use whispers
between addon users plus a hidden chat channel per join code. This channel only
announces who is online and carries join requests. Event data is never sent over it.

### Limitations
- Only players with the addon installed can see and sign up for events.
- Trial and Veteran accounts cannot send addon messages (a game restriction). They
  can see events that others send them but cannot create events or sign up.
- In some situations (e.g. during boss encounters) the game blocks addon messages.
  Changes are queued and sent afterwards.
- Each custom group, or a guild with a join code, uses one of your chat channel slots
  (the channel is hidden from chat windows). The game limits how many channels you
  can be in at once.

## Development

```
luajit tests/run.lua       # unit tests: dates, recurrence, sign-ups, validation
luajit tests/sim/run.lua   # integration: several simulated clients load the real addon
                           # and exchange messages (guild, guests, offline creator,
                           # officers, custom groups, lockdown, lost messages, UI smoke test)
luajit tests/sim/forever.lua  # the same on a WoW: Forever-like world: no realms,
                              # "First Last" names, two characters sharing a first name
```

Static analysis: `luacheck MirabellasCalendar tests` (config in `.luacheckrc`).

Bundled libraries: Ace3 (`WoWUIDev/Ace3`) and LibDeflate (`SafeteeWoW/LibDeflate`).
Their licenses are in `MirabellasCalendar/Libs`.

## License

MIT © 2026 majkusi. See [LICENSE](LICENSE). Bundled libraries keep their own licenses (see above).
