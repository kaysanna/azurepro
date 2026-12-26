# Azurepro

An Azur Promilia private server for the 1.1 beta client, with an English patch.

## What you need

- Windows 10 or 11, 64-bit
- [Git](https://git-scm.com/downloads/win)
- Zig **0.16.0**
- The **1.1 beta** client

## Install

```powershell
git clone https://github.com/kaysanna/azurepro
cd azurepro
```

If you don't have Zig, run this and open a new terminal afterwards:

```powershell
& ".\server\install zig.cmd"
```

## Launch

Run play and enter the path to client:

```powershell
.\build.cmd
.\play.cmd "D:\Games\AzurPromilia"
```

After the first time, `.\play.cmd` is enough.

## Update

```powershell
git pull
.\build.cmd
.\play.cmd
```

## Abyss

Press **F10** in game to open the Abyss.

## Chat commands

Type these in the in-game chat:

- `/enterdorm metsa` enters that character's dorm. Add `night` for the night version.
- `/leave` leaves the dorm or an Endgame stage.

## CTL commands

CTL edits your save. Changes show up in the game right away if it is running.

Use your uid and then run the commands if u want there is slop tool https://github.com/kaysanna/azurectl gui for editing ur chars. Command list below uses 2 as example uid.

Look up IDs:

```powershell
.\server\ctl.cmd catalog heroes
.\server\ctl.cmd catalog gear
.\server\ctl.cmd catalog pets
```

Characters:

```powershell
.\server\ctl.cmd 2 hero unlock 107002
.\server\ctl.cmd 2 hero max 107002
.\server\ctl.cmd 2 hero set 107002 level 60
.\server\ctl.cmd 2 hero inspect 107002
```

Gear. `create` prints the gear number to use in the other commands:

```powershell
.\server\ctl.cmd 2 gear list
.\server\ctl.cmd 2 gear create 1468111 15
.\server\ctl.cmd 2 gear equip 1 107002
```

Kibo. `list` shows the number of each one you own:

```powershell
.\server\ctl.cmd 2 pet list
.\server\ctl.cmd 2 pet inspect 500133
.\server\ctl.cmd 2 pet set 500133 bond 10
```

`.\server\ctl.cmd help` shows every command.
