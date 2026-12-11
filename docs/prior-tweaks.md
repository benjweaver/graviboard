# Prior Tweaks

This project is a clean-room implementation written from scratch under GPL-3.0-or-later. No code from prior tweaks is incorporated.

Historical context surveyed before implementation:

- **Graviboard** (Conrad Kramer, iOS 4–6): Proprietary, closed-source, legacy 32-bit/rootful.
- **Gravity** (julioverne, iOS 7–13): Legacy rootful tweak; public repo source covers iOS 7–9 only and has no license.
- **Gravitas** (codyd51, iOS 8): Legacy iOS 8 implementation.
- **Gravitation** (Kritanta, 2020, Dragon License v1): iOS 13/14 `UIDynamicAnimator` tweak hooking `originForIconAtIndex:` and `setVisibleColumnRange:`. Community 2026 rootless forks (`chxhua2k7/Gravitation`, `CommandPrompt553/Gravitation`) recompiled the 2020 `Tweak.xm` for rootless packaging without updating the physics engine or SpringBoard layout/lifecycle assumptions for iOS 18+.
