# VampireTheMasquerade-VR
Porting legendary game of 2004 to 2020 virtual reality! 

This project is VR version of original Vampire the Masquerade Bloodlines(2004) at source 1 engine 
to HL:Alyx virtual reality at source 2 engine.

This project may have been real cause of a strong community of original game and high technical standards of Valve.

![Jeanet1](https://github.com/VTMBVR/VampireTheMasquerade-VR/blob/master/screenshot/Screenshot_53.png "Jeanet1")
![Jeanete2](https://github.com/VTMBVR/VampireTheMasquerade-VR/blob/master/screenshot/546560_screenshots_20200528180610_1.jpg "Jeanete2")

this repository is steam workshop mirror.

Currently there is one working Asylum map and s&andbox for tests



You may add your work for this repository throught pull requests


Source <3

Build all prepared content with one command from this checkout:

```powershell
python utils/rebuild.py --alyx-root "E:\SteamLibrary\steamapps\common\Half-Life Alyx"
```

Use your own Alyx installation path. The checkout must be mounted under its
`content/hlvr_addons` directory. The command builds Asylum voices, character
models/graphs, dialogue UI, the weapon arsenal and the playable maps listed in
`addoninfo.txt`, then copies the complete `scripts` directory into `game`.
It does not launch Alyx or SteamVR. Keep the game closed during compilation.
`--plan` previews coverage; `--no-maps` rebuilds only resources and scripts;
`--scripts-only` installs scripts without compiling. Map lighting defaults to
preview quality; use `--lighting full` for 2048-resolution lightmaps. Add
`--force` to bypass the incremental cache. `--compile-log` and
`--temp-directory` select the log and compiler scratch locations.
Per-machine compiler input lists are generated beside the log, outside the
repository by default.

NPC animation setup and Asylum interaction zones: [working notes](docs/npc_animations.md).

Jeanette dialogue, facial controls and the original Asylum source library:
[setup and build commands](docs/dialogue.md).

The `fight_box` map starts empty, with a world-space control panel on the left.
**Spawn** creates a Henchman target (up to four); **Clear** removes the targets.
**Combat** switches between stationary training and enemy pursuit/melee attacks.
In VR, point an empty hand at a button and press/release the trigger.
The panel uses the same raw trigger input as the dialogue UI.
Build it with
`python utils/build_fightbox.py --alyx-root "<Half-Life Alyx installation>"`.
This command builds the arena, its resources and the scripts directly from
the prepared sources. It also works without the local Asylum music file
(`sounds/music/asylum/isolated.wav`) required by the full project builder.
The shared male animation prefab is `models/character/shared/prefabs/male/enemy.vmdl_prefab`;
its graph is `animgraphs/enemy.vanmgrph`. The target uses `prop_dynamic` for the
native damage callback. Local steering checks walls, ground and line of sight;
it is intended for the arena, rather than campaign navigation. Trigger `fightbox_reset`
through Hammer I/O (or `ent_fire fightbox_reset Trigger`) to clear the arena.
`EnemyAIDisable` and `EnemyAIEnable` are script functions for switching between
shooting-range and combat modes. VR weapons use the same native damage receiver.

To refresh the Sabbat Henchman, Shovelhead and the weapon arsenal from Bloodlines,
add `--bloodlines-root "<Bloodlines installation>"` to the build command.
This preserves their graphs and hitboxes, restores native texture alpha and
two-sided surfaces, and bakes the original eye projection for the imported rigs.
Skin, hair, cloth and leather surfaces share the original color atlases but use
separate materials. The surface split preserves all geometry and skin weights.
The source textures keep their original resolution; this is not an HD texture pack.

The armory offers 23 physical weapons from the base game and six restored patch
items/variants, labelled **[PATCH]**. Use the arrows to select one, then **Get
Weapon** to place it on the table. Replacement refuses to remove a held weapon.
Original meshes, textures and sounds are imported by `utils/prepare_arsenal.py`;
`scripts/weapons/arsenal.json` records the source definitions and asset hashes.
Fists, discipline transformations, monster attacks and model-less cut entries
are not physical armory items.

Grip the handle and swing a melee weapon, or pull the trigger to fire a gun.
Guns use Alyx's Generic Pistol hand attachment and inventory selection: releasing
the pickup control keeps the equipped gun in the hand. Use the native weapon
selector to put it away. This is an inventory bridge; the armory's Lua ammunition,
damage and physical mechanisms remain authoritative, including automatic fire,
revolver cylinders, pump actions, crossbows and fuel tanks.
Swept surface points account for weapon thickness and wrist rotation. A cold
weapon must be held and exceed 90 units/second to deal damage, with a 0.45-second
per-victim cooldown. The torch also has a small heat volume at its burning head.
Bullets/pellets respect world obstruction; crossbow bolts travel with gravity.
The flamethrower uses a short cone, and an armed grenade explodes after 3.5 seconds.
This arena implementation damages training enemies, not the player.

The first katana uses the same carry settings as a replacement from the
panel. Breakable props receive native damage from direct hits and swept
contacts. Static scenery still blocks the trace. Overlapping contact samples
count as one impact per object during a swing.

**Surface effects.** The arena projects Alyx decals at the actual contact
points. A group of hits shares a few dust or spark effects to keep VR frame
cost down. Material and particle references resolve from the installed game.
Static scenery uses concrete by default. The workbench and desk have explicit
metal and wood regions in `fightbox.lua` because the compiler merges them
into the world. Update those regions if you move the props in Hammer.
Breakable items emit particles without leaving a floating mark. **Clear**
removes the decals, which otherwise follow the game's normal fade settings.

**Ammunition** refreshes only the bench supplies for the selected item.
Magazine packs contain complete magazines. Small items are issued individually.
The arena never unpacks an extra pile at the player's hand.

**Alyx inventory.** Each page holds four items. Keep the native wheel open
and use the empty off-hand trigger for the previous page or grip for the next.
The four labels and the highlight update while the selector stays open.
Release over an item to choose it, or in the centre to put it away.
Pages wrap through the original Alyx inventory.

**Alyx backpack.** The infinity symbol marks unlimited training draws in
`fight_box`. Reach behind the shoulder with the free hand and squeeze the
grip. Deposits still go through Alyx. The arena enables `sv_infinite_clips`
only during an eligible reach when the shared reserve is empty, then
restores the previous setting on withdrawal, hand exit or map change.
A compatible item approaching the equipped model switches to a physics prop
with the same contents. This keeps the hidden wheel item from taking it.

**Wrist pockets.** For item 29 the arena stores the state on its controller
and displays a small, inert model on the Alyx wrist holder. Picking it back
up creates a fresh entity. This avoids passing a scripted hierarchy to the
native pocket. Other wrist items keep the default Alyx behaviour.

Nearby handles and open loading ports show a small world-space guide. Mechanism
motion follows the tracked off hand relative to the receiver, including bolt
rotation. Held weapons ignore the player's hand/tool colliders while retaining
their collisions with the world and enemies.

The guide highlights the part selected by the free hand. A short drag can
be cancelled. The gold release prompt confirms that the tracked gesture has
reached the end of its travel. On revolvers the native reload and release
actions both toggle the same animation. Simultaneous bindings count once.

The Braddock and Lassiter models use separate animated controls. Both
start at rest after the counter reaches zero. Dragon's Breath has a hinged
animation with a moving interaction marker and two inventory units. The
Utica M37 retains its linear animation. The in-game checklist board shows
the wheel controls, the current page, backpack and holster hints.

- Pistols and automatics: pull out the magazine, insert a compatible magazine,
  then rack the slide if the chamber is empty. A chambered round survives a
  magazine change; loose rounds can refill a detached magazine.
- Revolvers: open the cylinder, use the ejector, insert individual rounds and
  close it. The pump shotgun and bolt rifles need manual cycling between shots.
- Crossbows: pull back the string, then insert a bolt. The flamethrower uses a
  removable fuel tank.
- Grenade: pull out the pin with the other hand. The 3.5-second fuse starts when
  the holding hand releases the lever. A removed pin can be reinserted before
  that release.

**Mode** changes the selected item's alternate mode. The AUG and both
scoped rifles display the magnified camera as the lens approaches the eye.
The AUG starts with the live image in its first mode. All three lenses reuse
one monitor. Each time the lens comes back into view, it gets a fresh camera
so that switching items cannot leave the previous frame on the display.
The player's overall FOV is unchanged.
**Grip** cycles **Natural**, **Tilt In** and **Tilt Out** for the selected weapon.
Melee weapons use palm grips fitted to their actual handle cross-sections and
the original Alyx finger trajectories. The fitted skin leaves native controller
tracking and hand physics intact. Thick original handles take a wider grasp.
The models before the katana in the selector and the Sheriff's sword use
the finger bends of each glove to orient all three grip presets.
The normal rebuild regenerates these mounts and poses, including the initial
training katana, from `scripts/weapons/hand_grip_calibration.json`.
The restored melee items (24–26) follow the tracked hand while held and
return to physics simulation when dropped. A second hand can steer the
Sheriff's sword. Hold a melee prop near the hip briefly before releasing
to store it. Squeeze an empty hand at the same hip to retrieve it.
The nearby help board shows the selected mechanism, next action and test checks.
Engine saves preserve chamber, magazine, mechanism and holster state.

All 29 items share the arena damage system; RPG skills and disciplines are not
implemented. Final controller comfort, physical part selection and hip reach
still need headset acceptance. Builds can optionally bake the arena's reflection
probe with `--bake-cubemaps`; this launches its own tools session and refuses to
interrupt an existing game.

