# Short Circuit

Short Circuit is a mobile circuit simulator for CSC241. Flutter handles the screen and touch controls. The C++17 engine builds the circuit, solves it and saves projects.

## Try the app

1. Open **Projects → Common emitter** and tap **Run**. Open **Results** to compare the green load voltage with the blue 5 kHz input. The output should be about 1.43 times the input and nearly inverted. **Fit all** restores the initial charging transient.
2. Open **Full-wave bridge rectifier**. The 50 Hz sine produces two positive pulses per cycle. Compare the output with the filtered bridge.
3. Open **Dual-rail bias** for the +12 V and −5 V example. The label 2N3904 uses a generic NPN with β = 100. Tap a component for readings. Zoom in to show more labels.
4. In **Sources**, choose **AC voltage** or **AC current**. Try “change V1 to AC 8 Vpp at 2 kHz” on the voltage divider. Check the 4 V peak in the preview.
5. After a transient run, tap the crosshair beside playback. Tap a pin to plot its voltage to ground or a component to plot its current. The second icon opens the split view. In Results, add up to four traces. Pinch to zoom, select the hand to pan, and use A and B to measure a difference. Gain and phase compare the primary trace against the next trace of the same unit when their frequencies agree.
6. Open **Circuit lab** to use the meter. Drag A and B to the intended terminals. The meter reports A minus B. AC RMS excludes the DC mean.

## CSC241 code guide

The mobile engine lives in [packages/short_circuit_core/src](packages/short_circuit_core/src). Start with [measurements.hpp](packages/short_circuit_core/src/measurements.hpp) and [engine.hpp](packages/short_circuit_core/src/engine.hpp).

| Lab | Concept | Where to demonstrate it |
| --- | --- | --- |
| 02 | Classes and abstraction | A `Sample` represents voltage and current at one instant. |
| 03 | Access control | `Component` keeps the ID, value and terminal numbers private. Its public functions validate changes. |
| 04 | Construction, destruction and overloads | `Sample` has two constructors. `RmsMeter::add` accepts a sample or two readings. The virtual destructor on `Component` supports deleting derived objects through base pointers. |
| 05 | Static data and functions | All meters share `RmsMeter::endpointWeight`. `Sample::squared` computes both squares without needing a meter instance. |
| 06 | Operator overloading | The meter uses `Sample::operator+` and `operator*` to accumulate weighted squares. |
| 07 | Inheritance and overriding | `Resistor` inherits from `Component` and overrides `stamp` to add conductance to the equations. |
| 08 | Multiple and multilevel inheritance | `SignalSource` inherits from `Component` and `Waveform`. `VoltageSource` and `CurrentSource` extend `SignalSource`. |
| 09 | Composition | A `Circuit` owns nodes, wires and components. Each `RmsMeter` owns a running `Sample`. |
| 10 | Abstract classes and polymorphism | The solver calls `stamp` through the base class. Each component supplies its own equations. |
| 11 | Exception handling | [review.hpp](packages/short_circuit_core/src/review.hpp) catches `CircuitFault`, records the affected part and returns a diagnostic. Disconnect a pin to demonstrate `OpenTerminal`. |
| 12 | File handling | `ProjectManager` reads and writes project JSON with file streams and stores a recovery copy. |

For a short code walkthrough, run [measurement_tests.cpp](tests/measurement_tests.cpp) through CMake. Then follow the call from `SimulationEngine::transient` to `RmsMeter::add` and `read`. The first and last samples have half weight because each covers half an interval. The meter divides the sum of squares by the total weight and takes the square root.

## Workspace and assistant

Tap Ask Short Circuit at the bottom of Build. Qwen is the offline option. Basic commands stay available before the model is downloaded. Quick actions use the local engine. Select a resistor or voltage source, then tap the sliders to vary its value on a private copy. Apply & run commits the preview. In Results, drag across a transient plot to read one sample and use Fit all to clear both cursors.

The fullscreen icon expands the same drawing. Local demo buttons there change the drawing immediately and support Undo. Choose 3 branches, then Double branch 2. The 12 V supply current rises from 17 to 22 mA. Choose Disconnect R3, then C++ trace. AssistantReview in packages/short_circuit_core/src/review.hpp throws OpenTerminal when checking pins and catches it by CircuitFault reference. Return to the drawing and choose Fix it. Exit fullscreen to continue editing the same circuit.

## Offline Qwen and source settings

Tap Qwen, then Download Qwen. Keep the dialog open for the 1.11 GB download and SHA-256 check. Choose Use Qwen when ready. The model is Qwen3-1.7B Q4_K_M from Unsloth. Inference runs in an isolate on ARM64 Android using llama.cpp b6500. The first answer can take longer while the model loads. Simple commands take a direct path through the command parser under either assistant. Generated commands use the same parser. Check previews before applying. Images need Gemini. A second transcription request may be sent if the first fails validation.

Open Projects → Two-source junction to test a 12 V and 6 V network with an 8 V center node. Open Projects → AC voltage divider → Run. Double-tap a voltage or current source to set peak amplitude, frequency in Hz, phase in degrees and DC offset. AC sine selects a three-period window. DC analysis uses the offset alone. Build shows RMS readings for the first AC source and average dissipated power over the displayed window. The diagram labels follow the playback time. Open Results to probe any component. For a high-frequency source, shorten the window to keep at least 12 samples per cycle.

The ARM64 library is included under android/app/src/main/jniLibs. To rebuild it on Linux, extract the ggml-org/llama.cpp b6500 source archive, set ANDROID_NDK_HOME, put CMake 3.22 and Ninja on PATH, then run `bash offline/build.sh /absolute/path/to/llama.cpp-b6500`. The model weights are downloaded separately and are never committed to the project. See offline/LICENSE-llama.cpp.

## Optional Gemini connection

Open Qwen beside the prompt or choose Assistant connection in the menu. Paste a personal Gemini API key from Google AI Studio into the device and choose Use Gemini. The key stays in that process only. Use Qwen switches off cloud requests. Forget key and chat clears the key and recent messages. Avoid using a shared project secret in a client app. Check your project's billing and quota before the demo. No Firebase project or shared credential is bundled.

The app sends typed requests, circuit data, available DC readings, selection and up to six recent turns to Google when Gemini is enabled. Image requests include the selected picture and instructions instead. Limit use to information you are comfortable sharing with Google. No background uploading or continuous camera stream is used.

Tap the picture button and select a camera photo or saved schematic. Inspect the thumbnail, specify any unclear values and press Scan circuit. Gemini identifies the node shared by each group of pins and the app generates wires between those pins. Gemini proposes a new circuit. The app checks the returned parts, terminals and wires, then checks DC designs with the native solver or validates AC topology. Incomplete scans can open as editable drafts. Compare the original image to the preview, especially polarity, junctions and units. Confirm only after checking the drawing. A valid DC solution does not establish that recognition was accurate. Unsupported diagrams, unreadable details and provider errors can prevent import. No image is required for text commands.

The network adapter uses Gemini 3.5 Flash-Lite with a JSON schema. Automated tests substitute a provider response for the network call and exercise the actual native solver. Camera capture, Google project access and recognition accuracy require device testing.

## Transistor commands

Type “build a 5 V PNP LED switch”, “read Q1”, “open S1” and “read Q1” to see the transition from saturation to cutoff. Close S1, break the base connection, then type “fix it”. Try “design a 12 V NPN common emitter at 2 mA beta 150” for the DC bias point. Targets are approximate. The assistant checks operating region and a 15% current tolerance with the native model. Defaults are 5 V, 5 mA and β = 100. These examples model DC, with no AC gain prediction.

Use “connect Q1 emitter to ground”, “wire Q1.B to R2:1” or “disconnect LED1 cathode from Q1 collector”. Numbered pins start at 0. A transistor uses collector 0, emitter 1 and base 2. Use the app's named terminals for other parts. Type “wire everything” for matching V1, G1, Q1, R1 load and R2 base stages with optional S1 and LED1. This operation keeps existing values and requires compatible connections. Custom circuits require explicit endpoints. Commands run locally and use text only.

## Install or run

The ARM64 build installs alongside 0.9.3. Use Export project in the old app and Import project in Short Circuit 1.0. The separate app has its own saved designs and Qwen model. See [Android build steps](MOBILE_BUILD.md) for command-line setup.

Tap Ask Short Circuit, select a component and choose Read. Try “double it”. Apply & run commits the change and Undo restores the drawing. Open Circuit lab from the menu for measurements, scope, fault exercises and sharing.

The offline intent classifier matches character trigrams against examples. It supports bounded requests for series/parallel networks, unloaded E24 dividers, LED resistors, RC timing and changes such as “Set R1 to 2.2 kΩ”. It is not a generative chatbot. CircuitDesigner in design.hpp calculates values and runs 1,000 independent uniform resistor tolerance trials with a repeatable seed. The native solver verifies generated designs. E24 optimisation uses nominal values, without guaranteeing performance under tolerance or load.

For source builds, see MOBILE_BUILD.md. The tested tools are Flutter 3.47.8, Dart 3.13.7, Java 21, Android SDK 36 and NDK 28.2.13676358. RUN_ANDROID.cmd runs the app on a connected device; BUILD_ANDROID.cmd builds a debug APK. The application ID is edu.moiz.short_circuit.studio91.

## Edit the drawing with words

Open Ask Short Circuit, then type a command or tap a part and refer to it as “it”. Try “add a 1k resistor after R1”, “add a 10 µF capacitor across R2”, “replace R2 with an LED”, “change V1 to 9 V” or “remove it”. For “add a resistor to R1”, reply “series” or “parallel” when asked. New parts without a connection instruction are placed unwired. Unspecified values use the component library defaults.

Review individual edits or a group of up to six supported changes. Apply & run commits and simulates a checked design. Apply returns incomplete drawings to the editor for manual wiring. Cancel discards the preview. Removing a part preserves shared junctions and leaves its two ends separate. Replacement preserves connections by pin index for equal pin counts. Check polarity and ratings before using the design.

## Inspect and repair

Tap the wiring warning on the drawing or run a faulty circuit. The assistant opens under the drawing when a DC simulation fails with a recognized wiring issue. The lab checks the current drawing even when DC analysis fails. The selected component and any direct bypass wire appear on the schematic. Try “why is this broken?” or “what is wrong with my circuit?”. Review the proposed connection, type “fix it” and press Calculate offline. A successful repair returns to the editor and runs the circuit. Use Undo to restore the original.

The built-in command parser recognises a bounded set of requests. It checks ideal wire connectivity, ground, direct shorts, bypasses, loose terminals and open switches. It can remove a direct bypass wire, connect a missing ground to the negative terminal of a single supply, and close some gaps in simple resistor networks. It checks a copy with the native DC solver before applying a repair. A solvable circuit can still differ from your intended design. Verify the target current and component ratings yourself. Open switches and ambiguous paths are left for manual review.

## CSC241 Level 2

The [Level 2 C++17 demonstration](level2/README.md) is a compact console implementation of the same 12 V divider shipped with the app. It includes the class diagram, build commands, and a guide to the OOP relationships. Use MOBILE_BUILD.md to build the Flutter application with the full native engine.

The [Level 2 design document](docs/Short_Circuit_Level_2_Design.pdf) covers the UML, build setup, and verified divider demonstration.

## Mobile workspace

- Unbounded panning and editing in both axes, with a light or dark background.
- A dark instrument-style workspace with a custom circuit monogram, Space Grotesk / JetBrains Mono typography, blue controls, floating tools and compact zoom/fit controls. Two-finger pinch works in every tool. Single-finger Select drags components; Pan moves the view.
- Searchable, categorized component browser with defaults, terminal counts and 13 working components: resistor, capacitor, inductor, voltage source, current source, ground, switch, potentiometer, diode, LED, Zener diode, NPN and PNP transistor.
- Select a component to edit, rotate, duplicate or delete it. Double-tap opens its editor; double-tapping a switch toggles it. SI values such as 4.7k, 22u and 10m are accepted.
- Tap two terminal circles or drag between them in Wire mode. Each completed connection returns to Select. Tap empty space to cancel. Crossed wires join only through an actual shared terminal. Three-pin devices expose individually labeled terminals.
- DC operating point and RC/RL/RLC transient response, including voltage/current/power waveforms, signed readings, transistor base current and VBE, switch/diode state, and potentiometer wiper voltage.
- Starter circuits include the AC voltage divider, DC divider, parallel branches, RC, RL, LED, Zener, switch, adjustable divider and NPN stage.
- Named projects on the device, undo/redo, automatic draft recovery, JSON import/export and CSV output through the clipboard.

## Current animation

Run calculates the circuit and keeps the editor visible. Soft current particles and fading trails move in the conventional current direction. Connected series segments form continuous streams, including through resistor, inductor, potentiometer and transistor symbol geometry. The pause/play button freezes or resumes them; the speed menu offers 0.5×, 1× and 2× playback. Particle speed indicates relative current magnitude; it is not electron drift speed. Branches below 1 nA remain still, including open-switch leakage.

Signed per-terminal and wire currents come from C++, including the three pins of potentiometers and BJTs. C++ identifies graph bridges to calculate unique ideal-wire currents. Redundant ideal-wire loops have no unique current division, so those individual loop wires remain still rather than showing an invented distribution.

Animation stops when the editor is hidden, when the app is backgrounded, or when the system requests reduced motion. Changing a circuit invalidates its old flow. A simulated switch can be double-tapped to toggle and immediately recalculate the flow. For transient analysis, the editor displays current from the final sample; the complete waveform remains on Results.

## Electrical models

DC treats capacitors as open and inductors as ideal shorts. Transient uses backward Euler with zero initial capacitor voltage and inductor current; independent sources switch on at t = 0. The UI offers 200, 500, 900 and 1000 steps. Keep at least 12 steps per cycle of the fastest source.

Switches use 1 mΩ closed and 1 TΩ open. A potentiometer is a three-terminal resistive divider with a 0–100% wiper position. Diode and LED forward-voltage settings specify voltage at 1 mA, using an exponential junction model. Zener reverse breakdown uses a 10 Ω incremental slope. NPN/PNP transistors use an educational Ebers–Moll model with configurable forward gain and fixed junction parameters. These models do not include capacitance, temperature effects, device-specific SPICE parameters or thermal failure.

The solver uses modified nodal analysis, pivoted Gaussian elimination and damped Newton iterations for nonlinear devices. Unsupported features include AC sweeps, arbitrary waveforms, MOSFETs and op-amps. Limits: 128 components, 512 wires, 2 MB project JSON.

## OOP design

Component is an abstract C++ class with private data, virtual type/validate/stamp/current methods and a virtual destructor. Concrete component classes override electrical behavior. Circuit owns components through unique_ptr and owns Node/Wire objects by composition. SimulationEngine assembles and solves the model; ProjectManager uses fstream for JSON files. The C ABI returns allocated UTF-8 responses and Dart releases each one with sc_free. Flutter runs native requests in worker isolates.

See docs/architecture.md for implementation details. The browser preview is a separate earlier design with a smaller reference component set; the Android app is the current product.

## Build verification locally

Run flutter analyze and flutter test with a desktop C++ toolchain. CTest runs the core, extended, current flow and measurement suites. On Windows without Visual Studio, tools/test_host_windows.ps1 can build the same core with LLVM-MinGW and then run Flutter tests. The Android build always compiles source through the NDK.

The supplied Android integration smoke test checks startup, C++ loading, simulation and saving on an attached Android device. The component library, project gallery and results screens share the same visual system; starter projects include previews of their actual schematics. DC results include node-voltage bars, while transient results retain selectable voltage/current/power waveforms. The GitHub Actions workflow has not been executed from this session.

Recovery is best effort: Android may terminate the app before a pending write completes. Use Save for a named copy.

Bundled fonts are distributed under the SIL Open Font License. Copyright and full license notices are included in assets/fonts/ and in the Android asset bundle. Native numerical code is unchanged from the previously verified 0.4 core; its 5,838 numerical checks remain applicable.
