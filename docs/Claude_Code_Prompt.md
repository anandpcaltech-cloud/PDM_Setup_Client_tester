@docs/PDM_Checker_Spec.md

Build the PDM Client Readiness Checker described in `docs/PDM_Checker_Spec.md`. Read the whole spec first. It is the source of truth.

The users are students and lab members who are not networking experts. The tool runs on their own Windows PCs and on Windows 11 ARM inside Parallels on Macs, so reliability matters more than features or looks. A false PASS is the worst possible outcome: when the tool cannot tell, it must say UNKNOWN.

Hard rules:
- Windows PowerShell 5.1, ASCII-only script files, no external modules, no downloads, no admin rights.
- Diagnose only. Never change the registry, hosts file, firewall, services, credentials or anything inside a vault view.
- Never ask for, capture or log a password.
- Do not use the PDM API or COM objects. PDM Standard does not support them.
- Do not invent registry keys, file paths, error strings or PDM behavior. If the spec does not give one and you cannot verify it, report UNKNOWN and list it for me.

Work in this order, and run the tests after each step:
1. Show me a short plan and any contradictions or gaps in the spec. Wait for my answer.
2. Config loading and validation, the result model, report writing, and the launcher.
3. Stage 1, then Stage 2, then Stage 3, then Stage 4.
4. README.txt (one page, for users), docs/ADMIN.md, and build/Build-Zip.ps1 as described in spec section 2.

Commit after each step once its tests pass, with a short message. Do not push; I will do that.

First check which operating system you are running on and whether Windows PowerShell 5.1 is available. If it is not, tell me before writing code, and never describe anything as tested that you have not actually run.

When you finish, tell me: what you ran and the results, what is still untested, and the exact steps I should run on a real x64 PC and a real Parallels VM.
