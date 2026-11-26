---
name: Moting
description: A native macOS workspace for local meeting transcripts and live Chinese translation.
colors:
  primary: "#2864D7"
  primary-dark: "#8BB8FF"
  canvas: "#FCFDFE"
  canvas-dark: "#121820"
  chrome: "#F0F3F7"
  chrome-dark: "#19212C"
  caption-bg: "#121C2A"
  caption-accent: "#A5C9FF"
  warning: "#9C4F00"
  warning-dark: "#FFBF69"
typography:
  title:
    fontFamily: "system-ui"
    fontSize: "28pt"
    fontWeight: 600
  caption:
    fontFamily: "system-ui"
    fontSize: "18pt"
    fontWeight: 500
  source:
    fontFamily: "system-ui"
    fontSize: "12pt"
rounded:
  card: "10pt"
  control: "7pt"
  panel: "16pt"
spacing:
  compact: "6pt"
  related: "12pt"
  inset: "18pt"
  section: "20pt"
---

## Overview

A restrained native Mac utility. The meeting transcript remains the reading surface; the floating panel prioritizes translated Chinese while the user listens. Preserve existing navigation, playback, recording and summary behavior.

## Colors

`App/Moting/UI/Theme.swift` owns colors. Blue identifies selection and translation controls. Red stays reserved for recording and stopping. Speaker colors retain their existing meaning. Both system appearances are supported; the floating caption panel intentionally stays dark to sit over other apps.

## Typography

Use the system font. Titles are 28pt semibold, Chinese captions 18pt medium, source text 12pt, and statuses 11pt. Do not dim provisional captions below readable contrast. Monospaced digits are for timers; monospace is for copyable terminal commands only.

## Layout

Use a 250–380pt meeting sidebar. Settings use a 230pt sidebar and a flexible content area. The caption panel opens at 520 × 440pt, with a minimum size of 360 × 300pt while expanded and recording. Separate recording status, translation controls, caption content and recording actions. Keep 18–20pt horizontal insets.

## Elevation & Depth

Use solid tonal surfaces and subtle separators. Retain the existing macOS floating-window shadow; do not add decorative glass or gradients. Existing caption edge fades are functional scrolling treatments.

## Shapes

Use the existing 7pt control and 10pt card radii. Floating captions use a 16pt radius. Controls remain native SwiftUI buttons, switches and pickers with SF Symbols.

## Components

Chinese translation is primary, with optional smaller English underneath. Show original text whenever translation is unavailable. Show real translation progress and recovery controls; never fabricate a latency or connection status. A translation failure must not stop recording or replace stored source transcripts.

## Do's and Don'ts

Do preserve keyboard access, readable contrast, full-screen behavior and light/dark settings. Do keep network/model details in settings. Do not use custom decorative motion, change the database for UI polish, or send live captions to the summary provider.
