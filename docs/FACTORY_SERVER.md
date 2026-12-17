# Factory server: setup guide

The factory PC keeps all attendance data in one place. Every computer running
the MS Laboratories app (the factory PC itself, your laptop later) signs in to
it and sees the same employees, punches, leave and payroll.

```
 Factory PC (Windows 10)
 +------------------------------------------------+
 |  MS Laboratories app  --->  MSLabServer service |
 |  (fingerprint reader)       127.0.0.1:8080      |
 |                             C:\MSLaboratories\  |
 +------------------------------------------------+
```

Until you connect it, the app works as before: data stays on each computer.

---

## Step 1: Build the package (on your development PC)

Open PowerShell in the project folder and run:

```powershell
.\scripts\windows\build_server_package.ps1
```

This creates `dist\factory-server`. Copy that whole folder to the factory PC
(USB stick is fine). It contains no passwords.

## Step 2: Install the server (on the factory PC)

1. In the copied folder, double-click **INSTALL.cmd** and click **Yes** when
   Windows asks for administrator rights. A blue PowerShell window opens.
2. When asked, type a new **admin password** twice (at least 10 characters;
   nothing shows while typing). Write it down somewhere safe: every computer
   signs in with it.
3. Wait for the green line **"Server installed"**, then press Enter to close.

Do not double-click `ms_server.exe` for everyday use: that only runs the
server while its window stays open. INSTALL.cmd makes it a service that runs
in the background.

The server now starts by itself whenever the PC starts, and restarts itself
within 5 seconds if it ever crashes.

## Step 3: Move the factory app onto the server (on the factory PC)

1. **First, make a backup:** in the app open **Settings > Backup & restore > Back up now**.
2. In **Settings > Server connection** click **Connect to server**.
3. Server address: `http://127.0.0.1:8080`. Password: the admin password.
4. The app asks **"Copy this computer's data?"**: click **Copy data**.
5. The app restarts. **Server connection** now shows **Connected**.

The app's own local copy stays saved on the PC, unchanged. If you ever click
**Disconnect**, the app goes back to that copy.

To use the app from home on your laptop, follow `REMOTE_ACCESS.md`
(Tailscale). The laptop then chooses **Continue** to use the server's data.

---

## Everyday facts

| Question | Answer |
| --- | --- |
| Where is the data? | `C:\MSLaboratories\server\data\workspace.json` |
| Automatic backups? | One copy per day in `data\backups`, last 30 days kept. The app's own Backup button still works too. |
| Who signed in when? | `data\audit.log` (time, address, event). |
| Server errors? | `C:\MSLaboratories\server\logs\server.log` |
| Change the admin password | Run as Administrator: `cd C:\MSLaboratories\server` then `.\ms_server.exe set-password`, then `Restart-Service MSLabServer`. Every computer must sign in again. |
| Update the server | Build a new package (Step 1) and run `install_server.ps1` again. Data and password are kept. |
| Is it running? | Open `http://127.0.0.1:8080/health` in a browser on the factory PC: it shows `"status":"ok"`. |
| Two computers edit at once? | Changes to different records are combined automatically. If both change the **same** record, the second one gets "Someone else changed the same record". The latest data is loaded; make the change again. |

## If something goes wrong

- **App says "Cannot open the factory server"** on the factory PC: open
  `services.msc`, find **MS Laboratories attendance server**, click **Start**.
  If it stops again, read `logs\server.log`.
- **"Sign in to the factory server"** appears: the sign-in expired (30 days
  unused) or the password was changed. Type the admin password.
- **Need to work without the server right now:** on the sign-in screen click
  **Use data on this computer instead**.
