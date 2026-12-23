# Contributing

Thanks for helping. Issues and pull requests are welcome.

1. Build with `DEBUG=1 scripts/build.sh`, then open `build/Karb.app`.
2. Before a pull request run `scripts/test.sh` and `scripts/check-strings.sh`.
3. Wrap every visible text in `tr("…")` and add it to both files in `Resources/*.lproj`.
4. For a visual change, attach a picture. `build/Karb.app/Contents/MacOS/Karb --snapshot shots` renders every screen
   with sample data, so nothing of yours is in it.
5. Check small screens too: `--snapshot shots --screen 1470x179x32` draws a 13 inch MacBook (screen width, then the
   width and height of the camera housing, in points).

Please keep these rules:

- No accounts, tracking or paid features.
- A feature that needs a permission or the network stays off, or asks, until the user turns it on.
- Nothing may redraw all the time. Let Core Animation run animations, and stop timers nobody sees.
