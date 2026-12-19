# esp32-cam-cli-showcase

A 6-act USB-serial showcase, benchmark, and serial frame grabber for `esp32-cam`
requiring **no Wi-Fi or browser**:

1. **Hardware & SCCB Probe:** Reports architecture, sensor name, I2C address, and OV2640 `PID`/`VER`.
2. **Live Optical ASCII Art:** Captures a zero-copy `QQVGA GRAYSCALE` frame, renders a contrast-stretched `64x24` ASCII preview + 8-bin luminance histogram, and confirms the leased DMA `ByteArray` is neutered to length `0` on exit.
3. **Raw Pixel Inspection:** Reconfigures in place to `QVGA RGB565` (4-quadrant mean RGB) and `QQVGA YUV422` (mean Y/U/V).
4. **OV2640 ISP Sweep:** Exercises brightness (`-2`, `0`, `+2`), contrast (`-2`, `+2`), vertical flip, horizontal mirror, and internal color bars.
5. **Multi-Resolution JPEG Benchmark, Sustained Stream & PSRAM Burst:** Times 10-frame zero-copy bursts across `QQVGA..UXGA`, scales `VGA JPEG` quality `24 -> 12 -> 6`, streams 100 consecutive `VGA JPEG` frames, and measures how many `VGA JPEG` frames fit simultaneously in PSRAM (with a `512 KB` reserve).
6. **USB Serial Image Export (`EXPORT-SERIAL-FRAMES`):** Emits 6 Base64-framed images (`optical-vga.jpg`, `optical-flash-vga.jpg`, `optical-uxga.jpg`, `colorbar-vga.jpg`, `optical-qqvga-gray.png`, `colorbar-qqvga-rgb565.png`) decodable on the host via `tools/extract-frames.py`.

## Run & Extract Images

Edit `PINS` at the top of [`main.toit`](main.toit) if you are not using `PinConfig.AI-THINKER`, then run on ESP32 (with `esp32-spiram` / PSRAM) or ESP32-S3:

```bash
jag run main.toit | tee serial.log
python3 tools/extract-frames.py serial.log -o frames/
```

Set `EXPORT-SERIAL-FRAMES ::= false` in [`main.toit`](main.toit) to skip the Base64 serial export.

## Host Unit Tests

```bash
toit run --project-root . tests/showcase-test.toit
```

## Firmware

This demo needs a Toit firmware with `esp32.dvp` (ESP-IDF 6.1.1, `CONFIG_TOIT_ENABLE_DVP=y`; for the AI-Thinker ESP32-CAM use an `esp32-spiram` envelope). Most of that is not yet in an official Toit release. Which pull requests are required, how to build the firmware, and what to migrate once they are merged is tracked in [close2/toit-pending-changes](https://github.com/close2/toit-pending-changes).

## Dependencies

`esp32-cam` is pinned by `package.lock` to [close2/toit-cam](https://github.com/close2/toit-cam) `v0.1.0` (declared by URL in `package.yaml`; the package is not in the registry, so `toit pkg install` with a package name will not find it).
