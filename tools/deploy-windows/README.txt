Facteur deploy tools (Windows)
=============================
1. Unzip this file somewhere convenient, e.g. C:\Users\<you>\Facteur-deploy\
2. Drag a Facteur release zip (Facteur-0.29.xx-<sha>.zip) onto deploy-facteur.cmd
   ...or: deploy-facteur.cmd "C:\path\Facteur-0.29.xx-<sha>.zip"

It replaces the WHOLE C:\Program Files (x86)\Battle.net\World of Warcraft\_forever_\Interface\AddOns\Facteur
folder from that zip (all-or-nothing), MOVES the old folder to
%USERPROFILE%\Facteur-deploy-backups\Facteur-<old version>-<timestamp> (never deletes it),
verifies the installed toc + Core/Core.lua version and that the files mirror the zip,
then tells you to /reload in game. No SavedVariables/WTF is touched. No game automation.

If your Forever client lives elsewhere:
  powershell -NoProfile -ExecutionPolicy Bypass -File deploy-facteur.ps1 -Zip "C:\...\zip" -Addons "D:\...\_forever_\Interface\AddOns"
