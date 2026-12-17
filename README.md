# Zambia School ERP System

Runs on one Windows computer in the school. Daily use needs no internet; only a new installation
and an update do.

## Commands

Open PowerShell in the project folder (`C:\school_erp\newzambia`). The commands are the same as for
the feedback portal. Once per PowerShell window:

```
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass
```

| Command | What it does |
|---|---|
| `.\deploy-windows.ps1 start` | start the ERP |
| `.\deploy-windows.ps1 stop` / `restart` | stop / restart it |
| `.\deploy-windows.ps1 status` | is it running, and which version |
| `.\deploy-windows.ps1 logs` | watch the logs |
| `.\deploy-windows.ps1 update` | make the computer the same as `main` on GitHub |
| `.\deploy-windows.ps1 migrate` | apply database structure changes only |
| `.\deploy-windows.ps1` | install on a new computer |

`update` first backs up the database and the old program to `C:\school_erp\update_backups`. Students,
fees, photos, users and passwords are not touched. Program files that were changed by hand on the
computer are replaced (copies stay in the backup). If the new version does not start, the old one is
put back. When everything is up to date and the ERP is running, the window closes by itself; after an
error it stays open.

The repository is private, so the computer must be signed in to a GitHub account that can open it.
Git opens a sign-in window the first time.

## New computer

Copy only `deploy-windows.ps1` to it and run it. It installs Git, Node.js, PostgreSQL and the packages,
gets the program from GitHub and starts the ERP at every Windows login.

## Addresses

- ERP: `http://localhost:5173` (from another computer in the school: `http://<ip-address>:5173`)
- Administrator page, the only place where a student can be deleted: `http://localhost:5173/admin`

Forgotten administrator password: delete `backend\admin_credentials.json` and open `/admin` again.
