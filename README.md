# APOGEE 0.5.0

APOGEE is a model rocket designer and flight simulator for Windows x64. Build a rocket from parts or open an existing design, then see what happens when you change the motor, the wind, or the shape of a fin. OpenRocket 24.12 runs the simulations locally.

One perk of a simulated launch is that you always get your rocket back.

![APOGEE in Studio dark with the nose cone selected on a 3D model](docs/studio-design.png)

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

All screenshots come from APOGEE 0.5.0 with **View → Theme → Studio dark** selected.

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
python tests/run_all.py dist/APOGEE
```

## License and credits

APOGEE is licensed under [GNU GPL v3](LICENSE). Thanks to Sampo Niskanen and the OpenRocket contributors for the flight engine and example designs. See the [OpenRocket license](OPENROCKET-LICENSE.txt) and [third-party notices](NOTICE.md).
