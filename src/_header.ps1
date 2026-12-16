#Requires -Version 5.1
<#
.SYNOPSIS
    LuxLens - Windows Diagnostics & Repair (graphical application)

.DESCRIPTION
    LuxLens comprehensively analyzes Windows servers and clients, finds problems
    automatically and provides repair tools (SFC, DISM, chkdsk and more).

    START WITHOUT PARAMETERS = GRAPHICAL INTERFACE (recommended, just double-click
    LuxLens.cmd). With -Cli the analysis runs without interface (for scripts/scheduling).

    Check areas:
      - Active Directory / domain controller (replication, FSMO, SYSVOL, DNS, NTDS)
      - SAP Business One (services, Service Layer, License Server, B1i, logs)
      - RDP / RDS (Settingen, Zertifikate, Sitzungen, Lizenzierung)
      - SQL Server (instances, databases, backups, error logs)
      - Standard-Windows (Updates, Event Logs, Network, Storage, Security)

    Result: automatic rating of all findings, repair suggestions, AI-ready
    report (Markdown) and complete raw data collection.

.PARAMETER Cli
    Analyzes without graphical interface (background mode for automation).

.PARAMETER Scope
    Which areas are checked (default: All).
    Possible values: All, System, EventLog, AD, RDP, SQL, SAP, Network, Storage, Security, Tasks

.PARAMETER EventDays
    Time range in days for the event log evaluation (default: 7)

.PARAMETER LogDays
    Time range in days for the SAP log search (default: 7)

.PARAMETER Quick
    Quick mode: long-running checks are skipped

.PARAMETER Zip
    Creates a ZIP file with the complete report at the end

.PARAMETER NoOpen
    Do not open the report automatically at the end (CLI mode)

.EXAMPLE
    .\LuxLens.ps1                      # Graphical interface
    .\LuxLens.ps1 -Cli                 # Full analysis without GUI
    .\LuxLens.ps1 -Cli -Scope SQL,SAP -Zip -NoOpen
#>
[CmdletBinding()]
param(
    [switch]$Cli,

    [ValidateSet('All','System','EventLog','AD','ActiveDirectory','RDP','RDS','SQL','SAP','Network','Storage','Security','Tasks','Perf')]
    [string[]]$Scope = @('All'),

    [int]$EventDays = 7,
    [int]$LogDays = 7,
    [string]$OutputPath,

    [switch]$Quick,
    [switch]$Zip,
    [switch]$NoOpen,
    [switch]$Deep,
    [switch]$Anonymize,

    # Interne Parameter (Live-Datenuebergabe an die grafische Oberflaeche)
    [string]$LiveLogPath,
    [string]$LiveJsonlPath,
    [string]$ResultPath,
    [string]$ScopeCsv
)

$ErrorActionPreference = 'Continue'
