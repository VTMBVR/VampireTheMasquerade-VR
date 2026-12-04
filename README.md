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

NPC animation setup and Asylum interaction zones: [working notes](docs/npc_animations.md).

Jeanette dialogue, facial controls and the original Asylum source library:
[setup and build commands](docs/dialogue.md).

The `fight_box` map includes a Henchman enemy with bone-bound hitboxes, smooth
hit reactions, pursuit and interruptible melee attacks. Build it with
`python utils/build_fightbox.py --alyx-root "<Half-Life Alyx installation>"`.
The shared male animation prefab is `models/character/shared/prefabs/male/enemy.vmdl_prefab`;
its graph is `animgraphs/enemy.vanmgrph`. The target uses `prop_dynamic` for the
native damage callback. Local steering checks walls, ground and line of sight;
it is intended for the arena, rather than campaign navigation. Trigger `fightbox_reset`
through Hammer I/O (or `ent_fire fightbox_reset Trigger`) to reset health and position.
`EnemyAIDisable` and `EnemyAIEnable` are script functions for switching between
shooting-range and combat modes. VR weapons use the same native damage receiver.

To refresh the Sabbat Henchman and Shovelhead meshes and materials from Bloodlines,
add `--bloodlines-root "<Bloodlines installation>"` to the build command.
This preserves their graphs and hitboxes, restores native texture alpha and
two-sided surfaces, and bakes the original eye projection for the imported rigs.
Skin, hair, cloth and leather surfaces share the original color atlases but use
separate materials. The surface split preserves all geometry and skin weights.
The source textures keep their original resolution; this is not an HD texture pack.

