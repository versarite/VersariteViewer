## 9f. Plugins: decoders and tools [Decision: direction] (user, Nov 17 / Dec 1)

**Direction (user, Nov 17):** the Lab gets a plugin scheme with two kinds of plugins: **decoder plugins** (file formats: read, list, write) and **tool plugins** in the spirit of Fiji's (filters, measurements, projections). **Dec 1:** the scheme follows the lessons of Double Commander's file sources (`C:\projects\others\doublecmd\doc\architecture`, "the file source idea"): what proved itself there is taken over, its rough edges are avoided. The details below are a plan, not yet decisions.

### 9f.1 Describe, then do [Plan]

A plugin is in two parts, as in Double Commander (`IFileSource` and `TFileSourceOperation`):

- **The description:** what the plugin is and what it can do. It is cheap, has no state of its own, and can be asked on any thread. The menu, the side panel and the open dialog only ever look at descriptions.
- **The job:** an object made by the plugin for one piece of work (decode this entry, run this filter with these parameters). The core runs it; the plugin never starts threads or shows windows of its own.

### 9f.2 What a decoder plugin says about itself [Plan]

- **"Do you hold this?"**: by extension, then by content (the first bytes). These are the same questions the metadata readers (§4.1) and the container readers (§6.5) ask today; they go into this one registry.
- **Capabilities**, as a set: read an image · read metadata (pixel size, objective, channels, times) · list entries (a container: `.lif`, ZIP, a stack) · thumbnail of an entry · 16 bit · stacks / time series · write.
- **Properties**, as flags: may run on several threads at once, or only one at a time · needs a file on disk (an external library) or can read from a stream · slow (network, very large files: the scanner and the preview strip ask for less).
- **Small interfaces, not one big one** (DC lesson: every file source has to answer twenty `Create…` methods, mostly with "not supported"). A plugin implements only what it can: a reader interface, a container interface, a writer interface. The core asks "do you support the reader interface?", not "is this bit set, and if so call this method".

### 9f.3 One image format in the middle [Plan]

Double Commander copies between two foreign file sources through a temporary folder on disk, so n kinds of storage need n routines, not n × n. The Lab does the same with images: every decoder reads **into** the Lab's own image (`TDecodedImage` now, with 16-bit and channels from M5), every writer writes **from** it. A new format is one plugin, and it works at once with every tool, the measuring, the scale bar and the SVG figure.

### 9f.4 What a tool plugin says about itself [Plan]

- **Name and place in the menu**: a group (filters, binary, measure, projections, 3D …), so that the Lab's own organisation of the tools stays readable, unlike Fiji's (user, Oct 22: an organisational scheme for the plugins is a real asset).
- **Parameters**, as a typed list (name, kind, range, default, unit). The Lab builds its **own parameter dialog** from it; the plugin never shows a form. The last values are kept per tool in the ini.
- **What it needs**: 8 / 16 bit, colour or one channel, a stack, a ROI or measuring line, a calibration.
- **What it gives back**: a new image (as a crop, §9d), a table of measurements, a ROI / marks, an overlay.
- **Its engine**: built in (Pascal) · Fiji through the link (`EVAL`, §9d) · later a Photoshop `.8bf` host (M7). "Run in Fiji …" becomes a tool plugin whose engine is Fiji; favourite Fiji commands become tool descriptions with their parameters.

### 9f.5 How jobs run [Plan]

- **On a worker thread, never on the UI thread.** The plugin's properties (§9f.2) say what it allows, and the **core** keeps to it. A decoder that only allows one thread at a time is called one job at a time by the scheduler; callers never check flags themselves (DC lesson: `fspListOnMainThread` and its relatives have to be remembered by every caller).
- **States** as in DC: starting → running → (paused) → stopping → stopped. The job checks regularly whether it should pause or stop, so cancel works the same for every tool.
- **Progress and questions** go through a small interface to the UI thread. The result comes back with `TThread.Queue`, as everywhere in VersariteViewer, not with `Synchronize` (DC's workers wait for the UI; the Lab's never do).
- **Provenance** (§9): every job writes what ran, with which parameters, engine and version, into the image's note.

### 9f.6 In the program first, as libraries later [Plan]

- **Step 1:** plugins are units in `source\microscopy\` (or `source\plugins\`) that register themselves, like the plug-in points of `uExtensions` (§4) today. No DLLs, no stable binary interface to keep.
- **Step 2, only when someone needs it:** the same interfaces as a flat C interface for DLLs / shared libraries, as Double Commander and Total Commander do with WCX / WFX / WDX. Once published, such an interface is only extended, never changed.

### 9f.7 Open questions

- Where the existing readers move: `uLifFile`, `uZipContainer`, the TIFF / PNG / JPEG decoders become decoder plugins, or stay in the core with a plugin wrapper around them?
- The 16-bit image (M5) has to come before 16-bit tools: the plugin interface should be designed with it.
- ND2 (Nikon Ti2, user Nov 18) as the first decoder written against the new interface? **Dec 4:** written first as a container reader like `.lif` (`uNd2File` + `uNd2Container`, `test\TestNd2.lpr`), so it works now; it is the first reader to move behind the plugin interface once that exists. What the user's Ti files showed: a *custom loop* (frames captured one by one in NIS-Elements, each at its own stage position, brightfield and Cy5 mixed under the first frame's channel name), so an `.nd2` lists one picture per frame; only a single z or time loop becomes one stack with its projection.
- Measurement tables: the Lab's own table window, or out to a CSV file / Fiji's Results?
