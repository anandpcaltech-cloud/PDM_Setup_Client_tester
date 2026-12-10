# PDM Client Readiness Checker: Specification

Date: 9 December 2026. Target: SOLIDWORKS PDM Standard 2025 clients.

## 1. Goal

A ZIP that a user extracts and runs on their own computer. It reports whether the PDM client is installed, connected and usable, and tells the user exactly what to do about anything that is not.

Supported computers:

- Windows 10 or 11, x64
- Windows 11 ARM64 in Parallels on an Apple Silicon Mac (runs inside the VM)

Reliability is the first priority, ahead of features and appearance.

### Out of scope

- Server-side checks. This is a client-only tool.
- Automating PDM login, Get Latest, Check Out or Check In. PDM Standard does not support the API. Do not use the PDM COM API, UI automation or direct SQL queries.
- Changing anything: registry, hosts file, firewall, services, credentials, installs.
- Handling passwords. The tool never asks for, reads, stores or logs one.
- Tailscale. All remote access is through the Caltech VPN.

## 2. Packaging

PowerShell scripts in a ZIP. No compiled executable, no installer, no downloaded modules, no internet access needed beyond reaching the PDM server.

Repository layout (`PDM_Client_Tester_Setup/`):

```
.gitignore, .gitattributes, CLAUDE.md
config.example.json    committed, placeholder values
config.json            real values, never committed
Run-PDM-Check.cmd      user double-clicks this
Run-Tests.cmd          admin: double-click to run the tests (not in the ZIP)
Build-Zip.cmd          admin: double-click to build the ZIP (not in the ZIP)
README.md              user instructions, one page
src/
  Start-Checks.ps1
  lib/*.ps1
tests/
build/Build-Zip.ps1
docs/                  this spec, the prompt, ADMIN.md
dist/                  build output, never committed
Reports/               created at run time, never committed
```

The user ZIP (`dist/PDM-Checker.zip`) holds one folder, `PDM-Checker/`, containing only `Run-PDM-Check.cmd`, `README.md`, `config.json` and `src/`. The build script stops if `config.json` is missing, invalid, still has "FILL IN", or if `serverIp`, `serverName` or `vaultName` still equals the example value. (Other values, such as ports and versions, may legitimately match the example.)

Reliability rules:

- Target Windows PowerShell 5.1, which is built into Windows. Do not require PowerShell 7.
- Save script files as ASCII only. PowerShell 5.1 misreads UTF-8 without a BOM.
- The launcher runs `powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0src\Start-Checks.ps1"` and keeps the window open at the end, including after a crash.
- Run as a normal user. Never require or request administrator rights.
- Work from paths containing spaces, parentheses or non-ASCII characters.
- Detect being run from inside the unextracted ZIP and say "Extract the whole folder first".
- Wrap every check in its own error handling. One check that crashes reports UNKNOWN with the error text, and the run continues.
- Give every network and process operation a timeout.
- Console text menu only. No graphical interface.

## 3. Configuration

`config.json` holds every site-specific value. Nothing site-specific is hard-coded in code or tests. The sample below is `config.example.json`; its values are placeholders. Real values go only in `config.json`, which Git ignores.

```json
{
  "serverIp": "192.0.2.10",
  "serverName": "PDMSERVER",
  "sqlInstance": "SWPDM",
  "vaultName": "Example_Vault",
  "archivePort": 3030,
  "sqlPort": 1433,
  "sqlBrowserPort": 1434,
  "attachAccount": "attachuser",
  "pdmMajorVersion": 33,
  "solidworksYear": 2025,
  "pdmInstallDir": "C:/Program Files/SOLIDWORKS Corp/SOLIDWORKS PDM",
  "defaultViewPath": "C:/Example_Vault",
  "testFolder": "_ReadinessCheck",
  "testFile": "readiness-test.txt",
  "vpnName": "Caltech VPN",
  "vpnAdapterPattern": "AnyConnect|Cisco Secure Client",
  "adminContact": "FILL IN"
}
```

- No value contains a backslash, so an admin cannot break the JSON by forgetting to double one. The code builds `server\instance` and `server\account` itself. Paths use forward slashes and are converted.
- Never add a password field. Reject a config that has a key containing "password".
- Validate on startup: file parses, all keys present, IP is a valid IPv4 address, ports are numbers. On error, name the key and stop.
- The IP is the address used for every test the tool makes, for View Setup instructions and for all user-facing text. The one exception is section 6.

## 4. Result model

| Status | Meaning |
|---|---|
| PASS | The tool observed evidence that it works |
| CONFIRMED | The user said it worked; the tool could not observe it |
| WARN | Works or may work, but something is off |
| FAIL | Observed to be broken |
| SKIP | Not run because an earlier check failed (say which) |
| UNKNOWN | The check could not determine an answer |
| INFO | Information only, or the check does not apply to this computer. Ignored by the verdict |

Never report PASS without evidence.

**Required checks:** C1, C4 to C8, N2 to N6, A1 to A3, A5, D1 to D3. C10 is required only when it finds SOLIDWORKS or cannot tell (any status other than INFO). C9, C11, C12 and N1 are not required: they can warn, and N1 can still FAIL. C2, C3, A4 and not-applicable checks are INFO.

Overall verdict:

- **READY**: all stages ran and every required check is PASS or CONFIRMED (warnings allowed).
- **NOT READY**: any FAIL, required or not.
- **INCOMPLETE**: anything required is SKIP, UNKNOWN or missing, or Stage 3 or 4 was not done.

Every WARN, FAIL and UNKNOWN shows: what was found, why it matters, numbered steps to fix it, who fixes it (**You** or **PDM admin**), and how to re-test. Use plain language. A user with no networking knowledge must be able to follow it.

## 5. Stage 1: computer readiness

| ID | Check | Method | Result rules |
|---|---|---|---|
| C1 | Windows version | `Win32_OperatingSystem` | 64-bit Windows 10 or 11 PASS; otherwise FAIL |
| C2 | Architecture | `Win32_Processor.Architecture` (9 = x64, 12 = ARM64). Do not use environment variables, which mislead under emulation | Information; adds the ARM note to the File Viewer instructions |
| C3 | Parallels | `Win32_ComputerSystem.Manufacturer` or `Model` contains "Parallels" | Information |
| C4 | PDM client installed | `ViewSetup.exe`, `FileViewer.exe`, `EdmInterface.dll` in `pdmInstallDir` | Any missing FAIL. Do not rely on Start menu or Installed apps: both are incomplete on ARM |
| C5 | PDM version | File version of `EdmInterface.dll` (33.3 = 2025 SP3) | Major differs from config FAIL. Different service pack within the same major PASS |
| C6 | .NET Framework | `HKLM\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full`, `Release` at least 378389 | Missing FAIL |
| C7 | ODBC Driver 17 | `HKLM\SOFTWARE\ODBC\ODBCINST.INI\ODBC Driver 17 for SQL Server`; read the DLL version | Missing or below 17.3 FAIL, even if Driver 18 is present |
| C8 | WebView2 | `pv` value under `...\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}` (HKLM WOW6432Node and HKCU) | Missing FAIL |
| C9 | Visual C++ 2015-2022, x64 and x86 | `HKLM\SOFTWARE\Microsoft\VisualStudio\14.0\VC\Runtimes` (include WOW6432Node) | Missing WARN |
| C10 | SOLIDWORKS year | For each `HKLM\SOFTWARE\SolidWorks\SOLIDWORKS <year>` key, the `Setup` subkey's `SolidWorks Folder` value must hold `SLDWORKS.exe` to count as installed; read its file version | Installed year equals config and `SLDWORKS.exe` major equals `pdmMajorVersion` PASS. Only other years installed FAIL (PDM Standard needs the same year). No year keys: INFO, not installed. Keys but no `SLDWORKS.exe`, or year and version disagree: UNKNOWN. Location verified on one Windows 11 ARM64 install only |
| C11 | PDM add-in in SOLIDWORKS | Ask the user to check Tools > Add-Ins | CONFIRMED or WARN. INFO (not applicable) if SOLIDWORKS is not installed |
| C12 | Free disk space on the view drive | Under 5 GB | WARN |

PDM product type (Standard vs Professional): report it only if a reliable source is found and verified on a real client. Otherwise ask the user, or leave it out. Do not guess a registry key.

## 6. Stage 2: network readiness

**Important.** A working client records:

```
DbServer  : <serverName>\<sqlInstance>   (by NAME)
ServerLoc : <serverIp>                   (by IP)
```

The tool tests by IP, but PDM itself reaches the database by name. So the name must resolve to the configured IP on every client, or vault login can fail while all the IP tests pass.

| ID | Check | Method | Result rules |
|---|---|---|---|
| N1 | Route to server | `Find-NetRoute -RemoteIPAddress <ip>`, then the adapter's name and description against `vpnAdapterPattern` | Through VPN PASS. Not through VPN but N2 and N3 pass WARN. Not through VPN and they fail FAIL |
| N2 | Archive Server TCP 3030 | `System.Net.Sockets.TcpClient` to the IP, 5 s timeout, 2 attempts | No connection FAIL |
| N3 | SQL Server TCP 1433 | Same | No connection FAIL |
| N4 | SQL Browser UDP 1434 | Send byte `0x04` plus the ASCII `sqlInstance` name plus a zero byte to the IP; 3 s timeout; 3 attempts. Skip the 3-byte reply header | Reply names the instance and `tcp;1433` PASS. Reply with another port FAIL. No reply FAIL. Empty, truncated or garbled reply, a reply for another instance, or no `tcp` entry: UNKNOWN |
| N5 | Server name resolution | `[System.Net.Dns]::GetHostAddresses(serverName)`; also read the hosts file | Up to 3 tries. Includes the configured IP on the first try PASS; only after a failed try WARN (unreliable lookup; seen on a real client using LLMNR/NetBIOS). No answer or a different IPv4 address FAIL. Only IPv6 addresses UNKNOWN. Report any hosts entry for the name |
| N6 | SQL port by name | TCP 1433 to `serverName` | FAIL if N3 passes and this does not |

Do not use ping as evidence: the VPN blocks it.

Likely causes to show:

- N2 and N3 both fail, no VPN: connect the Caltech VPN **inside Windows** (a VPN on macOS alone is not enough).
- N2 and N3 both fail, VPN on: server may be asleep or off, or its IP changed. PDM admin.
- Only one of N2 or N3 fails: that service or firewall rule on the server. PDM admin.
- N4 fails while N3 passes: SQL Browser stopped, or the server firewall drops your address. PDM admin.
- N5 fails: add the line `<serverIp> <serverName>` to `C:\Windows\System32\drivers\etc\hosts`, using Notepad run as administrator. If the line exists with an old IP, replace it. This workaround has not been tested on this server. It needs administrator rights on the user's own PC: say so, and say to ask whoever manages the PC if they do not have them.

## 7. Stage 3: authentication readiness

First explain the two logins in a few lines:

1. **Windows account on the server** (`<serverName>\<attachAccount>`): used once, when adding the server. Password from the admin. A Windows Hello PIN does not work.
2. **Your PDM user**: your own vault login. The admin must create it before you try.

Stop here if N2 to N6 have a FAIL, because login cannot succeed. Stages 3 and 4 are then SKIP.

Before showing any login instructions, record whether the Stage 4 test file already exists on disk (see D1).

| ID | Check | Method | Result rules |
|---|---|---|---|
| A1 | Vault view registered | `...\PDMWorks Enterprise\Databases\<vault>` under `HKLM\SOFTWARE\SolidWorks\Applications` (also WOW6432Node) is required. `HKCU\Software\SolidWorks\Applications\PDMWorks Enterprise\Vaults\<vault>` is reported as information only | No HKLM key: FAIL; run guided attach, then re-check |
| A2 | View points at the right server | Read from each HKLM `Databases\<vault>` key found (verified location on a real client): `ServerLoc` equals the IP, `ServerPort` the archive port, `DbServer` equals `serverName\sqlInstance` (case-insensitive), `DbName` equals the vault | `ServerLoc` is a name that resolves to the IP: WARN. Any other mismatch: FAIL with the old and expected values. A value absent: UNKNOWN |
| A3 | Local view folder exists | `defaultViewPath`; if absent, ask the user for the folder | Missing FAIL |
| A4 | Saved Windows credentials | `cmdkey /list`, entries for the IP or server name only | Information; a stale entry is a possible cause of attach failures |
| A5 | Vault login | Guided; proven by D1 | PASS only when D1 is PASS. If the test file already existed before login, A5 is at best CONFIRMED, never PASS |

### Guided attach

Show numbered steps, one screen at a time:

1. Offer to start View Setup: `runas /netonly /user:<serverName>\<attachAccount> "<pdmInstallDir>\ViewSetup.exe"`. The password is typed into the `runas` prompt, which the tool must not capture or redirect. Nothing appears while typing, and a wrong password only shows later in View Setup. Verify the quoting works with the space in the path.
2. In View Setup choose Add server and enter the **IP address**.
3. Select the vault, choose `C:\` as the location, finish.
4. Return to the checker and press Enter to re-run A1 to A3.

The guide shows `runas /netonly` fixing "Windows Archive Server could not access the registry". Use it as the default so users never hit that error.

View Setup may need administrator rights on the user's PC. Say so in the instructions. The exact `runas` command must be verified on a real client.

### Guided login

- All computers (x64 and ARM64): start `FileViewer.exe`, choose File > Open, browse to the view folder, sign in. File Viewer is used on x64 too, by decision of the project owner, so both paths are the same.
- ARM64 only: also say that Explorer has no PDM menus on ARM; that is expected, not a fault.

Then ask what happened, offering these choices with matching advice: logged in; wrong user name or password; "Could not log into the database"; "could not access the registry"; "Could not access the item in the database"; cannot find the archive server; other (record the typed message, and warn the user not to type passwords).

## 8. Stage 4: PDM functionality

The user performs each action. The tool watches the local file `<view>\<testFolder>\<testFile>`.

| ID | User action | Tool verifies |
|---|---|---|
| D1 | Get Latest Version on the test file | File absent before login (recorded at the start of Stage 3) and present afterwards (wait up to 60 s after the user presses Enter) = PASS, and A5 = PASS. If it already existed, ask: CONFIRMED or FAIL |
| D2 | Check Out the test file | Read-only attribute went from set to cleared = PASS |
| D3 | **Undo Check Out** | Read-only attribute set again = PASS |

- Give click-by-click instructions for PDM File Viewer, on x64 and ARM64 alike.
- D2 and D3 rest on an assumption: that PDM keeps checked-in files read-only and checked-out files writable. Verified on one Windows 11 ARM64 Parallels client (True, False, True); still unverified on x64. See section 10. If the attribute does not behave that way, ask the user whether "Checked Out By" shows their name and report CONFIRMED, never PASS.
- Always remind the user to undo the check-out, including if they quit early.
- If someone else has the test file checked out, say so and report UNKNOWN.
- Never create, edit, copy or delete anything inside the vault view.
- Optional, off by default, reached by its own menu item: guide a full edit and check-in, and a 50 to 100 MB transfer, as CONFIRMED items (not required).

## 9. Report

Write `Reports/PDM-Report-<computer>-<yyyyMMdd-HHmmss>.txt` and a matching `.json`. If the folder is not writable, use the Desktop. Save after each stage so a closed window does not lose results.

Include: tool version, time, computer name, Windows user, architecture, every check with status, evidence and advice, and the overall verdict. The top of the text report lists problems first, split into "You can fix" and "Send to PDM admin". No passwords, no `cmdkey` secrets, no full environment dump. End by telling the user to send the report to `adminContact`.

## 10. Admin setup and calibration (put in docs/ADMIN.md)

Before the first release:

1. In the vault, create `_ReadinessCheck/readiness-test.txt`, check it in, and give users permission to read and check it out.
2. Fill in `config.json`.
3. On a working x64 client and a working Parallels client, run the file below before and after Check Out and after Undo Check Out:
   `(Get-Item "<defaultViewPath>\_ReadinessCheck\readiness-test.txt").IsReadOnly`
   Expected: True, False, True. Also run `Test-Path` on that file on a client that has never fetched it, after login but before Get Latest. Expected: False. If it is True, PDM creates placeholders and D1 cannot prove anything.
4. With the VPN connected, run `Get-NetAdapter | Format-Table Name, InterfaceDescription, Status` and confirm `vpnAdapterPattern` matches.
5. When the server IP changes: update `config.json`, tell users to fix any hosts entry, and have them re-create views whose `ServerLoc` has the old IP.

## 11. Testing and acceptance

- Separate collecting facts from judging them, so every rule can be tested with fake input and no PDM installed.
- Tests must run without installing modules.
- Required cases: each check's PASS and FAIL; bad or missing config; ARM and x64 paths; UDP reply parsing, including empty and truncated replies; a check that throws; skip logic; verdict logic; paths with spaces.
- Manual matrix on real machines: x64 and Parallels ARM64, each with VPN off, VPN on, no vault view, working view, and an unextracted ZIP.

## 12. Known limits

- The tool cannot see why the server is failing, only that it is.
- A passing run does not prove permissions on other folders.
- The ARM64 setup is a workaround that SOLIDWORKS does not support.
- The server uses a DHCP address that can change.
- Items to verify on real hardware: section 10 step 3 on x64 (done on ARM64), section 10 step 4, the hosts workaround, the `runas` command, and the registry locations for C6 to C10 and A1 to A2 on x64. (C6 to C10 and A1 to A2 were seen on one Windows 11 ARM64 Parallels client with PDM 2025 SP3.)
