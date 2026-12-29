# APOGEE 0.5.0

APOGEE is a model rocket designer and flight simulator for Windows x64. Build a rocket from parts or open an existing design, then see what happens when you change the motor, the wind, or the shape of a fin. OpenRocket 24.12 runs the simulations locally.

One perk of a simulated launch is that you always get your rocket back.

![APOGEE in Studio dark with the nose cone selected on a 3D model](docs/studio-design.png)

**Windows x64 preview** · [Build from source](#build-on-windows) · [User guide](docs/guide.md) · [Known limits](docs/compatibility.md) · [Report a bug](https://github.com/liszenx/APOGEE/issues)

## What you can do

| Task | Tools in APOGEE |
| --- | --- |
| Design a rocket | Start with a body tube, add fins and recovery hardware, then check the fit in side, rear and 3D views. Edit dimensions, materials and finishes in the inspector. |
| Choose a motor | Filter by diameter, manufacturer or impulse class. Compare thrust curves and simulate up to 24 motors that fit the mount. Import your own `.eng`, `.rse` or ZIP file. |
| Plan a flight | Set the launch site, wind layers and rod angle. Assign motors by stage, check staging events and save setups for repeat runs. |
| Inspect thrust vector control (TVC) | Preview the gimbal in 3D. Replay the recorded pitch and yaw on a live dial and see which stage is steering. |
| Explore trade-offs | Use the optimizer to aim for a target altitude or reduce drift. Run a Monte Carlo study to see how changes in wind, mass and thrust spread the landing points. |
| Review a flight | Compare runs, inspect event timing and replay stage separation in 3D. Overlay measured altitude from a CSV to see where the prediction differs. |
| Take the design to the workshop | Print a parts report, full-size templates or a fin marking guide. Export flight data as CSV and 3D models as OBJ or FBX. |

## Get started on Windows

The public preview is available as source. **There is no public 0.5.0 MSI yet.** The all-in-one installer is undergoing redistribution review. GitHub’s source ZIP contains the project files and requires the [build tools below](#build-on-windows).

After building, start `dist\APOGEE\APOGEE.exe`. If you built and installed the MSI locally, open **APOGEE Preview** from Start. Both versions run simulations offline. Press **Ctrl+K** to find a command or **F1** for shortcuts.

## Try a flight

1. Open **Examples** and choose **A simple model rocket**. Press **Ctrl+3** to inspect it in 3D.
2. In **Simulation**, select the **A8-3** configuration and click **Run flight**.
3. In **Results**, select **Apogee** in the event list. Follow the blue altitude curve back to motor burnout. How much of the climb happened after the motor stopped firing?

In the run below, the motor burned out at 0.73 seconds. The rocket kept climbing for another 2.74 seconds and reached **50.6 metres**. The parachute opened about a quarter of a second later.

![Altitude and speed plotted against time with apogee marked at 3.47 seconds](docs/studio-results.png)

Open **Replay** and drag along the graph to watch that stretch of the flight. Then try the B4-4 configuration and compare the two runs. Save the project as `.apogee` to keep both flights with the design.

<details>
<summary>See the flight replay in Studio dark</summary>

![Flight replay showing the rocket coasting at 1.2 seconds](docs/studio-replay.png)

</details>

## Follow a multistage flight

Load **Three stage low power rocket** from Examples, run a flight and open **Replay**. Leave **Stage views** on. As each booster separates, its own 3D view appears beside the sustainer. Drag the time cursor back across separation to see the stack come together again.

![Three-stage replay with two separated boosters and the sustainer in Studio dark](docs/studio-stages.png)

The views share a clock. Each model is scaled to fit its own frame. Use **3D path** to see the trajectories in the same coordinate system. Parachute and touchdown poses are illustrations. Roll is unavailable.

<details>
<summary>Inspect a flight with thrust vector control</summary>

For a run recorded with TVC enabled, the blue dot shows yaw horizontally and pitch vertically. The telemetry panel gives the angles and the steering stage. A missing reading leaves the dial blank. A red or orange flight check deserves a closer look, even when the replay looks smooth.

![TVC pitch and yaw dial, stage view and recorded telemetry](docs/studio-tvc.png)

</details>

## Working with your own designs

Open an OpenRocket (`.ork`), RockSim (`.rkt`), or RASAero (`.CDX1`) file and read the import report before editing. APOGEE saves a working copy in its own format. You can also bring in a measured flight as a CSV and compare it with a simulation.

This is an educational preview. The results haven't been independently validated against measured flights. See the [user guide](docs/guide.md) for editing, recovery, and data import, and the [compatibility notes](docs/compatibility.md) for known limits.

## Build on Windows

This repository contains source code only. The build scripts expect a local toolchain and check the hashes of the OpenRocket and Gson JARs.

- Install Python 3.12, a JDK 17 with its tools on PATH, CMake 3.22 or newer, and Ninja.
- Put OpenRocket 24.12 at `C:\Program Files\OpenRocket\jar\OpenRocket-24.12.jar` and Gson 2.11.0 at `.tools/gson.jar`.
- Install Qt 6.8.3 under `.tools/Qt/6.8.3/mingw_64` and MinGW 13.1 under `.tools/Qt/Tools/mingw1310_64`. See [dependency notes](NOTICE.md) for the Qt modules.

From the repository root, build and check the native app.

```powershell
python build.py --deploy
python tests/engine.py dist/APOGEE
python tests/assembly.py dist/APOGEE
.\dist\APOGEE\APOGEE.exe
```

For the Python desktop host, place the Python 3.12.10 x64 embeddable archive at `.tools/python.zip` and install PySide6 and Shiboken6 6.8.3 into `.tools/Lib/site-packages`. Then run the following commands.

```powershell
python stage.py
dist\APOGEE\desktop\python.exe dist\APOGEE\desktop\APOGEE.pyw --smoke
python tests/verify.py
```

For a local MSI, install WiX 3.14.1 in `.tools/wix` and run `python package.py` after staging. Check the resulting files with `python tests/verify.py --package`. The installer adds a Start menu entry and an optional desktop shortcut. Remove it under **Settings → Apps → Installed apps**. Keep a backup of your projects before changing versions.

## Reporting a problem

[Open an issue](https://github.com/liszenx/APOGEE/issues) with your Windows version, the steps that reproduce the problem, and what you expected to happen. If you can reproduce it with a built-in example, include its name and motor configuration. Keep personal flight logs and private designs out of public reports.

## License and credits

Copyright © 2026 liszenx. APOGEE comes without warranty. This independent project is not endorsed by OpenRocket or Apogee Components.

APOGEE is licensed under [GNU GPL v3](LICENSE). Thanks to Sampo Niskanen and the OpenRocket contributors for the flight engine and example designs. See the [OpenRocket license](OPENROCKET-LICENSE.txt) and [third-party notices](NOTICE.md).
