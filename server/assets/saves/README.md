# Starter save

`maxed.bin` is a complete save for the supported official JP client. It includes
24 characters at their supported maximum progression, 120 equipped gear pieces,
78 maxed Anima and all 218 formation-ready level-100/SSS Kibo. Chiyo starts active with her
Anima 10164. Chiyo and her Anima now resolve to official native rows. Her
saved Tuning remains at 0; the current official progression can be set with CTL. Kibo bond, aptitude, genes
and Star Soul retain the starter defaults.

To use it, run `.\save.cmd import .\assets\saves\maxed.bin` from the `server` folder
while the game and server are closed. An existing save is backed up first.

The normal launcher reads the save's account automatically. You can share or
copy the single `.bin` file; its account, player data and integrity checksum
are all contained inside it. No extra account files are required.

Incomplete development Kibo are excluded when their official placement vectors or
formation records are missing. Existing saves keep their owned records, while
unsupported active bindings and wheel/Arena slots are safely cleared on load.
