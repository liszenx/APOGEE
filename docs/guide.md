# APOGEE 0.5.0 user guide

## Project names and configurations

The title bar and project label follow the saved filename. The assembly tree keeps the rocket name. A new project starts as Untitled.

In Simulation, open the list of saved setups or flight configurations and use the trash icon in a row, or the one beside the list for the selected entry. In Results, the list of finished flights has the same icons, and "Delete others" keeps only the flight on show. Ctrl+Z brings deleted flights back until you change the design. Review any linked setups before deleting a configuration. Completed flights are retained. If the final configuration is deleted, APOGEE supplies a fresh default. Use Ctrl+Z to undo. Save the project to keep changes.

## Using the 3D view

Press **Ctrl+3** to see the model. Pick an angle from the camera menu, drag to orbit, or use the middle button to pan. The wheel zooms around the pointer. The percentage button restores 100% at the current angle. **Ctrl+0** fits the model and restores the default angle. The sun button switches between studio lighting and the original lighting. These controls do not change the design or recorded flights.

## Start from zero

**New** or **Ctrl+N** opens an empty design with one Sustainer stage. The part count excludes the root and stages. Choose a part from **Add parts**. APOGEE uses the selected item or nearest compatible ancestor. Pick a body tube in the tree to make the fin and internal component buttons available. Selecting a new part opens **Inspector**. Return to **Add parts** to continue assembling. Use the tree arrows to move a part among siblings. Copy duplicates the selected subtree. Delete removes a subtree after confirmation.

Use **Choose component preset** on supported parts. Search by manufacturer, code or description. The optional legacy filter includes historical records. Applying a preset replaces this part's overrides. Bulk materials can be selected on supported components. Freeform fins use one x,y coordinate pair per line in millimetres.

**Side 2D** and **Rear 2D** draw orthographic outlines. Drag or use Roll to rotate around the long axis. The roll control changes the view only. Axial rotation in the inspector changes a fin set in the project. Right-drag to pan, scroll to zoom, and double-click to fit. Rulers follow the unit preference. Check whether you are reading dry or launch CG. CP is a baseline estimate at Mach 0.3 for the selected baseline configuration. Both are shown when the engine supplies values. Neither includes a temporary simulation motor selection. Switch to **3D** to orbit or inspect internals.

## First flight

1. The first launch starts empty. The import report lists engine warnings and features excluded from the working copy. Use Open to load an .ork, .rkt, .CDX1 or .apogee file. Use Examples to start from another design.
2. Drag to orbit, right-drag to pan and scroll to zoom. Double-click to fit. Click a part or choose one in the assembly. Change a supported field and press Apply changes. The mass field applies an explicit override when changed. Reset component clears its overrides. Ctrl+Z and Ctrl+Y step through design changes in this session.
3. Select Simulation, choose a configuration and run it. Blank fields use imported values. Motors lists baseline records. Check Motor mount on the intended tube in Inspector. Edit launch conditions opens the wind, atmosphere, site and launch rod options. Save setup stores a named simulation including the chosen mount and motor override. Update, copy or delete it in Simulation. Save the project to retain changes on disk. Run saved setups processes the saved list. Without named setups, the batch action runs imported configurations. Cancel stops the worker and retains completed runs.
4. Select a results channel. Compare draws the second run in orange. The altitude error uses linear interpolation of the second series at the first series' sample times within their overlap. Check time alignment and altitude references yourself. Select an event to pin the graph readout. Open Replay to follow the flight.
5. Import measured CSV accepts UTF-8 numeric tables with a header, a comma, semicolon or tab delimiter and strictly increasing time. Map the time and altitude columns by number. Time is relative to the first sample. Select seconds or milliseconds and metres or feet. Quoted delimiters and decimal commas are unsupported. The limit is 8 MiB and 100,000 samples.
6. Save as .apogee to retain the original, edit overrides and completed runs. A previous save is backed up as .apogee.bak. Rename a copy with the .apogee extension to reopen a backup. Each working copy gets a separate autosave after an edit pauses or a flight completes. At startup, choose a dated copy to recover or select Cancel to keep it for later. Recovered work opens as an unsaved project. Save it under a new name or choose Discard to remove that copy. Saving goes on beside the window: the status line shows Saving… and the project counts as unsaved until the file is complete. Opening another project or closing the window waits for it. Avoid saving two windows to the same project file. Pending form fields and undo history do not persist.

**Limits.** The preview is for educational exploration. Results have not been validated against measured flights. Wind noise can differ between runs even with the same engine seed. Replay is an attitude illustration without roll or a terrain scene. OBJ is a surface preview, with approximate fins and no guarantee of printable solids. The original source may contain embedded resources and scripts. Imported extensions are excluded from engine execution. Only use projects from trusted sources.

## Files and build

The schema 1 JSON container stores base64 source bytes, SHA-256, original component overrides, stable keys for inserted or copied nodes, assembly operation history, named setups and run history. A run contains the input overrides, engine, timestamp, events, warnings and samples. See the exported CSV header for units. Inputs are limited to 32 MiB compressed and expanded. Projects are limited to 256 MiB. No .ork writer is provided.

Press F1 for shortcuts and Ctrl+K for commands. See the [compatibility notes](compatibility.md).
