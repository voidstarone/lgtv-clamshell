# tv-clamshell

Keeps a MacBook awake with the lid closed while chosen HDMI displays are connected,
even on battery and without a keyboard or mouse. It can also switch an LG webOS TV
to the Mac's HDMI input when you plug it in.

## How it works

A small root daemon checks the connected displays every few seconds.

- **Chosen display connected:** turns off all sleep with `pmset -a disablesleep 1`.
- **Display unplugged:** restores normal sleep after two missed checks. If the lid is
  closed and no other external display is connected, the Mac sleeps right away.
- **Battery low:** restores normal sleep, and sleeps if the lid is closed.
- **TV plugged in:** sends one input-switch command over the network (optional).

> **Heat and battery:** while a chosen display is connected, the Mac does not sleep at
> all, even with the lid closed. Unplug HDMI and wait about 10 seconds before putting
> it in a bag.

## Requirements

- Apple silicon Mac. Developed on an M5 Max MacBook Pro; other models are untested.
- For input switching: `/usr/bin/python3` (Xcode Command Line Tools), and an LG webOS
  TV that is turned on and reachable over the network.

## Setup

1. Copy an example to `tv-clamshell.conf`:

       cp examples/single-tv.conf tv-clamshell.conf

2. Plug in the display, find its ID, and put it in `tv-clamshell.conf`:

       ./tv-clamshell.sh --list

3. For input switching, set `SWITCH_IP` and `SWITCH_INPUT`, then pair and accept the
   prompt on the TV:

       ./tv-clamshell.sh --pair

4. Install:

       sudo ./install.sh

Run `sudo ./install.sh` again after every settings change or new pairing.

## Settings

| Setting | Meaning |
|---|---|
| `DISPLAYS` | `(all)` for every HDMI display, or a list of display IDs |
| `SWITCH_DISPLAY` | ID of the display that triggers the input switch; `""` turns it off |
| `SWITCH_IP` | the TV's IP address or host name |
| `SWITCH_INPUT` | HDMI input the Mac is plugged into, such as `HDMI_1` |
| `MIN_BATTERY` | on battery at or below this percent, normal sleep returns |
| `INTERVAL` | seconds between checks |

Examples: [all HDMI displays](examples/all-hdmi.conf),
[one TV](examples/single-tv.conf),
[several displays](examples/multiple-displays.conf).

The settings file is run as a shell script by root once installed, so only use one you trust.

## Commands

    ./tv-clamshell.sh --list      connected external displays and their IDs
    ./tv-clamshell.sh --check     validate settings, show status
    ./tv-clamshell.sh --pair      pair with the TV
    ./tv-clamshell.sh --tv        show the TV's inputs and current app
    sudo ./install.sh             install, or apply changes
    sudo ./install.sh uninstall   remove, restore normal sleep

Log: `/var/log/tv-clamshell.log`

## Limitations

- Some displays have generic serial numbers, so two of the same model can share an ID.
- Only one TV can be switched, and it is not turned on from standby.
- Starting the Mac with the TV already plugged in does not switch the input.
- The daemon controls `disablesleep`, so it can overwrite manual changes to it.

## Private files

`tv.json` (TV pairing key) and `tv-clamshell.conf` are ignored by git.
