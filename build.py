#!/usr/bin/env python3
"""Baut FS25_LivingRoads.zip.

scripts/LivingRoads.lua ist der einzige Eintrag in extraSourceFiles; alle weiteren
Lua-Dateien laedt sie selbst per source(). Sie muessen trotzdem in die ZIP.

Die ZIP wird NUR hier im Codex-Ordner erzeugt und nicht in den Mods-Ordner
kopiert - das macht der Nutzer bzw. der Server-Upload selbst.
"""
import os
import subprocess
import sys
import xml.dom.minidom
import zipfile

NAME = "FS25_LivingRoads.zip"

DATEIEN = [
    "modDesc.xml",
    "icon_LivingRoads.dds",
    "scripts/LivingRoads.lua",
    "scripts/LivingRoadsCommands.lua",
    "scripts/RoadNetwork.lua",
    "scripts/network/RoadSplines.lua",
    "scripts/network/RoadClearance.lua",
    "scripts/network/RoadObstacles.lua",
    "scripts/network/RoadLanes.lua",
    "scripts/network/RoadJunctions.lua",
    "scripts/network/RoadDetour.lua",
    "scripts/network/RoadSweep.lua",
    "scripts/network/RoadSwing.lua",
    "scripts/network/RoadJunctionFit.lua",
    "scripts/network/RoadTurns.lua",
    "scripts/network/RoadTurnLines.lua",
    "scripts/network/RoadStart.lua",
    "scripts/network/RoadRouting.lua",
    "scripts/network/RoadWideLines.lua",
    "scripts/network/RoadPath.lua",
    "scripts/network/RoadMapJunctions.lua",
    "scripts/network/RoadNetworkDump.lua",
    "scripts/network/RoadBuild.lua",
    "scripts/network/RoadMapProfile.lua",
    "scripts/network/RoadTrafficLightFile.lua",
    "scripts/network/RoadTrafficLights.lua",
    "scripts/network/RoadCrossings.lua",
    "scripts/network/RoadTrafficLightProbe.lua",
    "scripts/vehicle/RoadVehicleChain.lua",
    "scripts/vehicle/RoadArticulation.lua",
    "scripts/RoadVehicleProfile.lua",
    "scripts/ai/RoadSide.lua",
    "scripts/ai/RoadObstacleScanner.lua",
    "scripts/ai/RoadYield.lua",
    "scripts/ai/RoadGameTraffic.lua",
    "scripts/ai/RoadJunctionLanes.lua",
    "scripts/ai/RoadJunctionYield.lua",
    "scripts/ai/RoadLights.lua",
    "scripts/ai/RoadLightStop.lua",
    "scripts/ai/RoadCrossingStop.lua",
    "scripts/ai/RoadBarrierStop.lua",
    "scripts/ai/RoadEncounter.lua",
    "scripts/ai/RoadEncounterView.lua",
    "scripts/ai/RoadEncounterGap.lua",
    "scripts/ai/RoadEncounterPlace.lua",
    "scripts/ai/RoadEncounterRetreat.lua",
    "scripts/ai/RoadEncounterColumn.lua",
    "scripts/ai/RoadEncounterTurn.lua",
    "scripts/ai/RoadEncounterAgreement.lua",
    "scripts/ai/RoadRecovery.lua",
    "scripts/ai/RoadDeadlock.lua",
    "scripts/ai/RoadCarPass.lua",
    "scripts/ai/RoadStandoff.lua",
    "scripts/ai/RoadBend.lua",
    "scripts/ai/RoadStartGap.lua",
    "scripts/ai/RoadSteering.lua",
    "scripts/ai/RoadDriver.lua",
    "scripts/ai/RoadDriverDebug.lua",
    "scripts/events/LivingRoadsDriveEvent.lua",
    "scripts/events/LivingRoadsAttachEvent.lua",
    "scripts/traffic/TrafficFiles.lua",
    "scripts/traffic/TrafficTiming.lua",
    "scripts/traffic/TrafficGuard.lua",
    "scripts/traffic/TrafficSettings.lua",
    "scripts/traffic/TrafficSettingsFiles.lua",
    "scripts/traffic/TrafficWaypoints.lua",
    "scripts/traffic/TrafficMapIcons.lua",
    "scripts/traffic/TrafficMapRigs.lua",
    "scripts/traffic/TrafficCharacters.lua",
    "scripts/gui/TrafficSettingsPage.lua",
    "scripts/gui/TrafficSettingsRows.lua",
    "scripts/gui/TrafficWaypointActions.lua",
    "gui/LivingRoadsSettingsPage.xml",
    "help/hilfe_ueberblick.dds",
    "help/hilfe_verkehr.dds",
    "help/hilfe_wegpunkte.dds",
    "help/hilfe_einstellungen.dds",
    "help/hilfe_tasten.dds",
    "help/hilfe_schritte.dds",
    "help/hilfe_probleme.dds",
    "help/hilfe_icons.dds",
    "help/hilfe_icons.xml",
    "scripts/traffic/TrafficDimensions.lua",
    "scripts/traffic/TrafficCatalog.lua",
    "scripts/traffic/TrafficFarm.lua",
    "scripts/traffic/TrafficEntryLock.lua",
    "scripts/traffic/TrafficCoupling.lua",
    "scripts/traffic/TrafficSpawnPlaces.lua",
    "scripts/traffic/TrafficSpawner.lua",
    "scripts/traffic/TrafficPool.lua",
    "scripts/traffic/TrafficParking.lua",
    "scripts/traffic/TrafficTargets.lua",
    "scripts/traffic/TrafficRegulars.lua",
    "scripts/traffic/TrafficMapAdvice.lua",
    "scripts/traffic/TrafficScheduler.lua",
    "scripts/traffic/TrafficInput.lua",
    "scripts/traffic/TrafficData.lua",
    "scripts/traffic/TrafficDataSync.lua",
    "scripts/traffic/TrafficConsole.lua",
    "scripts/events/LivingRoadsWaypointEvent.lua",
    "scripts/events/LivingRoadsSettingsEvent.lua",
]

os.chdir(os.path.dirname(os.path.abspath(__file__)))

fehlend = [f for f in DATEIEN if not os.path.exists(f)]
if fehlend:
    raise SystemExit("FEHLEND: " + ", ".join(fehlend))

# Pflicht-Check vor dem Packen: jede Lua-Datei durch den echten Lua-Compiler (lupa, load()),
# jede XML-Datei durch den XML-Parser. Bei einem Fehler wird nichts gepackt.
lua = [f for f in DATEIEN if f.endswith(".lua")]
# Das Pruefskript liegt eine Ebene ueber dem Quellordner und fehlt beim Release auf GitHub,
# dort wurde vor dem Push lokal geprueft.
pruefer = os.path.join("..", "_lua_compile.py")
if os.path.exists(pruefer):
    ergebnis = subprocess.run([sys.executable, "-I", pruefer] + lua)
    if ergebnis.returncode != 0:
        raise SystemExit("ABBRUCH: Lua-Compiler meldet Fehler, ZIP nicht gebaut")
else:
    print("Lua-Compiler-Pruefung uebersprungen, " + pruefer + " fehlt")
for f in DATEIEN:
    if f.endswith(".xml"):
        try:
            xml.dom.minidom.parse(f)
        except Exception as fehler:
            raise SystemExit(f"ABBRUCH: XML-Fehler in {f}: {fehler}")
        print(f"XML ok {f}")

if os.path.exists(NAME):
    os.remove(NAME)

with zipfile.ZipFile(NAME, "w", zipfile.ZIP_DEFLATED) as z:
    for f in DATEIEN:
        # arcname explizit mit Vorwaertsschraegstrichen: os.sep wuerde unter
        # Windows Backslashes schreiben, die das Spiel im ZIP nicht als Ordner
        # erkennt.
        z.write(f, arcname=f.replace(os.sep, "/"))

print(f"{NAME} gebaut: {os.path.getsize(NAME):,} Bytes, {len(DATEIEN)} Dateien")
