# Changelog

Notable changes to this project will be documented in this file.

## Distribution

- **Source Code and Documentation:** [GitHub Repository](https://github.com/ceveyne/draw-things-community/tree/main/Apps/gRPCServerManager)  
- **Releases:** [gRPC Server Manager Releases](https://github.com/ceveyne/draw-things-community/releases)  

---

## [0.1.8] - 2026-12-22

### Fixed

- **Sync History with Issue Receipt on:** a delivered image could get the prompt and settings of another picture, when pictures were deleted from the project between the order and the pickup. The node is now always rebuilt from the request of the job; the receipt is no longer used as a template.
- **Sync History, videos:** videos with more than 80 frames were never corrected. Every frame of a video now gets the seed of its run, as the app files its own videos (before, each frame got another seed, also with **Save as…** as single PNG files).
- **Deleting old receipts** (Issue Receipt switched off): a receipt is now recognised by the time it was written, not by its place in the history. Before, a picture that had moved into its place could be deleted. Receipts remembered by older versions are no longer deleted; remove them by hand.

---

## [0.1.7] - 2026-12-12

### Changed

- **Settings take effect at once.** The server and the proxy read their settings only when they start; the manager now restarts the process that needs the new value, when a value really changes and the process runs. The log says `[Settings] … changed: restarting …`.
  - **Server restart** (the proxy goes down with the server and comes back with it): **Debug Logging**, **Model Browser**, **TLS**, **Port**, **Shared Secret**, **Models Path**, **Binary Path**, **Weights Cache Size**. A generation that is computing (seen with **Use Proxy** on) is never aborted: the restart waits until it is done. Orders that only wait in the queue are not counted, and without the proxy the manager cannot see running generations and restarts at once. If you stopped the server, nothing is started.
  - **Proxy restart** (with **Use Proxy** on): **Proxy Port**, **Queue Draw Things**, **Issue Receipt**, **Sync History**. Waits in the same way.
- **Debug Logging** now also reaches the server: switching it while the server runs restarts the server with or without `--debug` (before, only the log file was opened or closed).

---

## [0.1.6] - 2026-12-06

### Fixed

- **Batch Count with a large reference image (for example a 4k PNG):** the runs stay one order. Before, the later runs were taken for pickups of the first, which added receipts to the history and removed runs from the queue. A run now joins an unfinished order up to 15 seconds after the answer to the previous run (was 3).

---

## [0.1.5] - 2026-12-03

### Changed

- **Status image:** when a finished video waits, the footer says how to get it ("Video np is ready for delivery: click 'Generate' to receive it.") instead of the generic hint about switching projects.
- **Finished images are delivered with the answer to a new job** (`Issue Receipt` on), in front of its receipt, which lists them as Delivered. Videos still wait for a pickup.

### Fixed

- **Images turned into a video:** the answer to a video request becomes a clip in the app, whatever it contains. Finished images are now held back for a video request (no longer delivered in front of the receipt of a new video job) and delivered to the next image request; the status image says so ("select an image model, then click 'Generate'").
- **Video delivered as single images:** the app files a delivery as a clip only when the request that fetches it is a video request. A video is now held back for any other request (for example the receipt of an image job on the canvas, with an image model selected) and delivered to the next video request; the status image says so ("select a video model, then click 'Generate'").
- **Queue Monitor preview window:** the preview of a running job is enlarged to the size of the result (it was only latent-sized), refreshes twice a second, and the window follows when the picture gets bigger, so the finished image no longer stays tiny.
- **Removed jobs:** a job that is cancelled and removed in the Queue Monitor no longer shows in the status overview (a cancelled job that is not removed still does).
- **Receipt:** shows the canvas of its own order, not that of an older order that is still running.
- **Sync History:** when the receipt of a job is gone before its pickup, the nodes are rebuilt from the job's request instead of being left as the app made them.
- **Sync History:** a node is rewritten only when it holds the exact picture that was just delivered (compared by pixels), so receipts and older media are never touched.

---

## [0.1.4] - 2026-12-02

### Fixed

- **Sync History, Issue Receipt off:** `status` shows a status image again instead of an empty reply.
- **Sync History:** corrected images carry the real generation time.
- **Sync History:** the newest images no longer show the prompt of an older sibling lineage. Takes effect after an app restart.

---

## [0.1.3] - 2026-11-20

### Added

- **Receipt with canvas:** for Image2Image and Image to Video orders, the receipt shows the canvas image behind it, as the previews do (needs the canvas pixels in the request).
- **More accurate time left:** correct step counts for Image2Image and hires fix, and from the second run of the same kind on, the time after the last step (long for videos) is included. A model download shows its percentage.

### Changed

- **Videos are delivered one per pickup,** so several finished videos no longer end up in one long clip. No receipt is appended after a video.
- Queue Monitor: a click on a job's preview or icon brings an already open preview window to the front.

### Fixed

- **Queue Draw Things:** a text2image or text2video order with the same parameters and **another seed** is a new job now (before, three receipts led to one generation). A recognised receipt is always a pickup.

---

## [0.1.2] - 2026-11-19

### Changed

- Queue Monitor: the details overlay of a job is no longer triggered over the `…` button, and it closes when the pointer moves onto it.

### Fixed

- **Queue Draw Things:** a request whose only difference is an image that feeds the generation is a new job now: a moodboard image or its weight, the mask, the canvas image (Image2Image, edit, image to video), or a control image. Before, it was taken for a repeat of the job that was already in the queue. A moodboard or mask change always counts. The canvas image (and controls the app may make from it) count only if nothing was delivered to the client since its previous request, because the app puts the image it received last on the canvas; the canvas image also only if its pixels are sent with the request.

---

## [0.1.1] - 2026-11-18

### Changed

- **Queue Draw Things** is a new menu item and is **off by default**. With it off, the Draw Things App is served by the proxy like the `draw-things-cli`: the call passes through unchanged, runs in the foreground, and the app receives the final result like from the original gRPC server. The job still appears in the Queue Monitor, where it can be cancelled and saved. Turn it on for the experimental queuing with receipts and status images.
  - With **Queue Draw Things** off, the proxy passes the output of the original gRPC server through **1:1**.
  - It neither reads nor writes any Draw Things project file.
- The menu is regrouped: **Use Proxy**, **Set Proxy Port…**, **Queue Monitor**, and **Empty Queue…** come first; **Queue Draw Things**, **Issue Receipt**, and **Sync History** follow in their own group. **Issue Receipt** and **Sync History** are only available while **Queue Draw Things** is on.
- **Issue Receipt** is on by default (it applies with **Queue Draw Things**).

---

## [0.1.0-rc3] - 2026-11-14 Revision 1

### Added

- Initial Pre-Release.

A lightweight macOS menu bar app that starts, stops, and monitors the Draw Things gRPC server (`gRPCServerCLI-macOS`) which is provided on the [draw-things-community releases page](https://github.com/drawthingsai/draw-things-community/releases).