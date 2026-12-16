# LuxLens

**LuxLens** is a graphical diagnosis and repair application for Windows servers and clients.
A single EXE, no setup – find problems automatically, run repairs, and hand everything else to
an AI for analysis.

Dark theme with purple accents – part of the Lux family (Luxbox, LuxPic).

## Features

| Area | Content |
|---|---|
| **Analysis** | Active Directory/DC, SAP Business One, RDP/RDS, SQL Server, Windows standard (updates, event logs, network, storage, security, services, scheduled tasks) |
| **Deep Scan** *(optional)* | Hardware health (WHEA/BIOS/TPM), NTLM/TLS hardening, system timeline, latency & packet loss, SMB/TCP statistics, disk latency & SSD wear, SQL wait types/indexes/tempdb, SAP log patterns & license messages, AD replication & hygiene, RDS profiles/printing, backup evidence |
| **Problem detection** | Automatic rating CRITICAL → OK, with evidence and ready-to-run repair commands per problem |
| **Repair & Maintenance** | SFC, DISM, chkdsk, Windows Update reset, DNS/Winsock, time/domain, SMB/RDP hardening |
| **Performance** | Live utilization monitor (CPU/RAM/disk/network), quick wins (SSD/TRIM, NTFS tweaks, unnecessary services/tasks, power fine-tuning, session tuning), power plan/visual effects/scheduling/pagefile/hibernation – all with automatic **backup/restore**, plus **one-click server profiles** (File Server, RDS Host, SQL Server, SAP Host, Domain Controller) |
| **Output** | AI-ready report plus complete raw data collection (`RawExports\`) |

## Usage

**Double-click `LuxLens.exe`** (requests administrator rights). In the **Analysis** tab choose
the areas and hit **„Start Analysis"** – findings stream live into the window. Optionally enable
**„Deep Scan (extended analyses)"** for the in-depth checks (takes longer but finds much more).

The **Performance** tab shows a live utilization monitor and optimizes the system: quick wins,
role-based setting profiles and fine-tuning – every change is backed up automatically and can
be restored with one click.

## Handing the logs to an AI

Get every remaining troubleshooting step solved by an AI in four steps:

1. Run an analysis in LuxLens (tab „Analysis").
2. Open tab **„Reports & Raw Data"** → **„Open AI Log"**.
   That is the file `Reports\<HOST>_<DATE>\LuxLens_AI-Log.md` (alternatively „Open Folder"
   or „Create ZIP" to include the raw data).
3. Attach the file (or the ZIP) to an AI – e.g. ChatGPT, Claude, Gemini, Copilot –
   and send this **prompt**:

```text
You are an experienced Windows server administrator (AD/domain controller, RDP/RDS,
SQL Server, SAP Business One). The attachment is an automatic analysis report of a
Windows server (LuxLens_AI-Log.md).

Data protection note: names and addresses are pseudonyms (HOST-01, USER-01,
DOMAIN-01, IP-01 ...). Treat them as placeholders for the real values - never try to
resolve them and never invent real-looking names in your answer.

Work as follows:
1. Start with the "Performance verdict" (category Performance) if present - it answers
   WHY the system feels slow for users. Treat it as the lead finding.
2. List ALL CRITICAL/HIGH/MEDIUM problems, prioritized by urgency. For user-facing
   slowness: performance findings first, then security and availability.
3. For each problem give a short root-cause hypothesis based on the evidence in the report.
4. Create a concrete repair plan with exact PowerShell commands
   (step by step, safe, reversible).
5. Identify connections between findings (e.g. time drift -> Kerberos errors -> RDP
   logon failure; disk latency -> slow logons and slow SQL) and address root causes
   before symptoms.
6. Use the Deep Scan findings (category DeepScan) and the measurement evidence as
   supporting depth; quote measured numbers when arguing.
7. Point out any information you still need for further troubleshooting,
   and name the exact command or file you would need for it.
8. Answer in English as a table: Priority | Problem | Cause | Action | Command.
```

> **Tip:** The first round works even without this prompt – the report already contains a
> section „Instructions for the AI Analysis". The prompt keeps style and depth consistent
> in follow-up questions (e.g. „now analyze the raw data from RawExports").

4. **Add more context if asked:** attach further files from `RawExports\` (event log excerpts,
   `dcdiag`, `repadmin`, SQL/SAP logs …). Step 5 of the prompt tells you exactly which data
   the AI still needs.

> **Data protection (GDPR):** With the option **„Anonymize data for the AI (GDPR)"** (enabled by
> default) the AI log and the ZIP package are pseudonymized before they leave the tool: host
> names, user names, domains, IP/MAC addresses, e-mail addresses and serial numbers become
> consistent pseudonyms (HOST-01, USER-01, DOMAIN-01, IP-01 …). Relationships between findings
> stay intact, but no real customer data is included. The local report (`LuxLens_Report.md`)
> remains complete for the administrator.

## Requirements

- Windows 10/11 or Server 2016+ · PowerShell 5.1 (included)
- **.NET Framework 4.8** (checked at startup; included in current Windows versions)
- Administrator rights recommended (otherwise parts of the checks are skipped)
- Optional for deep checks: `sqlcmd`, RSAT modules, `dcdiag`/`repadmin`

## Notes

- **Analysis is read-only** – repairs and performance changes only run via the corresponding
  tabs and are confirmed first (performance changes with a backup).
- Analysis results go to `Reports\<HOST>_<DATE>\` and are **not** part of the repository
  (they contain machine-specific data).

## Build from source (optional)

```powershell
powershell -ExecutionPolicy Bypass -File src\build_exe.ps1
```

Produces `LuxLens.exe` as a single file (DPI/admin manifest embedded, no config file).
