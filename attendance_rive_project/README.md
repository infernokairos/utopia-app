# Utopia Attendance • Interactive Rive UI System

A dedicated, creative, and minimal **Rive UI animation project** designed specifically for **Utopia App's Attendance Screen**.

---

## 🌟 Concept & Philosophy: "Living Liquid Vessel"

In university life, attendance is high-stakes: dipping below 75% triggers condonation fines or detention. Utopia's existing attendance screen provides raw metrics and physics-based motion. This Rive project reimagines the experience into an **expressive, tactile, minimal state-machine-driven UI**.

### Core Tenets
1. **Physical Fluid Metaphor**: The student's attendance percentage is represented by an organic liquid volume resting in a glassmorphic vessel.
2. **Device & Pointer Inertia**: Real-time spring-mass physics ($F = -k \cdot x - c \cdot v$) causes the fluid to slosh naturally as users drag or tilt their device.
3. **Contextual Actionability**: Instead of just showing numbers, it immediately computes and displays safe bunks unlocked or classes required to recover to the 75% line.
4. **Emotional Feedback (Micro-Mascot)**:
   - **Zen Smile** (>75%): Peaceful, floating bubbles.
   - **Cautious Gaze** (65%–75%): Amber warning, attentive alert.
   - **Anxious Sweat** (<65%): Crimson alert, agitated surface tension.

---

## 📁 Project Structure

```
attendance_rive_project/
├── index.html                   # Interactive live showcase web app
├── styles.css                   # Glassmorphic, modern CSS design system
├── rive_engine.js               # Full Rive vector physics & state machine engine
├── app.js                       # UI controller, live sliders, & preset switcher
├── rive_attendance_spec.json    # Formal Rive project specification for Rive Studio
├── flutter_integration/
│   └── rive_attendance_hero.dart # Ready-to-use Flutter widget (Utopia compatible)
├── server.js                    # Local static server script
└── README.md                    # Documentation & architecture guide
```

---

## 🎨 Artboards & State Machine Design

### Artboard 1: `AttendanceHeroVessel` (380 × 280)
- **Primary Hero Visual**: Minimalist squircle glass vessel with dynamic multi-layer wave harmonics.
- **Dotted Benchmark Line**: Dotted meniscus marker indicating the 75% or 65% university cut-off.
- **Bubble Particle Field**: Buoyant micro-bubbles rising through the liquid matrix.
- **State Machine: `SM_AttendanceHero`**:
  - `AttendancePct` (Number: 0 – 100)
  - `TargetPct` (Number: 50 – 90, default 75)
  - `TiltX` (Number: -1.0 to 1.0, slosh tilt)
  - `IsSyncing` (Boolean: triggers vortex eddy animation)
  - `PortalDown` (Boolean: shifts aura to offline crimson alert)
  - `TriggerTap` (Trigger: fires particle splash & surface ripple)

### Artboard 2: `WhatIfSimulatorDial` (380 × 220)
- **Interactive Scrubber Dial**: Real-time projection arc computing $\Delta\%$ as students simulate bunks or attends.
- **Target Notch**: White illuminated beacon on the arc marking target compliance.

### Artboard 3: `SubjectAttendanceCard` (360 × 96)
- **Subject Bento Tile**: Tactile micro-card with progress fill and instant ratio readouts (e.g. 28/34 classes).

### Artboard 4: `LiquidDockNavBar` (320 × 64)
- **Tactile Floating Dock**: Fluid magnetic blob indicator morphing smoothly between *Overview*, *What-If*, and *Insights*.

### Artboard 5: `FullScreenMockup` (360 × 620)
- **Full Mobile Experience**: Assembles all components into a phone preview running at 60 FPS.

---

## 🚀 How to Run the Showcase

You can run the showcase directly with Node.js:

```bash
cd attendance_rive_project
node server.js
```

Or simply open `index.html` in any web browser!

---

## 📱 Flutter Integration

The widget in `flutter_integration/rive_attendance_hero.dart` is 100% compatible with Utopia's existing dependencies (`rive: ^0.13.20`).

To integrate in the future:
1. Export `.riv` file from Rive Studio to `assets/rive/attendance_hero.riv`.
2. Drop `rive_attendance_hero.dart` into `lib/widgets/`.
3. Use `<RiveAttendanceHeroCard attendancePct={overall} isSyncing={_isSyncingLive} />` inside `lib/screens/attendance_screen.dart`.
