# Temperature and fans

[← User guide](../GUIDE.md) · **English** / [Türkçe](temperature-and-fans.tr.md)

<p>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="../images/guide-climate-en-dark.webp">
    <img src="../images/guide-climate-en-light.webp" alt="The Temperature and fans page with sample values: processor average, hottest core and graphics, the speed of two fans, the choice between System, Manual and Automatic, and the first rules." width="100%">
  </picture>
</p>

**Settings → Temperature & fans** shows the processor, graphics, drive, battery and other sensors with their highest values, and the speed of each fan. Watching needs no permission.

<p>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="../images/guide-fanmenu-en-dark.webp">
    <img src="../images/guide-fanmenu-en-light.webp" alt="The item in the menu bar with its open menu: two temperatures above the fan speed, below it the fan control, two fans and the temperatures by group." width="100%">
  </picture>
</p>

The most important values are also in the menu bar, in an item of their own: the hottest sensor and the processor average above the fan speed. A click opens a menu with the fan control, every fan and all temperatures by group. Choose what the item shows, or switch it off, under **Options**.

To change the fan speed, press **Install…** once. macOS allows this only to a program with administrator rights, so BStoeq installs a small helper and macOS asks for your password. Until then BStoeq only measures. After that you choose on the page or in the menu who runs the fans:

- **System** leaves the fans to macOS.
- **Manual** sets one speed for all fans or one for each.
- **Automatic** follows your rules and is selected from the start. It comes with eight rules, from 25% at a processor average of 45&nbsp;°C to 100% at 80&nbsp;°C. A rule can also watch a single sensor or the hottest core, and on a laptop power adapter and battery have separate rules. A ● in the menu bar shows that BStoeq is running the fans.

Under **Options** you can offer **Full speed** instead of Manual, and rules that go straight to full speed instead of graduated ones.

Percentages count from the lowest speed of a fan to its highest. While BStoeq runs the fans they therefore always turn, even where macOS would let them stand still. If they should rest more often, choose **System** or delete the rules with the lowest thresholds.

macOS stops reacting to heat while another program holds the fans. The helper therefore has rules of its own: it accepts only speeds the fans are made for, goes to full speed when the average of the processor or the graphics reaches 95&nbsp;°C, and gives the fans back to macOS when BStoeq quits or hangs and before the Mac sleeps. It takes orders only from the copy of BStoeq that installed it. After an update of the downloaded package, the page asks you to install the helper again. Use only one fan program at a time; if another one holds the fans, BStoeq says so and waits. If a program leaves behind only the setting that keeps macOS away from the fans, the helper undoes it after a minute, so that macOS reacts to heat again. BStoeq notices this while it measures the temperatures; with the settings it starts with, it does so all the time it is open.

The same page sends **alerts** on the screen and through your own mail account, writes a **CSV log**, and shows **diagnostics**: battery health, the last shutdown, sensors and fans that do not behave. Before you delete BStoeq, remove the helper under **Options → Remove…**.

Next page: [Permissions](permissions.md)
