# PDM Client Readiness Checker: admin guide

For the PDM admin who builds and hands out the checker. The specification is
`docs/PDM_Checker_Spec.md`; this guide does not override it.

## 1. One-time setup in the vault

1. In the vault, create the folder `_ReadinessCheck` and the file
   `readiness-test.txt` inside it (any small text). Check it in.
2. Give every user who will run the checker permission to read the folder,
   get the file and check it out.
3. Make sure nobody leaves the file checked out: while someone else has it
   checked out, D2 reports UNKNOWN for everyone else.

The checker never changes this file. Users only Get Latest, Check Out and
Undo Check Out.

## 2. Fill in config.json

Copy `config.example.json` to `config.json` in the repository root and fill
in every value. `config.json` is in `.gitignore`: never commit it, and never
paste its values into code, tests or docs.

| Key | Meaning |
|---|---|
| serverIp | IPv4 address of the PDM server. Used for every test and in all user instructions |
| serverName | Server's computer name, as PDM stores it in `DbServer`. No backslash |
| sqlInstance | SQL Server instance name. The checker builds `serverName\sqlInstance` itself |
| vaultName | Vault name exactly as in View Setup |
| archivePort, sqlPort, sqlBrowserPort | Numbers, no quotes |
| attachAccount | Windows account on the server used by View Setup (`serverName\attachAccount`) |
| pdmMajorVersion | Major file version of the PDM client (33 = 2025) |
| solidworksYear | SOLIDWORKS year that matches the PDM client |
| pdmInstallDir, defaultViewPath | Paths with forward slashes, for example `C:/Program Files/...` |
| testFolder, testFile | Names from section 1, not paths |
| vpnName | Name shown to users |
| vpnAdapterPattern | Regular expression matched against the VPN adapter's name and description (see 3.2) |
| adminContact | Where users send reports. The build stops while it says `FILL IN` |

Rules: no value may contain a backslash, and no key may contain "password".
The checker validates the file at start-up and names any bad key.

## 3. Calibration before the first release

These items could not be verified by the developer. Do them on a working x64
client AND a working Parallels (ARM64) client, and note the results.

### 3.1 Read-only attribute (D2, D3)

In PowerShell, with `<view>` your view folder:

```
(Get-Item "<view>\_ReadinessCheck\readiness-test.txt").IsReadOnly
```

Run it after Get Latest, after Check Out, and after Undo Check Out.
Expected: `True`, `False`, `True`. If you get anything else, D2 and D3 can
never PASS (they fall back to asking the user, giving CONFIRMED). Tell the
developer.

Result so far: True, False, True on one Windows 11 ARM64 Parallels client
(PDM 2025 SP3). Not yet checked on x64.

### 3.2 No placeholder before Get Latest (D1)

On a client that has never fetched the test file, log in to the vault but do
NOT run Get Latest, then run:

```
Test-Path "<view>\_ReadinessCheck\readiness-test.txt"
```

Expected: `False`. If it is `True`, PDM creates placeholder files and D1 cannot
prove anything. Tell the developer.

### 3.3 VPN adapter pattern (N1)

With the VPN connected:

```
Get-NetAdapter | Format-Table Name, InterfaceDescription, Status
```

Confirm `vpnAdapterPattern` matches the VPN adapter's Name or
InterfaceDescription. On one Parallels ARM64 client the description was
"Cisco AnyConnect Virtual Miniport Adapter for Windows ARM64".

### 3.4 Registry locations (C6 to C10, A1, A2)

These were seen on one Windows 11 ARM64 Parallels client with PDM 2025 SP3
and SOLIDWORKS 2025 SP3. Run a quick check on an x64 client with a working
view and confirm C6 to C10 and A1 to A2 come out PASS.

### 3.5 Guided attach command (runas)

On a client without a view, run the full check, accept the guided attach,
and confirm that `runas /netonly` starts View Setup (the path contains
spaces). If View Setup asks for administrator rights, note it: users without
them will need help.

### 3.6 hosts-file workaround (N5)

If N5 fails or warns on a client, try the steps the report gives (one line
`<serverIp> <serverName>` in the hosts file, edited as administrator) and
confirm login then works. Until this is confirmed the report says it is
untested.

## 4. Build the user ZIP

```
powershell.exe -NoProfile -ExecutionPolicy Bypass -File build\Build-Zip.ps1
```

It stops if `config.json` is missing or invalid, still says `FILL IN`, or if
`serverIp`, `serverName` or `vaultName` still equal the example. The output
is `dist\PDM-Checker.zip` with one folder, `PDM-Checker/`, holding
`Run-PDM-Check.cmd`, `README.md`, `config.json` and `src/`. The ZIP contains
the server address and account name, so share it only with lab members.

## 5. Run the tests

```
powershell.exe -NoProfile -ExecutionPolicy Bypass -File tests\Run-Tests.ps1
```

No modules needed. Each test file runs in its own Windows PowerShell 5.1
process. Tests use fake documentation-range values, never `config.json`.
The launcher tests copy the checker to temporary folders whose names contain
spaces, parentheses and non-ASCII characters.

## 6. Manual test matrix

On a real x64 PC and on a Parallels ARM64 VM, each with:

| Case | Expected |
|---|---|
| VPN off (off campus) | N1 FAIL, N2/N3 FAIL with "connect the VPN inside Windows" |
| VPN on | N1 PASS, N2 to N6 PASS |
| No vault view | A1 FAIL, guided attach offered; after View Setup, A1 to A3 PASS |
| Working view | Full check READY (or READY with warnings) |
| Run from inside the unextracted ZIP | "Extract the whole folder first" |

## 7. When the server IP address changes

1. Update `serverIp` in `config.json` and rebuild the ZIP.
2. Tell users to fix any hosts-file line that has the old IP (N5 shows it).
3. Users whose view still has the old IP (A2 FAIL shows the old and new
   values) need their view removed and re-created with the guided attach.

## 8. Known limits

- The checker sees that the server fails, not why.
- A READY result does not prove permissions on other folders.
- The ARM64 setup is a workaround that SOLIDWORKS does not support.
- PDM product type (Standard or Professional) is not reported: no verified
  source exists.
- On one ARM64 client the server name was answered by LLMNR/NetBIOS rather
  than DNS, and the first lookup sometimes failed. N5 then reports WARN. A
  hosts-file line should make the lookup reliable, but this is untested
  (see 3.6).
