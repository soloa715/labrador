# ADR 0001: Flutter for all platforms

Status: Proposed · 2026-12-15

## Context
Labrador must ship on Android, iOS, Windows, macOS and Linux from one team, call into a native Go library (the embedded Tailscale node), and look the same everywhere following one design system.

## Options
| | Flutter | React Native (+ Windows/macOS forks) | Kotlin Multiplatform + Compose MP | Tauri / Electron |
| --- | --- | --- | --- | --- |
| All 5 platforms, first-party | Yes | Partial (desktop via Microsoft forks, no Linux) | Yes (iOS UI newer) | Desktop strong, mobile young (Tauri) |
| Native FFI to a C/Go lib | `dart:ffi` + ffigen, simple | JSI/TurboModules per platform | cinterop/JNI | Rust FFI easy, mobile harder |
| Custom design system | Full control, pixel-identical | Native widgets differ | Full control | Web, full control |
| Home-screen widgets | Native code per OS (same for all options) | same | same | same |

## Decision
Flutter, with Riverpod, go_router and drift. Native code only for OS widgets, tray/menu bar and WebView proxy hooks.

## Consequences
- One UI codebase and one test suite; golden tests cover every platform's layout.
- Platform-native look is traded for a consistent Labrador look (we want that).
- Team needs Dart and a little Swift/Kotlin for widgets.

## Update 2026-12-15: iOS dropped
Platforms are now Android, Windows, macOS and Linux. Sharing an iPhone app needs the paid Apple Developer Program, which doesn't fit a free app. The decision for Flutter stands; iOS could be added later without changing it.
