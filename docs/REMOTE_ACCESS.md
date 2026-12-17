# Using the attendance app from home (Tailscale)

Tailscale is a free private network between your own devices. Your laptop
can reach the factory PC as if it were in the same room. Nobody else can:
only devices signed in to **your** Tailscale account see it.

- No router settings, no port forwarding, no static IP.
- No domain or DNS changes: **the atait.solutions website is not touched.**
- Free for personal use (up to 100 devices).

```
 Laptop (home)                                    Factory PC
 MS Laboratories app  --- Tailscale (encrypted) --->  tailscale serve
 https://factory-pc.xxxx.ts.net                       -> 127.0.0.1:8080 server
```

Before starting, the server must already be installed on the factory PC
(see `FACTORY_SERVER.md`: INSTALL.cmd).

---

## Step 1: Create a Tailscale account (once, 2 minutes)

1. Go to <https://login.tailscale.com/start>.
2. Sign in with Google (for example **ataitsolutions09@gmail.com**).
   Use the same account on every device.

## Step 2: Factory PC

1. In the `factory-server` folder, double-click **SETUP_TAILSCALE.cmd** and
   click **Yes**.
2. If Tailscale is not installed, it installs it.
3. A browser opens: sign in with the account from Step 1 and click
   **Connect**.
4. If a link appears asking to **enable HTTPS** (or Serve), open it, click
   **Enable**, and go back to the window.
5. At the end a green box shows the address, for example
   `https://factory-pc.tail1234.ts.net`. **Write it down.**
6. Open <https://login.tailscale.com/admin/machines>, click **...** next to
   the factory PC and choose **Disable key expiry**. Without this, the
   factory PC disconnects after 180 days.

The script also sets Tailscale to run **unattended**: it keeps working after
a restart even if nobody logs in to Windows.

## Step 3: Laptop

1. Install Tailscale from <https://tailscale.com/download/windows>.
2. Click the Tailscale icon near the clock, choose **Log in**, and use the
   **same account**.
3. Open the MS Laboratories app: **Settings > Server connection > Connect to
   server**.
4. Server address: the address from Step 2 (`https://....ts.net`).
   Password: the admin password.
5. When asked **"Use the server's data?"**, click **Continue**.

The laptop now shows and changes the same data as the factory PC. Changes
appear on the other computer within a few seconds.

**Phone (optional):** install the Tailscale app, sign in with the same
account, and open the same `https://....ts.net` address in the browser to
use the web version of the app.

---

## Test checklist

- [ ] Website <https://atait.solutions> still opens (nothing was changed
      there, this is just to be sure).
- [ ] On the laptop, with Tailscale **on**, open `https://....ts.net/health`
      in a browser: it shows `"status":"ok"`.
- [ ] With Tailscale **off** on the laptop, the same address does not open.
      That's expected: only your devices can reach it.
- [ ] Add a test employee on the laptop; it appears on the factory PC
      within a few seconds. Delete it again.
- [ ] Restart the factory PC and **do not log in**. After 2 minutes the
      laptop app still works.

## Troubleshooting

| What you see | What to do |
| --- | --- |
| "Cannot reach the factory server" | Is Tailscale **connected** on the laptop (icon near the clock)? Is the factory PC switched on and connected to the internet? In <https://login.tailscale.com/admin/machines> the factory PC should show **Connected**. |
| "The attendance server on it is not answering (HTTP 502)" | Tailscale works, but the server is stopped. On the factory PC open `services.msc` and start **MS Laboratories attendance server**. See `logs\server.log`. |
| Factory PC shows **Expired** in the Machines list | Re-run SETUP_TAILSCALE.cmd, sign in again, then **Disable key expiry** (Step 2.6). |
| Works only while someone is logged in on the factory PC | Tailscale icon > Preferences > tick **Run unattended**. |
| "Wrong password" / "Too many wrong passwords" | Type the admin password again; after 5 wrong tries wait 5 minutes. |
| The address changed | It only changes if the PC is renamed in Tailscale. Run SETUP_TAILSCALE.cmd again to see the current one, then use Settings > Server connection > Sign in again on the laptop. |
| Stop sharing completely | On the factory PC, as Administrator: `tailscale serve --https=443 off` |
