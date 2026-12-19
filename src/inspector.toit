// Copyright (C) 2026 Toit contributors. All rights reserved.
// Use of this source code is governed by a Zero-Clause BSD license that can be
// found in the LICENSE file.

/**
In-place frame inspection and formatting helpers for `esp32-cam-cli-showcase`.

Every analyzer reads directly from leased DMA frame buffers without copying
pixel arrays onto the Toit heap.
*/

import encoding.base64

ASCII-RAMP ::= " .:-=+*#%@"

/** Summary luminance statistics for an 8-bit grayscale frame. */
class LumaStats:
  width/int ::= ?
  height/int ::= ?
  min-val/int ::= ?
  max-val/int ::= ?
  mean/int ::= ?
  p10/int ::= ?
  p90/int ::= ?
  histogram/List ::= ?

  constructor .width .height .min-val .max-val .mean .p10 .p90 .histogram:

/**
Computes single-pass luminance statistics and an 8-bin exposure histogram
directly from an 8-bit grayscale $bytes buffer (`width * height` bytes).
*/
analyze-grayscale bytes/ByteArray width/int height/int -> LumaStats:
  expected := width * height
  if width <= 0 or height <= 0 or bytes.size < expected:
    throw "INVALID_ARGUMENT"

  counts := List 256: 0
  sum := 0
  min-val := 255
  max-val := 0
  expected.repeat: | i |
    v := bytes[i]
    counts[v] = counts[v] + 1
    sum += v
    if v < min-val: min-val = v
    if v > max-val: max-val = v

  p10-target := expected / 10
  p90-target := (expected * 9) / 10
  cumulative := 0
  p10 := min-val
  p90 := max-val
  found-p10 := false
  found-p90 := false
  256.repeat: | v |
    cumulative += counts[v]
    if not found-p10 and cumulative >= p10-target:
      p10 = v
      found-p10 = true
    if not found-p90 and cumulative >= p90-target:
      p90 = v
      found-p90 = true

  hist8 := List 8: 0
  256.repeat: | v |
    bin := v >> 5
    hist8[bin] = hist8[bin] + counts[v]

  mean := sum / expected
  return LumaStats width height min-val max-val mean p10 p90 hist8

/**
Renders an 8-bit grayscale frame as contrast-stretched ASCII art framed in a
box border. Reads directly from $bytes without copying the frame buffer.
*/
render-ascii-frame bytes/ByteArray width/int height/int --cols/int=64 --rows/int=24 -> string:
  if cols <= 0 or rows <= 0 or width <= 0 or height <= 0 or bytes.size < width * height:
    throw "INVALID_ARGUMENT"

  stats := analyze-grayscale bytes width height
  low := stats.p10
  span := stats.p90 - stats.p10
  if span < 16:
    low = stats.min-val
    span = max 1 (stats.max-val - stats.min-val)

  ramp-max := ASCII-RAMP.size - 1
  border := "+" + ("-" * cols) + "+"
  lines := [border]

  rows.repeat: | r |
    y0 := (r * height) / rows
    y1 := max (y0 + 1) (((r + 1) * height) / rows)
    row-chars := ByteArray cols
    cols.repeat: | c |
      x0 := (c * width) / cols
      x1 := max (x0 + 1) (((c + 1) * width) / cols)
      sum := 0
      n := 0
      for y := y0; y < y1; y++:
        row-off := y * width
        for x := x0; x < x1; x++:
          sum += bytes[row-off + x]
          n++
      avg := sum / n
      scaled := ((avg - low) * ramp-max) / span
      if scaled < 0: scaled = 0
      if scaled > ramp-max: scaled = ramp-max
      row-chars[c] = ASCII-RAMP[scaled]
    lines.add "|$row-chars.to-string|"

  lines.add border
  return lines.join "\n"

/** Formats an 8-bin luminance histogram as a compact ASCII bar line. */
format-histogram stats/LumaStats --bar-width/int=24 -> string:
  total := max 1 (stats.width * stats.height)
  peak := 1
  stats.histogram.do: | c/int |
    if c > peak: peak = c
  lines := []
  8.repeat: | bin |
    count := stats.histogram[bin]
    pct := (count * 100) / total
    filled := (count * bar-width) / peak
    lo := bin * 32
    hi := lo + 31
    label := "$(pad-left_ lo 3)-$(pad-left_ hi 3)"
    bar := ("#" * filled) + (" " * (bar-width - filled))
    lines.add "  $label |$bar| $(pad-left_ pct 3)%"
  return lines.join "\n"

/**
Computes mean 8-bit `(R, G, B)` values for the four quadrants (`TL`, `TR`, `BL`,
`BR`) of a big-endian `RGB565` frame in-place.
*/
analyze-rgb565-quadrants bytes/ByteArray width/int height/int -> List:
  expected := width * height * 2
  if width < 2 or height < 2 or bytes.size < expected:
    throw "INVALID_ARGUMENT"

  half-w := width / 2
  half-h := height / 2
  sums-r := List 4: 0
  sums-g := List 4: 0
  sums-b := List 4: 0
  counts := List 4: 0

  height.repeat: | y |
    q-row := y < half-h ? 0 : 2
    row-off := y * width * 2
    width.repeat: | x |
      q := q-row + (x < half-w ? 0 : 1)
      idx := row-off + x * 2
      word := (bytes[idx] << 8) | bytes[idx + 1]
      r5 := (word >> 11) & 0x1f
      g6 := (word >> 5) & 0x3f
      b5 := word & 0x1f
      sums-r[q] = sums-r[q] + ((r5 * 255) / 31)
      sums-g[q] = sums-g[q] + ((g6 * 255) / 63)
      sums-b[q] = sums-b[q] + ((b5 * 255) / 31)
      counts[q] = counts[q] + 1

  names := ["TL", "TR", "BL", "BR"]
  result := []
  4.repeat: | q |
    n := max 1 counts[q]
    result.add {
      "quadrant": names[q],
      "r": sums-r[q] / n,
      "g": sums-g[q] / n,
      "b": sums-b[q] / n,
    }
  return result

/**
Computes mean `Y`, `U`, and `V` values from a packed `YUV422` (`Y0 U Y1 V`)
frame in-place.
*/
analyze-yuv422 bytes/ByteArray width/int height/int -> Map:
  expected := width * height * 2
  if width < 2 or height <= 0 or (width & 1) != 0 or bytes.size < expected:
    throw "INVALID_ARGUMENT"

  sum-y := 0
  sum-u := 0
  sum-v := 0
  macro-pixels := (width * height) / 2
  macro-pixels.repeat: | m |
    idx := m * 4
    sum-y += bytes[idx] + bytes[idx + 2]
    sum-u += bytes[idx + 1]
    sum-v += bytes[idx + 3]

  return {
    "y": sum-y / (macro-pixels * 2),
    "u": sum-u / macro-pixels,
    "v": sum-v / macro-pixels,
  }

/** Formats one fixed-width row of the multi-resolution JPEG benchmark table. */
format-benchmark-row
    name/string
    width/int
    height/int
    frames/int
    total-bytes/int
    elapsed-us/int
    dropped/int -> string:
  safe-frames := max 1 frames
  safe-elapsed := max 1 elapsed-us
  avg-bytes := total-bytes / safe-frames
  raw-bytes := width * height * 2
  ratio-x10 := (raw-bytes * 10) / (max 1 avg-bytes)
  fps-x10 := (frames * 10_000_000) / safe-elapsed
  kbps := (total-bytes * 1_000_000) / (safe-elapsed * 1024)
  res := "$(width)x$height"
  return "$(pad-right_ name 6) $(pad-right_ res 10) $(pad-left_ avg-bytes 8) B  $(format-tenths_ ratio-x10 5)x  $(format-tenths_ fps-x10 5)  $(pad-left_ kbps 6) KB/s  drop=$dropped"

pad-left_ value/any width/int -> string:
  s := "$value"
  if s.size >= width: return s
  return (" " * (width - s.size)) + s

pad-right_ value/any width/int -> string:
  s := "$value"
  if s.size >= width: return s
  return s + (" " * (width - s.size))

format-tenths_ tenths/int width/int -> string:
  whole := tenths / 10
  frac := (tenths % 10).abs
  return pad-left_ "$whole.$frac" width

/**
Formats a single frame as Base64 lines wrapped in `[FRAME_BEGIN ...]` /
`[FRAME_END ...]` markers so host scripts can reconstruct `.jpg` and `.png`
files directly from USB serial output.

Copies 57-byte slices (76 Base64 characters per line) through a reusable
scratch buffer so it works safely on zero-copy leased DMA frame views.
*/
encode-serial-frame
    name/string
    format-tag/string
    width/int
    height/int
    bytes/ByteArray
    [line-sink] -> none:
  line-sink.call "[FRAME_BEGIN $name $format-tag $width $height $bytes.size]"
  chunk := ByteArray 57
  off := 0
  while off < bytes.size:
    end := min bytes.size (off + 57)
    len := end - off
    if len == 57:
      chunk.replace 0 bytes off end
      line-sink.call (base64.encode chunk)
    else:
      tail := ByteArray len
      tail.replace 0 bytes off end
      line-sink.call (base64.encode tail)
    off = end
  line-sink.call "[FRAME_END $name]"

/** Emits a framed Base64 image directly over stdout (USB serial). */
emit-serial-frame
    name/string
    format-tag/string
    width/int
    height/int
    bytes/ByteArray -> none:
  encode-serial-frame name format-tag width height bytes: | line/string |
    print line
