#!/usr/bin/env python3
"""Baut FS25_LivingRoads.zip.

scripts/LivingRoads.lua ist der einzige Eintrag in extraSourceFiles; alle weiteren
Lua-Dateien laedt sie selbst per source(). Sie muessen trotzdem in die ZIP.

Die ZIP wird NUR hier im Codex-Ordner erzeugt und nicht in den Mods-Ordner
kopiert - das macht der Nutzer bzw. der Server-Upload selbst.
"""
import os
import zipfile

NAME = "FS25_LivingRoads.zip"

DATEIEN = [
    "modDesc.xml",
    "icon_LivingRoads.dds",
    "scripts/LivingRoads.lua",
    "scripts/RoadNetwork.lua",
    "scripts/RoadVehicleProfile.lua",
    "scripts/ai/RoadObstacleScanner.lua",
    "scripts/ai/AITaskFollowRoad.lua",
    "scripts/ai/AIJobLivingRoads.lua",
    "scripts/events/LivingRoadsDriveEvent.lua",
]

os.chdir(os.path.dirname(os.path.abspath(__file__)))

fehlend = [f for f in DATEIEN if not os.path.exists(f)]
if fehlend:
    raise SystemExit("FEHLEND: " + ", ".join(fehlend))

if os.path.exists(NAME):
    os.remove(NAME)

with zipfile.ZipFile(NAME, "w", zipfile.ZIP_DEFLATED) as z:
    for f in DATEIEN:
        # arcname explizit mit Vorwaertsschraegstrichen: os.sep wuerde unter
        # Windows Backslashes schreiben, die das Spiel im ZIP nicht als Ordner
        # erkennt.
        z.write(f, arcname=f.replace(os.sep, "/"))

print(f"{NAME} gebaut: {os.path.getsize(NAME):,} Bytes, {len(DATEIEN)} Dateien")
