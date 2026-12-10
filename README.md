# PDM Client Readiness Checker

This tool checks whether your computer is ready to use the SOLIDWORKS PDM
vault, and tells you what to do about anything that is not ready.

It only looks. It changes nothing on your computer, and it never asks for,
sees or keeps a password.

## Before you start

- If you are off campus, connect the Caltech VPN **inside Windows**.
  On a Mac with Parallels, a VPN on macOS alone is not enough.
- Install the SOLIDWORKS PDM client your PDM admin gives you.
- For the full check, have ready: the password for the server's Windows
  account (from your PDM admin) and your own PDM user name and password.

## How to run it

1. Right-click `PDM-Checker.zip` and choose **Extract All...**.
   Do not run it from inside the ZIP.
2. Open the extracted `PDM-Checker` folder.
3. Double-click `Run-PDM-Check.cmd`. If Windows asks whether to run it,
   choose **Run**.
4. Choose **1** (full check). The checker tells you, one step at a time,
   what to do in PDM. Keep its window open until it says it has finished.
   Choose **2** for a quick check of your computer and network only.

## What the results mean

| Result | Meaning |
|---|---|
| PASS | The checker saw that it works. |
| CONFIRMED | You said it works; the checker could not see it itself. |
| WARN | Works, or may work, but something is not quite right. |
| FAIL | Broken. The report says how to fix it. |
| SKIP | Not run, because an earlier check failed. |
| UNKNOWN | The checker could not tell. |
| INFO | Information only. |

| Overall verdict | Meaning |
|---|---|
| READY | Everything needed works. |
| NOT READY | Something is broken. See the report. |
| INCOMPLETE | Some checks could not run or could not tell. |

## The report

The checker saves a report in the `Reports` folder next to
`Run-PDM-Check.cmd` (or on your Desktop if it cannot write there).
The top of the report lists problems you can fix yourself, then problems
for your PDM admin. Each has numbered steps.

Send both report files (`.txt` and `.json`) to the PDM admin contact named
at the end of the report.

## Good to know

- Never type a password into the checker's own questions. The only
  password prompt is the one from Windows `runas` during the guided View
  Setup, which goes straight to Windows.
- If you stop part-way after a Check Out, open PDM and choose
  **Undo Check Out** on the test file.
- Always start the checker by double-clicking `Run-PDM-Check.cmd`. Do not
  open the files in the `src` folder directly: Windows blocks them with a
  "not digitally signed" message.
