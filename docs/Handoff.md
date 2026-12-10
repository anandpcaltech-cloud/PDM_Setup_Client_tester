# Handoff (updated 9 December 2026, Windows 11 ARM64 Parallels VM)

Task: `docs/Claude_Code_Prompt.md`. Spec: `docs/PDM_Checker_Spec.md`.

## State

All four steps are built and committed (not pushed). The user approved all
11 spec fixes; they are now written into the spec.

- Environment: Windows PowerShell 5.1.26100 (Desktop) on Windows 11 ARM64 in
  Parallels, with PDM client 2025 SP3 and SOLIDWORKS 2025 SP3 installed and
  a working vault view. Only the ARM64 path has been run. x64 is untested.
- Tests: `tests\Run-Tests.ps1`, 103 tests in 7 files, all passing on this VM.
- Real runs on this VM: Stage 1 and Stage 2 (quick check through the
  launcher), and A1 to A4. Stage 3 login (A5), guided attach (runas) and
  Stage 4 (D1 to D3) need a person at PDM and have NOT been run.
- Git identity is not configured on this VM; commits pass the earlier
  commits' name and email with `git -c`.

## Found on the real client

- Gap 5 settled: `HKLM\SOFTWARE\SolidWorks\SOLIDWORKS <year>\Setup`,
  value `SolidWorks Folder`, holds `SLDWORKS.exe`.
- Gap 6 settled: `ServerLoc`, `ServerPort` (DWORD), `DbServer`, `DbName`,
  `ShellRoot` are under HKLM `...\PDMWorks Enterprise\Databases\<vault>`
  (64-bit and WOW6432Node). HKCU `Vaults\<vault>` has no server values.
- C7: use the ODBC DLL's ProductVersion (17.10.5.1); FileVersion is 2017.x.
- The server name is answered by LLMNR/NetBIOS, not DNS, and the first
  lookup in a fresh process sometimes fails. N5 now tries 3 times and WARNs
  when only a retry works (spec updated).
- The `_ReadinessCheck` test file now exists in the vault (the user
  created it). Calibration 3.1 (read-only attribute) done on this ARM64 VM:
  True, False, True, so D2 and D3 can PASS here. Still unchecked on x64.
- Because the file was created on this VM, it is already on disk here, so
  D1 on this VM can only be CONFIRMED unless the local copy is removed.
- `config.json` still has `FILL IN` (adminContact), so the real build stops.

## Still to do

See the final report to the user for exact steps. In short: fill in
adminContact, do the ADMIN.md calibration (section 3) on x64 and ARM64,
run the manual matrix (section 6), verify the runas quoting, and run a full
check including login and Stage 4.
