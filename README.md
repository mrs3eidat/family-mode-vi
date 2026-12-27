# Family Mode for GTA VI

A calmer free roam for when kids or family are in the room: drive, fly, explore, no guns and no police.

It is one small script for VISE, the mod script runner. It holds **no game files** and changes none. You need your own copy of the game and a setup that already runs VISE.

> **New and not played yet.** The script passes 18 automatic tests against a stand-in for the game. Nobody has confirmed each switch in the real game so far. Please [open an issue](../../issues) and say what works and what doesn't.

## What it does

| Switch | What it tries to do |
|---|---|
| No weapons or fighting | Puts weapons away and blocks the shoot, aim, punch and rob buttons |
| No police | No wanted level, and police ignore you |
| Nobody gets hurt | You and the people near you can't be hurt, and fights with you are stopped |
| No blood | Cleans blood off people near you and turns blood pools off |
| No talking | Turns off speech and pain sounds for you and the people near you |
| No car radio | Turns off the radio in the car you're in |
| Hide story scenes | Covers the whole screen during missions and cutscenes |

There are also:

- **Blocked places.** Stand somewhere you don't want visited and pick *Block this place*. Walking or driving in moves you back out.
- **Hidden people.** Stand next to someone and pick *Hide people like the nearest one*. New people with that look shouldn't appear.
- **A cover key.** One press hides the whole screen.
- **A PIN** for the settings.

Every switch can be turned off on its own. Turning Family Mode off puts things back.

## What it can't do

**This does not make the game suitable for children.** The game is made for adults, and something will always slip through.

- Cutscene **sound** still plays while the picture is hidden.
- Songs from other cars and shops, billboards, clothes and signs are not filtered.
- People further away, and people who have just appeared, are not covered yet. It looks around twice a second.
- It doesn't stop a mission from being started. It only hides the picture.
- Another mod or cheat menu can undo any of this.
- The PIN is a simple child lock. Anyone who can open the files can remove it.

Stay in the room.

## Install

1. Copy [`scripts/family_mode.luau`](scripts/family_mode.luau) into VISE's `scripts` folder.
2. Start the game. Family Mode is **on** from the start.
3. Press **F8** and set a PIN.

To remove it, turn Family Mode off, then delete the file.

## Keys

| Key | What it does |
|---|---|
| F8 | Opens and closes the settings |
| Up, Down, Enter | Choose and change |
| F7 | Covers and uncovers the screen |
| Both sticks held in | The same as F7, on a pad |

If a key is taken by another mod, change `MENU_KEY` or `COVER_KEY` at the top of the script.

If a switch says **"not working here"**, your version of VISE couldn't make that call. The name of the call is in VISE's log.

**Forgot the PIN?** Close the game and delete `family_mode.json` from the `.data` folder inside `scripts`. That also clears your blocked places.

## Help out

- **Tell us what works.** Say which switch, which version of VISE, and what you saw.
- **Share places to block.** Each one you block is written to VISE's log as a line of coordinates. Post it with a short description, and it could become part of a ready-made list.

Never post game files, or links to them.

### Running the tests

```sh
sh tests/build.sh
luau build/all.luau
```

You need the [Luau](https://github.com/luau-lang/luau/releases) command-line tool. You don't need the game.

## License

[MIT](LICENSE). Credits are in [LICENSE-NOTES.md](LICENSE-NOTES.md).

This is a fan project. It is not made, approved or supported by Rockstar Games or Take-Two Interactive. Their names and trademarks belong to them.
