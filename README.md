# LuxLens

**LuxLens** ist eine grafische Diagnose- und Reparatur-Anwendung für Windows-Server und -Clients.
Eine einzige EXE, kein Setup – Probleme finden, Reparaturen ausführen und den Rest einer KI zur
Analyse übergeben.

![Stil] Dark-Theme mit lila Akzenten – Teil der Lux-Familie (Luxbox, LuxPic).

## Funktionen

| Bereich | Inhalt |
|---|---|
| **Analyse** | Active Directory/DC, SAP Business One, RDP/RDS, SQL Server, Windows-Standard (Updates, Ereignisprotokolle, Netzwerk, Datenträger, Sicherheit, Dienste, geplante Tasks) |
| **Problemerkennung** | Automatische Bewertung CRITICAL → OK, mit Beweisen und fertigen Reparaturbefehlen je Problem |
| **Reparatur & Wartung** | SFC, DISM, chkdsk, Windows-Update-Reset, DNS/Winsock, Zeit/Domäne, SMB/RDP-Härtung |
| **Performance** | Energieplan, visuelle Effekte, Prozessorplanung, Dienste u. v. m. – mit automatischem **Backup/Wiederherstellung** vor jeder Änderung |
| **Ausgabe** | KI-fertiger Bericht + vollständige Rohdaten-Sammlung (`RawExports\`) |

## Nutzung

**Doppelklick auf `LuxLens.exe`** (fordert Administratorrechte an). Danach im Reiter „Analyse"
die Bereiche wählen und **„Analyse starten"** – Befunde laufen live ins Fenster.

## Logs an eine KI übergeben

So bekommst du jede verbliebene Fehlersuche in wenigen Schritten von einer KI gelöst:

1. **Analyse starten** in LuxLens (Reiter „Analyse").
2. Reiter **„Berichte & Rohdaten"** → **„KI-Log öffnen"**.
   Das ist die Datei `Reports\<RECHNER>_<DATUM>\LuxLens_KI-Log.md` (alternativ „Ordner öffnen"
   oder „ZIP erstellen" für den Versand inkl. Rohdaten).
3. Die Datei (oder das ZIP) bei einer KI anhängen – z. B. ChatGPT, Claude, Gemini, Copilot –
   und dazu diesen **Prompt** senden:

```text
Du bist erfahrener Windows-Server-Administrator (AD/DC, RDP/RDS, SQL Server, SAP Business One).
Im Anhang findest du den automatischen Analyse-Bericht eines Windows-Servers (LuxLens_KI-Log.md).

Arbeite wie folgt:
1. Liste ALLE CRITICAL/HIGH/MEDIUM-Probleme nach Dringlichkeit priorisiert auf.
2. Gib zu jedem Problem eine kurze Ursachen-Hypothese basierend auf den Beweisen im Bericht.
3. Erstelle einen konkreten Reparaturplan mit exakten PowerShell-Befehlen
   (Schritt für Schritt, sicher, reversibel).
4. Erkenne Zusammenhänge zwischen Befunden (z. B. Zeitabweichung → Kerberos-Fehler
   → RDP-Anmeldung schlägt fehl) und behandle Ursachen vor Symptomen.
5. Weise auf Informationen hin, die dir für die weitere Fehlersuche fehlen,
   und nenne genau den Befehl oder die Datei, die du dafür brauchst.
6. Antworte auf Deutsch als Tabelle: Priorität | Problem | Ursache | Maßnahme | Befehl.
```

> **Tipp:** Die ersten Schritte laufen ohne diesen Prompt – der Bericht enthält bereits einen
> Abschnitt „Anweisungen für die KI-Analyse". Der Prompt sorgt dafür, dass auch in Folgefragen
> (z. B. „Analysiere jetzt die Rohdaten aus RawExports") Stil und Tiefgang bleiben.

4. **Bei Bedarf nachlegen:** Weitere Dateien aus `RawExports\` (Ereignisprotokoll-Auszüge,
   `dcdiag`, `repadmin`, SQL-/SAP-Logs …) als Kontext anhängen. Die KI sagt dir im Schritt 5
   selbst, welche Daten sie noch braucht.

## Voraussetzungen

- Windows 10/11 oder Server 2016+ · PowerShell 5.1 (enthalten)
- **.NET Framework 4.8** (wird beim Start geprüft; auf aktuellen Windows-Versionen enthalten)
- Administratorrechte empfohlen (sonst werden Teile der Prüfungen übersprungen)
- Optional für Detailprüfungen: `sqlcmd`, RSAT-Module, `dcdiag`/`repadmin`

## Hinweise

- Die **Analyse ist nur lesend** – Reparaturen und Performance-Änderungen laufen ausschließlich
  über die entsprechenden Reiter und werden vorher bestätigt (Performance-Änderungen mit Backup).
- Analyse-Ergebnisse landen in `Reports\<RECHNER>_<DATUM>\` und sind **nicht** Teil des
  Repositories (sie enthalten maschinenspezifische Daten).

## Build aus Quellen (optional)

```powershell
powershell -ExecutionPolicy Bypass -File src\build_exe.ps1
```

Erzeugt `LuxLens.exe` als Einzeldatei (Manifest mit DPI/Admin eingebettet, ohne Config-Datei).
