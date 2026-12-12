# FS25_AutoDrive_RefuelTarget

[English](#english) | [Deutsch](#deutsch)

---

## English

Add-on for **AutoDrive** (`FS25_AutoDrive`) for Farming Simulator 25.
When a vehicle needs fuel, AutoDrive always drives to the nearest fuel station (air-line distance), productions included. This add-on lets you choose the station.

### Usage

In the AutoDrive settings:

- **Vehicle settings > Refuel destination**: for the selected vehicle, for diesel, electricity and methane. *Same as default*, *Nearest fuel station* or a specific station.
- **Global settings > Refuel destination (default)**: for all vehicles without their own choice.
- **Refuel destination AdBlue** (vehicle and default): the same for AdBlue. These rows only exist while the Def Mod Pack (`FS25_DefModPack`) is loaded.

### Rules

- The list offers every AutoDrive destination that lies at a fuel station, fuel tank storage or farm tank.
- If the chosen destination has no fuel, the vehicle drives to the nearest fuel station.
- Productions (refinery, farm diesel production, AdBlue production) are never used, neither for the choice nor for the nearest-station fallback.
- If a vehicle needs both, fuel is served first and AdBlue on the next trip. Fuels of other mods are picked up from the vehicles' consumers. No other mod is required.
- Single player only. The choices are stored per savegame in `modSettings/FS25_AutoDrive_RefuelTarget/`. The mod can be removed at any time.

### How it works

Everything runs from `src/scripts/`:

- `RefuelTarget.lua` wraps `ADTriggerManager.getRefuelTriggers` (drops productions) and `ADTriggerManager.getClosestRefuelDestination` (returns the chosen marker). The second one is called by `ADTaskModule:RefuelIfNeeded` and by AutoDrive's Courseplay hook `onCpFuelEmpty`.
- `RefuelTargetGui.lua` adds the two rows to the AutoDrive settings pages. AutoDrive's settings screen only knows fixed lists, so the rows are cloned from an existing row and refilled each time the page opens. A native solution inside AutoDrive could store the choice differently.

Test: `lua5.1 refueltarget_smoke.lua` (stubs the engine and AutoDrive).

Status: alpha, built against AutoDrive 3.0.1.4.

---

## Deutsch

Zusatzmod für **AutoDrive** (`FS25_AutoDrive`) im Landwirtschafts-Simulator 25.
Braucht ein Fahrzeug Treibstoff, fährt AutoDrive immer die nächste Tankstelle an (Luftlinie), auch Produktionen. Dieser Mod lässt dich die Tankstelle wählen.

### Bedienung

In den AutoDrive-Einstellungen:

- **Fahrzeug-Einstellungen > Tankziel**: für das gewählte Fahrzeug, für Diesel, Strom und Methan. *Wie Standard*, *Nächste Tankstelle* oder eine bestimmte Tankstelle.
- **Globale Einstellungen > Tankziel (Standard)**: für alle Fahrzeuge ohne eigene Wahl.
- **Tankziel AdBlue** (Fahrzeug und Standard): dasselbe für AdBlue. Die Zeilen gibt es nur, solange das Def-AdBlue-Modpack (`FS25_DefModPack`) geladen ist.

### Regeln

- Zur Auswahl stehen alle AutoDrive-Ziele an einer Tankstelle, einem Tanklager oder einem Hoftank.
- Hat das gewählte Ziel keinen Treibstoff, fährt das Fahrzeug die nächste Tankstelle an.
- Produktionen (Raffinerie, Diesel-Hofproduktion, AdBlue-Produktion) werden nie angefahren, weder bei der Wahl noch beim Fallback.
- Braucht ein Fahrzeug beides, kommt erst der Kraftstoff, AdBlue bei der nächsten Fahrt. Kraftstoffe anderer Mods werden über die Verbraucher der Fahrzeuge erkannt. Es wird kein anderer Mod vorausgesetzt.
- Nur Einzelspieler. Die Wahl wird pro Spielstand in `modSettings/FS25_AutoDrive_RefuelTarget/` gespeichert. Der Mod kann jederzeit entfernt werden.

Status: Alpha, gebaut gegen AutoDrive 3.0.1.4.
