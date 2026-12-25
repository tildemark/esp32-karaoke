# ESP32 Karaoke

A home karaoke system inspired by PiKaraoke. The ESP32 serves the web pages and holds the song queue. Phones pick songs, and a TV or laptop browser plays them from YouTube.

The ESP32 does not play or download video itself.

## Features

- Search YouTube for karaoke songs from your phone
- Shared queue (up to 30 songs) with skip and remove
- TV page that plays the queue automatically
- Wi-Fi setup from your phone, with no re-upload when the network changes

## What you need

- ESP32 dev board (tested with ESP32-D0WD-V3)
- USB data cable
- 2.4 GHz Wi-Fi with internet
- TV, or a laptop connected to a TV
- Google account (the API key is free)

## Files

| File | Purpose |
|---|---|
| `esp32_karaoke.ino` | Wi-Fi, web server and queue |
| `pages.h` | Phone page and TV page |

Keep both in a folder named `esp32_karaoke`.

## 1. Get a YouTube API key

1. Open <https://console.cloud.google.com> and create a project.
2. Search for **YouTube Data API v3** and click **Enable**.
3. Go to **APIs & Services > Credentials > Create credentials > API key**.
4. Under **API restrictions**, select only YouTube Data API v3. Leave application restrictions on **None**.

The default quota is 100 searches per day. It resets at midnight Pacific time.

## 2. Set up Arduino IDE

1. Install [Arduino IDE](https://www.arduino.cc/en/software).
2. In **Boards Manager**, install **esp32** by Espressif Systems.
3. In **Library Manager**, install **WiFiManager** by tzapu.

## 3. Upload

1. Open `esp32_karaoke.ino`.
2. Replace `YOUR_YOUTUBE_API_KEY` with your key.
3. Select **ESP32 Dev Module** and your COM port.
4. Click **Upload**. If it stays on `Connecting...`, hold **BOOT** until writing starts.

## 4. Connect to Wi-Fi

1. Power on the ESP32.
2. On your phone, join **Karaoke-Setup** (password `karaoke123`).
3. If no page pops up, open `http://192.168.4.1`.
4. Tap **Configure WiFi**, choose your network, enter its password and save.

To forget the saved network, press **EN**, wait about 2 seconds, then hold **BOOT** for a few seconds.

## 5. Sing

1. Find the IP address in Serial Monitor (115200 baud), or try `http://karaoke.local`.
2. On the TV or laptop, open `http://<IP>/tv` and click **Start karaoke**.
3. On your phone, on the same Wi-Fi, open `http://<IP>`, search and tap **Add**.

## Troubleshooting

| Problem | Fix |
|---|---|
| Upload fails: "No serial data received" | Hold **BOOT** while it connects, or change the cable |
| No setup hotspot | It has probably joined the saved network. Check Serial Monitor |
| Search failed | Check the API key and internet, or wait for the quota reset |
| Video does not start | Click the play button on the video |
| A song is skipped with an error | That video cannot be played on your page. Pick another version |
| `#line` error on the TV page | Keep the web pages in `pages.h`, not in the `.ino` |

## Security

- **Never commit your real API key.** Put the placeholder back before pushing.
- Anyone on the same Wi-Fi can read the key and control the queue. Use a trusted network and do not expose the ESP32 to the internet.
- Change the `Karaoke-Setup` password in the code if you like (at least 8 characters).

## SingQ Landing Page (`/web`)

The `web/` folder contains the static landing page, Privacy Policy, and Terms of Service for GitHub Pages (`https://singq.sanchez.ph`).

### Run locally

Using Python:
```powershell
cd web
python -m http.server 8000
```
Then open <http://localhost:8000> in your browser.

Or simply open `web/index.html` directly in your browser.

### Host on GitHub Pages

1. Point the `singq` DNS `CNAME` record for `sanchez.ph` to `tildemark.github.io` (`web/CNAME` is already set to `singq.sanchez.ph`).
2. In GitHub **Settings > Pages**, set **Custom domain** to `singq.sanchez.ph` and deploy the `web/` folder.
