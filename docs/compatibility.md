# Compatibility ledger · 0.5.0

Tracked against the [OpenRocket feature inventory](https://openrocket.info/features.html) and the [24.12 source](https://github.com/openrocket/openrocket/tree/release-24.12). Import means a field can be handled by the baseline engine. It does not imply complete editing, rendering or numerical parity.

| Baseline feature | Preview path or limitation |
|---|---|
| Cross-platform Java | Private Java worker. Desktop build targets Windows x64. |
| Documented methods | Baseline OpenRocket methods apply. No independent validation of APOGEE. |
| Open source | GPL v3 application source supplied. |
| RockSim and RASAero | One-way baseline import. No export to either format. |
| 3D export | OBJ with materials and binary FBX. Surface geometry is approximate. Check meshes before printing. |
| Graphical design UI | Start empty or import. Add, copy, paste, drag to reorder or reparent, delete, filter and edit live with sliders. Per-part colour, opacity and finish. |
| Real-time CG and CP | Launch CG with the configuration motor, dry CG, Mach 0.3 CP and stability in calibers after each edit. Markers on the rocket axis. Flight channels in results. |
| Continuous flight summary | Explicit background runs only. |
| Flight analysis | Rod-clearance speed, stability from rod clearance to apogee above 10 m/s, maximum dynamic pressure, deployment timing and speed, best ejection delay, descent rate, landing energy and drift, judged against common hobby guidelines (not certification limits). |
| Motor comparison | Flies one setup on up to 24 catalogue motors that fit the mount, each with its offered delay closest to the best one; sortable table with checks. |
| Rotatable schematic | Side and rear projections with axial roll, rulers in mm, cm, m or in, picking, middle or Ctrl+drag pan and zoom. Loaded motor and shoulders drawn. Separate 3D view. |
| Components and presets | 21 palette entries. Searchable applicable presets with legacy toggle. Some components have limited controls. |
| Trapezoid, elliptical, free-form and tube fins | Baseline import. Trapezoidal, elliptical and tube parameters plus freeform outline coordinates. Preview has limited support for concave or tube shapes. |
| Cant | Retained by engine. Preview omits cant. |
| Stages and clusters | Set stage motors and separation events. Inspect flight branches in Results, replay and CSV. |
| Thrust vector control | Per-stage gimbal preview, recorded pitch and yaw, steering telemetry and CSV channels. The replay dial requires a flight with TVC data. |
| Pods | Baseline import and partial instance geometry. |
| Mass and CG from geometry and density | Baseline calculation. Bulk material assignment for supported components. |
| Mass, CG and CD overrides | Existing settings retained, selective mass editing only. |
| Six degrees of freedom | OpenRocket compatibility worker. No enhanced solver. |
| Extended Barrowman | Baseline engine. Stability margin and pre-flight checks; no per-component breakdown. |
| Optimization | Search for a target altitude, maximum altitude, minimum drift or lower liftoff mass within the selected bounds. |
| Wind | Average and multi-level wind, launch site, rod and atmosphere controls in named simulation setups. No weather feed. |
| Motor selection | Installed database with impulse class, total impulse, average and peak thrust, burn time, masses, delays, thrust curve, to-scale drawing, mount fit and thrust-to-weight. Sort and filter by class, diameter, maker and type. Import .eng, .rse and ZIP motor files. |
| Monte Carlo | Dispersion study over wind speed, wind direction, rod angle and thrust, structure-mass and drag scale factors with a fixed study seed; landing scatter, 95 % circle, apogee histogram, per-input sensitivity (linear fit), lowest rod speed and stability. Thrust scaling keeps burn time; propellant mass is not varied. Results are not saved in the project. |
| Component analysis | No separate stability, drag or roll breakdown. |
| Plots and presets | Selectable channels, time cursor and second-series comparison. No custom formulas or preset editor. |
| CSV | Flight branch export and measured time/altitude import. |
| Simulation listeners | Imported listeners, extensions, scripts and custom expressions excluded. No third-party plugins. |

## Verification

The release JAR’s 17 examples were loaded, including pods, clustering, multistage and scripting. Ten RockSim and three RASAero fixtures from the release source produced component trees. The packaged worker returned 1,405 distinct manufacturer/designation/digest keys on the test computer. That count is not an independent historical catalog audit.

Worker tests include all 21 palette types, stable edits, tube preset application, material and freeform outline editing, wind layers, a motor override on a baseline example, invalid XML and a synthetic CSV conversion. The arbitrary scratch assembly triggered a reported engine abort after ignition. This is not a validated flying design. The workspace test creates a new project, changes axial roll, switches between 2D and 3D, applies a preset, manipulates the tree and saves and reloads a named setup. The desktop test edits, undoes, redoes, simulates, saves, exports CSV and OBJ, and reloads the project. No measured physical flight comparison, precision convergence, prediction accuracy, baseline output parity or performance guarantee has been established.

## Remaining roadmap

Remaining component and material controls, detachable panels, accessible navigation review, geometry recognition, OBJ import, advanced replay, uncertainty in motor burn time, propellant mass, CG/CP location and parachute drag, CanSat separation analysis, CFD and FEA are outstanding. No solver results are fabricated. SQLite, Eigen, Gradle and external solvers are not part of this preview. Production requires a trusted signature, redistribution review, dependency sources, independent benchmarks and clean-machine installation, upgrade, repair and removal tests.
