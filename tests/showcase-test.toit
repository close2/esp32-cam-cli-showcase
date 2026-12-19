// Copyright (C) 2026 Toit contributors. All rights reserved.
// Use of this source code is governed by a Zero-Clause BSD license that can be
// found in the LICENSE file.

import encoding.base64
import expect show *

import ..src.inspector

main:
  test-grayscale-and-ascii
  test-rgb565-quadrants
  test-yuv422
  test-benchmark-row
  test-serial-frame-encoding
  print "showcase-test: PASS"

test-grayscale-and-ascii -> none:
  width := 16
  height := 8
  gray := ByteArray (width * height): | i |
    x := i % width
    (x * 255) / (width - 1)

  stats := analyze-grayscale gray width height
  expect-equals 16 stats.width
  expect-equals 8 stats.height
  expect-equals 0 stats.min-val
  expect-equals 255 stats.max-val
  expect (120 <= stats.mean <= 135)
  expect (stats.p10 < stats.p90)

  hist-sum := 0
  stats.histogram.do: hist-sum += it
  expect-equals (width * height) hist-sum

  ascii := render-ascii-frame gray width height --cols=16 --rows=4
  lines := ascii.split "\n"
  expect-equals 6 lines.size
  expect-equals "+----------------+" lines[0]
  expect-equals "+----------------+" lines[5]
  expect (lines[1].starts-with "|")
  expect (lines[1].ends-with "|")
  // Dark on left edge, bright on right edge.
  expect-equals ' ' lines[1][1]
  expect-equals '@' lines[1][16]

  hist-text := format-histogram stats --bar-width=10
  expect-equals 8 (hist-text.split "\n").size

test-rgb565-quadrants -> none:
  width := 4
  height := 4
  // TL=red (0xF800), TR=green (0x07E0), BL=blue (0x001F), BR=white (0xFFFF).
  buf := ByteArray (width * height * 2)
  height.repeat: | y |
    width.repeat: | x |
      color := 0xFFFF
      if y < 2 and x < 2: color = 0xF800
      else if y < 2 and x >= 2: color = 0x07E0
      else if y >= 2 and x < 2: color = 0x001F
      idx := (y * width + x) * 2
      buf[idx] = (color >> 8) & 0xff
      buf[idx + 1] = color & 0xff

  quads := analyze-rgb565-quadrants buf width height
  expect-equals 4 quads.size
  expect-equals "TL" quads[0]["quadrant"]
  expect-equals 255 quads[0]["r"]
  expect-equals 0 quads[0]["g"]
  expect-equals 0 quads[0]["b"]

  expect-equals "TR" quads[1]["quadrant"]
  expect-equals 0 quads[1]["r"]
  expect-equals 255 quads[1]["g"]
  expect-equals 0 quads[1]["b"]

  expect-equals "BL" quads[2]["quadrant"]
  expect-equals 0 quads[2]["r"]
  expect-equals 0 quads[2]["g"]
  expect-equals 255 quads[2]["b"]

  expect-equals "BR" quads[3]["quadrant"]
  expect-equals 255 quads[3]["r"]
  expect-equals 255 quads[3]["g"]
  expect-equals 255 quads[3]["b"]

test-yuv422 -> none:
  width := 4
  height := 2
  // Macro-pixel: Y0=100, U=120, Y1=140, V=160 -> mean Y=120, U=120, V=160.
  buf := ByteArray (width * height * 2)
  ((width * height) / 2).repeat: | m |
    idx := m * 4
    buf[idx] = 100
    buf[idx + 1] = 120
    buf[idx + 2] = 140
    buf[idx + 3] = 160

  yuv := analyze-yuv422 buf width height
  expect-equals 120 yuv["y"]
  expect-equals 120 yuv["u"]
  expect-equals 160 yuv["v"]

test-benchmark-row -> none:
  // VGA (640x480, raw=614400 B), 10 frames * 12000 B in 1_000_000 us = 10.0 fps.
  row := format-benchmark-row "VGA" 640 480 10 120_000 1_000_000 0
  expect (row.contains "VGA")
  expect (row.contains "640x480")
  expect (row.contains "12000 B")
  expect (row.contains "51.2x")
  expect (row.contains "10.0")
  expect (row.contains "drop=0")

test-serial-frame-encoding -> none:
  payload := ByteArray 130: (it * 7 + 11) & 0xff
  lines := []
  encode-serial-frame "sample.bin" "jpeg" 16 8 payload: | line/string |
    lines.add line
  expect-equals "[FRAME_BEGIN sample.bin jpeg 16 8 130]" lines.first
  expect-equals "[FRAME_END sample.bin]" lines.last
  // 130 bytes = 57 + 57 + 16 -> 3 Base64 lines.
  expect-equals 5 lines.size
  b64 := lines[1..lines.size - 1].join ""
  decoded := base64.decode b64
  expect-equals payload decoded
