---
name: Peel
description: Native macOS archiver with a desk-paper ground and one amber seal band.
colors:
  paper: "#F3F0E8"
  paper-raised: "#F9F7F2"
  ink: "#2A2C28"
  ink-secondary: "#554E48"
  tape: "#E8B038"
  tape-ink: "#3A2A0C"
  done: "#376549"
  warning: "#9E4925"
typography:
  headline:
    fontFamily: "SF Pro, system-ui, sans-serif"
    fontSize: "16px"
    fontWeight: 600
  body:
    fontFamily: "SF Pro, system-ui, sans-serif"
    fontSize: "13px"
    fontWeight: 400
  label:
    fontFamily: "SF Pro, system-ui, sans-serif"
    fontSize: "12px"
    fontWeight: 600
  seal:
    fontFamily: "SF Pro, system-ui, sans-serif"
    fontSize: "12px"
    fontWeight: 600
rounded:
  well: "10px"
  seal: "6px"
spacing:
  window: "18px"
  drop-window: "14px"
  option: "16px"
components:
  seal-band:
    backgroundColor: "{colors.tape}"
    textColor: "{colors.tape-ink}"
    rounded: "{rounded.seal}"
    padding: "9px"
  drop-well:
    backgroundColor: "{colors.paper-raised}"
    textColor: "{colors.ink}"
    rounded: "{rounded.well}"
    padding: "28px"
---

# Design System: Peel

## Overview

**Creative North Star: "Packing-tape Desk"**

Peel is a daylight desk utility. The window ground is warm paper, the type is graphite, and one amber tape band states the seal: format, password, and volume. The drop well is the job. Options sit beside it on the main window and stay compact on the floating drop window.

The old illustrated archive badge, custom traffic lights, and tiny footer metadata are gone. Native macOS window chrome, menus, fields, and buttons carry the controls.

**Key Characteristics:**
- Warm paper ground with a raised drop well
- One amber seal band as the only strong color
- System sans at readable sizes
- Split main window; compact drop window; native settings form

## Colors

Paper and ink do the reading. Amber is reserved for the seal and the targeted drop state. Green marks a finished result. A warm warning tone marks Trash-after-compress and split validation.

### Primary
- **Packing tape** (#E8B038): seal band fill, and a wash behind a targeted drop well.

### Neutral
- **Desk paper** (#F3F0E8): window ground.
- **Raised paper** (#F9F7F2): drop well fill.
- **Graphite** (#2A2C28): primary text.
- **Secondary graphite** (#554E48): notes and empty result copy.

### Named Rules
**The One Seal Rule.** Amber appears on the seal band and the drop-target wash. It is not a general accent for buttons or headings.

## Typography

**Body Font:** SF Pro / the macOS system sans.

Drop instructions are 16px semibold on the main window and 14px on the drop window. Labels are 12px semibold. Notes are 11px. No display face.

## Layout

The main window is a split: drop well, seal, and result on the left; Format, Password, and Split on the right, with a hairline divider. Minimum size is 680×420. The drop window is a fixed 360×280 content panel. Settings is a grouped form about 520pt wide.

## Elevation & Depth

Windows use the system shadow. Surfaces are flat tonal layers: paper, raised well, tape. No custom drop shadows inside the window.

## Shapes

The drop well uses a 10pt continuous corner and a dashed rule until a drag targets it. The seal uses a 6pt corner. Controls stay native.

## Components

### Seal band
Three equal parts: format or busy headline, password state or live size, volume state. Dark ink on amber. This is the signature.

### Drop well
Centered instruction, Choose Files, dashed border at rest, solid amber-ink border when targeted.

### Options
Native picker, secure field with a show/hide control, and split field plus unit. Notes sit under the control they explain.

### Settings
Grouped form. Automatic drop action is explained in one caption.

## Do's and Don'ts

- Do keep the seal band as the live summary of format, password, and split.
- Do use native window chrome and controls.
- Don't restore the illustrated archive badge or custom traffic lights.
- Don't put engine version or "dock drop ready" in the working surface.
- Don't use amber for ordinary buttons.
