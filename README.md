# FS25_AutoDrive_RefuelTarget

[English](#english) | [Deutsch](#deutsch)

---

## English

Add-on for **AutoDrive** (`FS25_AutoDrive`) for Farming Simulator 25.
When a vehicle needs fuel, AutoDrive always drives to the nearest fuel station (air-line distance), productions included. This add-on lets you choose the station.

### Usage

![Vehicle settings with the two new rows](docs/settings.png)

In the AutoDrive settings:

- **Vehicle settings > Refuel destination**: for the selected vehicle, for diesel, electricity and methane. *Same as all vehicles*, *Nearest fuel station* or a specific station.
- **Global settings > Refuel destination (all vehicles)**: for all vehicles without their own choice.
- **Refuel destination AdBlue** (vehicle and all vehicles): the same for AdBlue. These rows only exist while the Def Mod Pack (`FS25_DefModPack`) is loaded.
- **Save as default** (AutoDrive button) also makes the refuel destination of the selected vehicle the one for all vehicles.

### Rules

- The list offers every AutoDrive destination that lies at a gas station, pump or charging point, or at a fuel tank of your own farm. Tanks of other farms, productions (refinery, farm diesel production, AdBlue production), transfer points for trains and shops for many liquids are never offered or used.
- The vehicle rows only list stations that give a fuel this vehicle takes (diesel, electricity, methane). A vehicle without an AdBlue tank gets no AdBlue row. The default rows list all stations.
- If the chosen destination has no fuel, the vehicle drives to the nearest fuel station.
- If a vehicle needs both, fuel is served first and AdBlue on the next trip. Fuels of other mods are picked up from the vehicles' consumers. No other mod is required.
- Single player only. The choices are stored per savegame in `modSettings/FS25_AutoDrive_RefuelTarget/`. The mod can be removed at any time.

### How it works

Everything runs from `src/scripts/`:

- `RefuelTarget.lua` wraps `ADTriggerManager.getRefuelTriggers` (keeps only real refuel stations: gas stations, charging points, own tanks) and `ADTriggerManager.getClosestRefuelDestination` (returns the chosen marker). The second one is called by `ADTaskModule:RefuelIfNeeded`, by the "refuel vehicle" shortcut (`ADInputManager:input_refuelVehicle`) and by AutoDrive's Courseplay hook `onCpFuelEmpty`. The choices are stored by marker name, because marker IDs change when markers are deleted.
- `RefuelTargetGui.lua` adds the rows to the AutoDrive settings pages. AutoDrive's settings screen only knows fixed lists, so the rows are cloned from an existing row and refilled each time the page opens. A native solution inside AutoDrive could store the choice differently.

Test: `lua5.1 refueltarget_smoke.lua` (stubs the engine and AutoDrive).

Status: alpha, built against AutoDrive 3.0.1.4.

---

## Deutsch

Zusatzmod für **AutoDrive** (`FS25_AutoDrive`) im Landwirtschafts-Simulator 25.
Braucht ein Fahrzeug Treibstoff, fährt AutoDrive immer die nächste Tankstelle an (Luftlinie), auch Produktionen. Dieser Mod lässt dich die Tankstelle wählen.

### Bedienung

In den AutoDrive-Einstellungen:

- **Fahrzeug-Einstellungen > Tankziel**: für das gewählte Fahrzeug, für Diesel, Strom und Methan. *Wie alle Fahrzeuge*, *Nächste Tankstelle* oder eine bestimmte Tankstelle.
- **Globale Einstellungen > Tankziel (alle Fahrzeuge)**: für alle Fahrzeuge ohne eigene Wahl.
- **Tankziel AdBlue** (Fahrzeug und alle Fahrzeuge): dasselbe für AdBlue. Die Zeilen gibt es nur, solange das Def-AdBlue-Modpack (`FS25_DefModPack`) geladen ist.
- **Als Standard speichern** (AutoDrive-Knopf) übernimmt das Tankziel des gewählten Fahrzeugs auch für alle Fahrzeuge.

### Regeln

- Zur Auswahl stehen alle AutoDrive-Ziele an einer Tankstelle, Zapfsäule oder Ladesäule sowie an einem Treibstofftank des eigenen Hofes. Tanks anderer Höfe, Produktionen (Raffinerie, Diesel-Hofproduktion, AdBlue-Produktion), Umladepunkte für Züge und Läden für viele Flüssigkeiten werden nie angeboten oder angefahren.
- Die Fahrzeug-Zeilen listen nur Stationen, die einen Kraftstoff abgeben, den dieses Fahrzeug verbraucht (Diesel, Strom, Methan). Ein Fahrzeug ohne AdBlue-Tank hat keine AdBlue-Zeile. Die Standard-Zeilen listen alle Stationen.
- Hat das gewählte Ziel keinen Treibstoff, fährt das Fahrzeug die nächste Tankstelle an.
- Braucht ein Fahrzeug beides, kommt erst der Kraftstoff, AdBlue bei der nächsten Fahrt. Kraftstoffe anderer Mods werden über die Verbraucher der Fahrzeuge erkannt. Es wird kein anderer Mod vorausgesetzt.
- Nur Einzelspieler. Die Wahl wird pro Spielstand in `modSettings/FS25_AutoDrive_RefuelTarget/` gespeichert. Der Mod kann jederzeit entfernt werden.

Status: Alpha, gebaut gegen AutoDrive 3.0.1.4.

License: MIT License with AI Restriction, see [LICENSE.md](LICENSE.md) / Lizenz: MIT-Lizenz mit KI-Einschränkung, siehe [LICENSE.md](LICENSE.md).
