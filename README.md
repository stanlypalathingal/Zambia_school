# Zambia School ERP System

Runs on one Windows computer in the school and needs no internet in daily use.

## Install or update the school computer

1. Copy `zambia_install.ps1` (the file made by `build_installer.ps1`) to the computer.
2. Open PowerShell in that folder and run:

```
powershell -ExecutionPolicy Bypass -File .\zambia_install.ps1
```

- **ERP already installed:** it backs up the database, replaces the program files and restarts the ERP.
  No internet is needed. Students, fees, photos, users and passwords are not touched. If the new
  version does not start, the old one is put back. Backups are in `C:\school_erp\update_backups`.
- **New computer:** type `NEW` when asked. Internet is needed once, for Node.js, PostgreSQL and the packages.

After the first update or installation, open `http://localhost:5173/admin` and choose the administrator
name and password.

## Addresses

- ERP: `http://localhost:5173` (from another computer in the school: `http://<ip-address>:5173`)
- Administrator page, the only place where a student can be deleted: `http://localhost:5173/admin`

Forgotten administrator password: delete `backend\admin_credentials.json` and open `/admin` again.

## Make a new version

Commit the changes, then run `build_installer.ps1`. The file for the school is `dist\zambia_install.ps1`.
