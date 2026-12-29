# Koikatsu Card Finder & Transfer Tool

[日本語](README.md)

![Screenshot (sample cards)](screenshot_en.png)

## What it does

Give it one Koikatsu character card, and it lists the cards in your own collection
with the closest face outline, whole face, proportions or body shape.
You can then pick a card and create a new card that copies only the values you choose.
Your original cards are never overwritten.

## Download

[Download the latest ZIP from Releases](https://github.com/ravenbylethmika/KoikatsuCardFinder/releases/latest)

Python is included in that ZIP. "Code → Download ZIP" does not include Python.

## How to use

1. Extract the ZIP to a folder you can write to, such as the desktop.
2. Double-click start.cmd. A console window appears and your browser opens.
   The language follows Windows. To change it, use the button at the top right.
3. The game folder is detected automatically. If it is not found, enter the folder
   that contains Koikatu.exe.
4. Drop a card on A.
5. Choose "Face outline", "Whole face", "Proportions" or "Body shape" to list similar cards.
6. Click a card picture to use it as B (the card to copy from). You can also drop a card on B.
7. Tick the items to copy and press "Create card".
8. New cards are saved in `data\Created cards`. Press "Open output folder" to go there.
   Copy them to `UserData\chara\female` to use them in the game.
   (If you first started the tool in Japanese, the folder has a Japanese name.)

Close the console window to quit.
"Show in folder" opens File Explorer with that card selected.
After adding cards, press "Reload cards" or restart the tool.
The first start takes longer because it reads your cards and mods.

## What can be copied

- Face: outline, eyebrows & eyes, nose & mouth, ears, head size
- Chest: chest 1 (sliders), chest 2 (ABMX), nipples
- Upper body: torso & arms, fingers
- Lower body: lower body, hip base bone
- Overall: height, body overlay texture (OverTex1)

Part types (eyelashes, irises, etc.), hair and clothes are not copied.

## Requirements

- Windows 10 / 11 (64-bit). Tested on Windows 11 (Japanese) only.
- Koikatsu with a typical modded setup (HF Patch)
- ExtensibleSaveFormat, KKAPI, KKABMX and MaterialEditor
- Python is included. You do not need to install it.
- Koikatsu Sunshine and the Steam version (Koikatsu Party) are not supported.
  (Sunshine cards can be used as B, but not as A.)

## Notes

- Please back up important cards.
- For female character cards only. Outfit cards and scenes are not supported.
- The difference number only compares card values. It does not mean the cards look the same.
- "Face outline" and "Whole face" only compare cards that use the same head mod.
- If A and B use different head mods or body meshes, the result will not look the same as B.
- The new card keeps A's picture. Load it in the game to see the result.
- The page opens in your browser, but everything runs on your own PC.
  Your cards are never sent anywhere.

## Free software, no support

This tool is free. There is no individual support or warranty. Use it at your own risk.
This is not an official tool of Koikatsu, HF Patch or any plugin.
The licenses for the included Python and Pillow are in the licenses folder.

## Changes

Version 0.2.0
- Added English. You can switch between Japanese and English.
- Fixed: creating a card failed when "Body overlay texture" was selected and card A
  had no MaterialEditor data.

Version 0.1.0
- First release
