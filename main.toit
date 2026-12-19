// Copyright (C) 2026 Toit contributors. All rights reserved.
// Use of this source code is governed by a Zero-Clause BSD license that can be
// found in the LICENSE file.

/**
6-act USB-serial showcase for `esp32-cam` (no Wi-Fi or browser required):

1. Hardware & SCCB sensor probe (`PID` / `VER`).
2. Zero-copy live `QQVGA GRAYSCALE` optical ASCII art photograph + exposure
   histogram + post-block DMA buffer neutering proof.
3. Zero-copy raw `RGB565` quadrant color analysis and `YUV422` mean `(Y, U, V)`.
4. Live OV2640 ISP sweep (brightness, contrast, flip, mirror, color bars).
5. Multi-resolution zero-copy JPEG throughput benchmark (`QQVGA`..`UXGA`),
   dynamic `set-jpeg-quality` buffer scaling (`24` -> `12` -> `6`), sustained
   100-frame zero-copy stream, and live 4 MB PSRAM burst capacity test.
6. Optional USB serial image export (`EXPORT-SERIAL-FRAMES`) decodable on the
   host with `tools/extract-frames.py`.
*/

import system

import esp32-cam show *

import .src.inspector

// Select the preset matching your board:
PINS ::= PinConfig.AI-THINKER
// PINS ::= PinConfig.XIAO-ESP32S3
// PINS ::= PinConfig.ESP32S3-EYE
// PINS ::= PinConfig.FREENOVE-ESP32S3
// PINS ::= PinConfig.WROVER-KIT

BENCH-FRAMES ::= 10
SUSTAINED-FRAMES ::= 100
MAX-BURST ::= 450
RESERVE-BYTES ::= 512 * 1024
EXPORT-SERIAL-FRAMES ::= true

main:
  print "================================================================"
  print "  esp32-cam CLI Showcase"
  print "================================================================"

  camera := Camera
      --pins=PINS
      --frame-size=FRAMESIZE-QQVGA
      --format=PIXEL-FORMAT-GRAYSCALE
      --buffer-count=2
      --grab-latest=true
  try:
    act-1-probe camera
    camera.start
    act-2-ascii-capture camera
    act-3-raw-formats camera
    act-4-isp-sweep camera
    act-5-jpeg-benchmark camera
    if EXPORT-SERIAL-FRAMES:
      act-6-export-images camera
    print "\n[DEMO] CLI showcase complete."
  finally:
    camera.close

act-1-probe camera/Camera -> none:
  print "\n--- Act 1: Hardware & SCCB Probe ---"
  print "Architecture : $system.architecture"
  print "Sensor       : $camera.sensor.name (I2C 0x$(camera.sensor.i2c-address.to-string --radix=16))"
  if camera.sensor is Ov2640:
    ov := camera.sensor as Ov2640
    print "OV2640 ID    : PID=0x$(ov.product-id.to-string --radix=16) VER=0x$(ov.version.to-string --radix=16)"

act-2-ascii-capture camera/Camera -> none:
  print "\n--- Act 2: Live Optical ASCII Art (Zero-Copy QQVGA Grayscale) ---"
  leased-ref/ByteArray? := null
  stats/LumaStats? := null
  ascii/string := ""
  ts-us := 0
  leased-size := 0

  camera.capture: | frame/Frame |
    leased-ref = frame.bytes
    leased-size = frame.bytes.size
    ts-us = frame.timestamp-us
    stats = analyze-grayscale frame.bytes frame.width frame.height
    ascii = render-ascii-frame frame.bytes frame.width frame.height --cols=64 --rows=24

  neutered-size := leased-ref ? leased-ref.size : -1
  print "Frame size   : $leased-size B (post-block view size=$neutered-size B, zero-copy neutered=$(neutered-size == 0))"
  print "Timestamp    : $ts-us us"
  print "Exposure     : min=$stats.min-val p10=$stats.p10 mean=$stats.mean p90=$stats.p90 max=$stats.max-val"
  print ascii
  print "Luminance Histogram:"
  print (format-histogram stats)

act-3-raw-formats camera/Camera -> none:
  print "\n--- Act 3: Raw Pixel Formats (In-Place RGB565 & YUV422) ---"

  camera.reconfigure
      --frame-size=FRAMESIZE-QVGA
      --format=PIXEL-FORMAT-RGB565
      --buffer-count=1
  camera.capture: | frame/Frame |
    quads := analyze-rgb565-quadrants frame.bytes frame.width frame.height
    print "RGB565 $(frame.width)x$frame.height ($frame.bytes.size B):"
    quads.do: | q/Map |
      print "  $(q["quadrant"]): R=$(q["r"]) G=$(q["g"]) B=$(q["b"])"

  camera.reconfigure
      --frame-size=FRAMESIZE-QQVGA
      --format=PIXEL-FORMAT-YUV422
      --buffer-count=1
  camera.capture: | frame/Frame |
    yuv := analyze-yuv422 frame.bytes frame.width frame.height
    print "YUV422 $(frame.width)x$frame.height ($frame.bytes.size B): Y=$(yuv["y"]) U=$(yuv["u"]) V=$(yuv["v"])"

act-4-isp-sweep camera/Camera -> none:
  print "\n--- Act 4: OV2640 ISP & Effects Sweep (QVGA Grayscale) ---"
  camera.reconfigure
      --frame-size=FRAMESIZE-QVGA
      --format=PIXEL-FORMAT-GRAYSCALE
      --buffer-count=2
  sensor := camera.sensor

  [-2, 0, 2].do: | b |
    sensor.set-brightness b
    stats := sample-luma_ camera --discard=2
    print "  brightness=$b  -> min=$stats.min-val mean=$stats.mean max=$stats.max-val"

  sensor.set-brightness 0
  [-2, 2].do: | c |
    sensor.set-contrast c
    stats := sample-luma_ camera --discard=2
    print "  contrast=$c    -> min=$stats.min-val mean=$stats.mean max=$stats.max-val"

  sensor.set-contrast 0
  sensor.set-vertical-flip true
  flip-stats := sample-luma_ camera --discard=2
  print "  vflip=true     -> min=$flip-stats.min-val mean=$flip-stats.mean max=$flip-stats.max-val"
  sensor.set-vertical-flip false

  sensor.set-horizontal-mirror true
  mirror-stats := sample-luma_ camera --discard=2
  print "  hmirror=true   -> min=$mirror-stats.min-val mean=$mirror-stats.mean max=$mirror-stats.max-val"
  sensor.set-horizontal-mirror false

  sensor.set-colorbar true
  cb-stats := sample-luma_ camera --discard=2
  cb-ascii := ""
  camera.capture: | frame/Frame |
    cb-ascii = render-ascii-frame frame.bytes frame.width frame.height --cols=48 --rows=6
  print "  colorbar=true  -> min=$cb-stats.min-val mean=$cb-stats.mean max=$cb-stats.max-val"
  print cb-ascii
  sensor.set-colorbar false
  sensor.set-saturation 0

sample-luma_ camera/Camera --discard/int=1 -> LumaStats:
  discard.repeat:
    camera.capture: | _ | null
  result/LumaStats? := null
  camera.capture: | frame/Frame |
    result = analyze-grayscale frame.bytes frame.width frame.height
  return result

act-5-jpeg-benchmark camera/Camera -> none:
  print "\n--- Act 5: Multi-Resolution Zero-Copy JPEG Benchmark ($BENCH-FRAMES frames each) ---"
  print "Name   Res        Avg Size   Ratio    FPS   Throughput    Drops"
  print "------ ---------- ---------- -------  ----- -----------  ------"

  sizes := [
    FRAMESIZE-QQVGA,
    FRAMESIZE-QVGA,
    FRAMESIZE-VGA,
    FRAMESIZE-SVGA,
    FRAMESIZE-XGA,
    FRAMESIZE-UXGA,
  ]

  sizes.do: | fs/FrameSize |
    err := catch:
      camera.reconfigure
          --frame-size=fs
          --format=PIXEL-FORMAT-JPEG
          --jpeg-quality=12
          --buffer-count=2
          --grab-latest=true
      // Warm up sensor pipeline before timing.
      camera.capture: | _ | null
      dropped-before := camera.dropped-frames
      total-bytes := 0
      start-us := Time.monotonic-us
      BENCH-FRAMES.repeat:
        camera.capture: | frame/Frame |
          total-bytes += frame.bytes.size
      elapsed-us := Time.monotonic-us - start-us
      dropped-delta := camera.dropped-frames - dropped-before
      print (format-benchmark-row fs.name fs.width fs.height BENCH-FRAMES total-bytes elapsed-us dropped-delta)
    if err != null:
      print "$(fs.name) ($(fs.width)x$fs.height): SKIP ($err)"

  print "\n--- Dynamic JPEG Quality Scaling (VGA) ---"
  camera.reconfigure
      --frame-size=FRAMESIZE-VGA
      --format=PIXEL-FORMAT-JPEG
      --jpeg-quality=24
      --buffer-count=2
      --grab-latest=true
  [24, 12, 6].do: | q |
    camera.set-jpeg-quality q
    // Discard two frames so new quantization factor takes effect.
    2.repeat: camera.capture: | _ | null
    size := 0
    camera.capture: | frame/Frame |
      size = frame.bytes.size
    print "  quality=$q -> $size bytes (camera.jpeg-quality=$camera.jpeg-quality)"

  print "\n--- Sustained Zero-Copy Streaming ($SUSTAINED-FRAMES VGA JPEG frames, q=12) ---"
  camera.set-jpeg-quality 12
  2.repeat: camera.capture: | _ | null
  stats-before := system.process-stats --gc=true
  free-stream-start := stats-before[system.STATS-INDEX-SYSTEM-FREE-MEMORY]
  drops-before := camera.dropped-frames
  stream-bytes := 0
  stream-t0 := Time.monotonic-us
  SUSTAINED-FRAMES.repeat:
    camera.capture: | frame/Frame |
      stream-bytes += frame.bytes.size
  stream-us := max 1 (Time.monotonic-us - stream-t0)
  stats-after := system.process-stats --gc=true
  free-stream-end := stats-after[system.STATS-INDEX-SYSTEM-FREE-MEMORY]
  stream-fps-x10 := (SUSTAINED-FRAMES * 10_000_000) / stream-us
  print "  frames=$SUSTAINED-FRAMES elapsed=$(stream-us / 1000) ms fps=$(stream-fps-x10 / 10).$(stream-fps-x10 % 10) total=$stream-bytes B drops=$(camera.dropped-frames - drops-before) free_delta=$(free-stream-end - free-stream-start) B"

  print "\n--- In-RAM PSRAM Burst Capacity (VGA JPEG q=12, reserve=$(RESERVE-BYTES / 1024) KB) ---"
  free-before := (system.process-stats --gc=true)[system.STATS-INDEX-SYSTEM-FREE-MEMORY]
  free-low := free-before
  burst := []
  stats-list := List 11
  burst-bytes := 0
  burst-drops-before := camera.dropped-frames
  burst-t0 := Time.monotonic-us
  burst-err := catch:
    while burst.size < MAX-BURST:
      cur-free := (system.process-stats stats-list)[system.STATS-INDEX-SYSTEM-FREE-MEMORY]
      if cur-free <= RESERVE-BYTES:
        break
      if cur-free < free-low: free-low = cur-free
      camera.capture: | frame/Frame |
        copy := frame.bytes.copy
        burst.add copy
        burst-bytes += copy.size
  burst-us := max 1 (Time.monotonic-us - burst-t0)
  burst-count := burst.size
  burst-drops := camera.dropped-frames - burst-drops-before
  burst-fps-x10 := (burst-count * 10_000_000) / burst-us
  burst-mb-x100 := (burst-bytes * 100) / (1024 * 1024)
  burst.clear
  free-after := (system.process-stats --gc=true)[system.STATS-INDEX-SYSTEM-FREE-MEMORY]
  mb-frac := (burst-mb-x100 % 100)
  mb-frac-str := mb-frac < 10 ? "0$mb-frac" : "$mb-frac"
  err-note := burst-err != null ? " stopped_on=$burst-err" : ""
  print "  buffered=$burst-count frames ($(burst-mb-x100 / 100).$mb-frac-str MB, $burst-bytes B) in $(burst-us / 1000) ms ($(burst-fps-x10 / 10).$(burst-fps-x10 % 10) fps, drops=$burst-drops)$err-note"
  print "  free_before=$(free-before / 1024) KB free_low=$(free-low / 1024) KB free_after_gc=$(free-after / 1024) KB"

act-6-export-images camera/Camera -> none:
  print "\n--- Act 6: Exporting 6 Real Frames Over USB Serial ---"

  // 1. Optical VGA JPEG (ambient light).
  camera.reconfigure
      --frame-size=FRAMESIZE-VGA
      --format=PIXEL-FORMAT-JPEG
      --jpeg-quality=10
      --buffer-count=2
      --grab-latest=true
  2.repeat: camera.capture: | _ | null
  camera.capture: | frame/Frame |
    emit-serial-frame "optical-vga.jpg" "jpeg" frame.width frame.height frame.bytes

  // 2. Optical VGA JPEG with onboard flash LED illumination.
  flash-err := catch: camera.set-flash-led true
  if flash-err == "UNSUPPORTED":
    print "[FRAME_SKIP optical-flash-vga.jpg UNSUPPORTED]"
  else if flash-err != null:
    throw flash-err
  else:
    try:
      sleep --ms=120
      3.repeat: camera.capture: | _ | null
      camera.capture: | frame/Frame |
        emit-serial-frame "optical-flash-vga.jpg" "jpeg" frame.width frame.height frame.bytes
    finally:
      catch: camera.set-flash-led false

  // 3. Full 2 MP UXGA JPEG.
  uxga-err := catch:
    camera.reconfigure
        --frame-size=FRAMESIZE-UXGA
        --format=PIXEL-FORMAT-JPEG
        --jpeg-quality=12
        --buffer-count=2
        --grab-latest=true
    2.repeat: camera.capture: | _ | null
    camera.capture: | frame/Frame |
      emit-serial-frame "optical-uxga.jpg" "jpeg" frame.width frame.height frame.bytes
  if uxga-err != null:
    print "[FRAME_SKIP optical-uxga.jpg $uxga-err]"

  // 4. Deterministic OV2640 color-bar VGA JPEG.
  camera.reconfigure
      --frame-size=FRAMESIZE-VGA
      --format=PIXEL-FORMAT-JPEG
      --jpeg-quality=10
      --buffer-count=2
      --grab-latest=true
  try:
    camera.sensor.set-colorbar true
    2.repeat: camera.capture: | _ | null
    camera.capture: | frame/Frame |
      emit-serial-frame "colorbar-vga.jpg" "jpeg" frame.width frame.height frame.bytes
  finally:
    camera.sensor.set-colorbar false

  // 5. Raw 8-bit grayscale QQVGA frame.
  camera.reconfigure
      --frame-size=FRAMESIZE-QQVGA
      --format=PIXEL-FORMAT-GRAYSCALE
      --buffer-count=2
      --grab-latest=true
  2.repeat: camera.capture: | _ | null
  camera.capture: | frame/Frame |
    emit-serial-frame "optical-qqvga-gray.png" "gray8" frame.width frame.height frame.bytes

  // 6. Raw 16-bit big-endian RGB565 QQVGA color bars.
  camera.reconfigure
      --frame-size=FRAMESIZE-QQVGA
      --format=PIXEL-FORMAT-RGB565
      --buffer-count=1
      --grab-latest=true
  try:
    camera.sensor.set-colorbar true
    2.repeat: camera.capture: | _ | null
    camera.capture: | frame/Frame |
      emit-serial-frame "colorbar-qqvga-rgb565.png" "rgb565be" frame.width frame.height frame.bytes
  finally:
    camera.sensor.set-colorbar false
