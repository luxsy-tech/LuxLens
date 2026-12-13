#Requires -Version 5.1
<#
.SYNOPSIS
    LuxLens - Windows Diagnose & Reparatur (grafische Anwendung)

.DESCRIPTION
    LuxLens analysiert Windows-Server und -Clients umfassend, findet Probleme
    automatisch und stellt Reparaturwerkzeuge (SFC, DISM, chkdsk u.v.m.) bereit.

    START OHNE PARAMETER = GRAFISCHE OBERFLAECHE (empfohlen, einfach LuxLens.cmd
    doppelklicken). Mit -Cli laeuft die Analyse ohne Oberflaeche (fuer Skripte/Planung).

    Pruefbereiche:
      - Active Directory / Domänencontroller (Replikation, FSMO, SYSVOL, DNS, NTDS)
      - SAP Business One (Dienste, Service Layer, License Server, B1i, Logs)
      - RDP / RDS (Einstellungen, Zertifikate, Sitzungen, Lizenzierung)
      - SQL Server (Instanzen, Datenbanken, Backups, Fehlerprotokolle)
      - Standard-Windows (Updates, Ereignisprotokolle, Netzwerk, Storage, Sicherheit)

    Ergebnis: automatische Bewertung aller Befunde, Reparaturvorschlaege, KI-fertiger
    Bericht (Markdown) und vollstaendige Rohdaten-Sammlung.

.PARAMETER Cli
    Analysiert ohne grafische Oberflaeche (Hintergrundmodus fuer Automation).

.PARAMETER Scope
    Welche Bereiche geprueft werden (Standard: All).
    Moeglich: All, System, EventLog, AD, RDP, SQL, SAP, Network, Storage, Security, Tasks

.PARAMETER EventDays
    Zeitraum in Tagen fuer die Ereignisprotokoll-Auswertung (Standard: 7)

.PARAMETER LogDays
    Zeitraum in Tagen fuer die SAP-Log-Suche (Standard: 7)

.PARAMETER Quick
    Schnellmodus: laufzeitintensive Pruefungen werden uebersprungen

.PARAMETER Zip
    Erstellt am Ende eine ZIP-Datei mit dem kompletten Bericht

.PARAMETER NoOpen
    Bericht am Ende nicht automatisch oeffnen (CLI-Modus)

.EXAMPLE
    .\LuxLens.ps1                      # Grafische Oberflaeche
    .\LuxLens.ps1 -Cli                 # Vollanalyse ohne GUI
    .\LuxLens.ps1 -Cli -Scope SQL,SAP -Zip -NoOpen
#>
[CmdletBinding()]
param(
    [switch]$Cli,

    [ValidateSet('All','System','EventLog','AD','ActiveDirectory','RDP','RDS','SQL','SAP','Network','Storage','Security','Tasks')]
    [string[]]$Scope = @('All'),

    [int]$EventDays = 7,
    [int]$LogDays = 7,
    [string]$OutputPath,

    [switch]$Quick,
    [switch]$Zip,
    [switch]$NoOpen,

    # Interne Parameter (Live-Datenuebergabe an die grafische Oberflaeche)
    [string]$LiveLogPath,
    [string]$LiveJsonlPath,
    [string]$ResultPath,
    [string]$ScopeCsv
)

$ErrorActionPreference = 'Continue'
