# Handoff from the macOS session (9 December 2026)

Task: `docs/Claude_Code_Prompt.md`. Spec: `docs/PDM_Checker_Spec.md`.

## State

- Step 1 (plan and gaps) is done. No code has been written or tested.
- The macOS machine had no PowerShell, so work moved to the Windows 11 VM.
- First thing to do there: confirm Windows PowerShell 5.1, and note that this
  VM can only test the ARM64 path. x64 stays untested until run on a real PC.

## Plan

1. Config loading and validation, result model, report writing, launcher.
2. Stages 1 to 4, each split into collecting facts and judging facts.
3. README.txt, docs/ADMIN.md, build/Build-Zip.ps1.

Own small test runner (no modules). Commit after each step. Do not push.

## Spec gaps and proposed fixes

The user has not yet approved these in writing. Confirm before building.

1. D1 assumes an unfetched file does not exist on disk. If PDM creates a
   placeholder, D1 could falsely PASS. Fix: check existence before the login
   instructions appear; add "Test-Path is False before Get Latest" to the
   ADMIN.md calibration.
2. A5 is undefined when the test file already exists. Fix: CONFIRMED, never PASS.
3. The Stage 3 stop rule covers N2 to N5 but not N6. Fix: include N6.
4. N4 only covers a good reply, a wrong port and no reply. Fix: empty,
   truncated, garbled, wrong instance or no tcp entry give UNKNOWN.
5. C10 gives no registry key for SOLIDWORKS. Fix: UNKNOWN until verified on a
   real install. Until then no run can show READY.
6. A1/A2 do not say which key holds ServerLoc, ServerPort, DbServer, DbName,
   or whether both A1 keys must exist. Fix: require the HKLM Databases key and
   read values there, report HKCU as information, UNKNOWN if values are absent.
7. "Required check" is undefined. Fix: required are C1, C4-C8, N2-N6, A1-A3,
   A5, D1-D3. C10 counts only if it finds SOLIDWORKS or cannot tell. C9, C11,
   C12 and N1 can warn (N1 can still FAIL).
8. "Information" is not a status, and skipping C11 without SOLIDWORKS would
   force INCOMPLETE. Fix: add an INFO status for C2, C3, A4 and not-applicable
   checks, ignored by the verdict.
9. "Matches the example values" would reject real configs (ports, versions).
   Fix: reject only if serverIp, serverName or vaultName match the example.
10. Optional check-in and large-file tests have no on switch. Fix: a separate
    menu item.
11. View Setup and the hosts-file fix may need administrator rights on the
    user's PC. Fix: say so in the instructions; verify the runas command on a
    real client.

Also: `.DS_Store` is tracked in Git. Remove it and add it to `.gitignore`.

## Open question

Does the VM have the PDM client or SOLIDWORKS installed? If so, reading its
registry may settle gaps 5 and 6.
