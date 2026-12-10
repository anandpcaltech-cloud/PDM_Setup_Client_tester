# PDM Client Readiness Checker

Spec: docs/PDM_Checker_Spec.md (source of truth).

- Windows PowerShell 5.1, ASCII-only scripts, no external modules, no admin rights.
- Diagnose only: never change the system or anything in a vault view.
- Never ask for, capture or log a password.
- No PDM API or COM objects.
- Never report PASS without evidence; use UNKNOWN when unsure.
- config.json holds real server values: never commit it, and never copy its values into code, tests or docs.
- Never describe anything as tested unless you ran it.
