# fix-routine

Routine maintenance script for office Windows PCs, run from a flashdrive.

## What it does
| FIX | Change |
|---|---|
| 1 | Land-office web shortcuts (`ilands.dol.go.th`) open in Google Chrome |
| 2 | Chrome policy blocklist: Adobe Acrobat, McAfee WebAdvisor, HP Wolf Security extensions |
| 3 | Visual effects (custom, 4 kept on), animation off, Game Bar / Game DVR / Xbox services off, temp files older than 1 day removed |
| 4 | OneDrive startup off + startup inventory in log, High performance plan (or Power mode = Best performance), Windows tips / suggestions off |

All changes are backed up to `C:\ProgramData\fix_routine\backup\` and logged.

## Use
1. Copy `fix.exe` (and optionally `fix.ps1`, `fix.bat`) to a flashdrive folder.
2. Right-click `fix.exe` > **Run as administrator** (double-click is blocked on some PCs).
3. Logs are written to `logs\` next to `fix.exe`:
   `<PC>_<BIOS serial>.txt`, `_SUMMARY.txt`, `_PROBLEMS.txt`, `_LAUNCHER.txt`.

## Self-update
On every start `fix.exe` downloads the latest `fix.ps1` from this repo
(`_build/update_url.txt`) and saves it next to itself.
Offline / blocked: it uses that saved copy, then the copy embedded at build time.
The downloaded file must contain the `# FIX_ROUTINE_SCRIPT` marker and be ASCII-only.

**Anything pushed to `main` runs as administrator on every PC that starts `fix.exe`.**
Protect the GitHub account (2FA) and review changes before pushing.

## Edit / build
- Edit `fix.ps1` only (ASCII, PowerShell 5.1).
- Build: `powershell -ExecutionPolicy Bypass -File _build\build.ps1 -Out E:\fix_DOL`
  (uses `csc.exe` that ships with Windows; writes `fix.ps1`, `fix.bat`, `fix.exe`).
- Test one fix: in an **already elevated** cmd, `set FIX_ONLY=3` (and `set FIX_SKIP=4a`), then run.
