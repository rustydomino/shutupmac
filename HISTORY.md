# ShutUpMac

> This document records the investigation and architecture of the original
> standalone notification-dismissal engine. For the current integrated
> ShutUpMac + Notilog application, see `README.md` and `CHANGELOG.md`.

> **Historical scope:** The architecture and investigation below describe
> behavior before macOS 27. This work was developed mostly, but not
> exclusively, on macOS Sequoia and Tahoe. Treat those sections as a record of
> the earlier implementation; the macOS 27 findings and compatibility update
> are documented at the end of this file.

## Overview

This project implements a native Swift command-line utility that
automatically clears macOS Notification Center using the Accessibility
(AX) API.

The objective was to eliminate brittle GUI automation (mouse clicks,
keyboard navigation, macro tools) and replace it with a robust
implementation that interacts directly with macOS accessibility objects.

The pre-macOS 27 implementation used the public Accessibility framework to:

-   Open Notification Center
-   Locate the "Clear Notifications..." control
-   Reveal the hidden context menu
-   Invoke **Clear All Notifications**
-   Close Notification Center

No mouse movement or synthetic mouse clicks are required.

------------------------------------------------------------------------

## Background

The original implementation relied on Keysmith to execute a keyboard
macro similar to:

``` text
Ctrl-Alt-Cmd-N
Tab
Tab
Space
Tab
Return
Escape
```

While functional, this depended entirely on keyboard focus and the
current accessibility tab order.

The goal became replacing this workflow with a native Swift
implementation.

------------------------------------------------------------------------

## Investigation

Several approaches were explored.

### AppleScript

AppleScript was able to send keyboard events (such as Escape) but could
not reliably discover or invoke the required Notification Center
controls.

Useful for prototyping, but insufficient as a complete solution.

### Hammerspoon

Hammerspoon was evaluated because it exposes the macOS Accessibility API
through Lua.

Significant progress was made:

-   dumping AX trees
-   identifying Notification Center objects
-   experimenting with UI traversal
-   testing AX actions

However, Hammerspoon was unable to reliably expose some of the controls
ultimately required for a fully native solution.

### Accessibility Inspector

Apple's Accessibility Inspector (part of Xcode) proved essential.

It revealed that the hidden "Clear All Notifications" control is **not**
a button.

Instead it appears as:

-   Role: `AXMenuItem`
-   Title: `Clear All Notifications`
-   Identifier: `menuAction:`

with actions including:

-   `AXPress`
-   `AXPick`
-   `AXCancel`

This discovery unlocked the native implementation.

------------------------------------------------------------------------

## Pre-macOS 27 Architecture

### Opening Notification Center

Rather than synthesizing a keyboard shortcut, the utility locates:

-   Application: `ControlCenter`
-   Menu Bar Item: `com.apple.menuextra.clock`

and invokes:

`AXPress`

Opening and closing Notification Center are both performed using the
same AX action.

------------------------------------------------------------------------

### Locating Notification Center

After opening:

-   perform a hit-test at a known location
-   obtain the parent chain
-   locate the Notification Center AXWindow

------------------------------------------------------------------------

### Finding the Clear Button

Recursively search the accessibility tree until locating:

-   Role: `AXMenuButton`
-   Identifier: `xmark`

This corresponds to the "Clear Notifications..." control.

------------------------------------------------------------------------

### Revealing the Menu

Invoke:

`AXShowMenu`

This causes the hidden menu item to appear.

------------------------------------------------------------------------

### Clearing Notifications

Recursively search again for:

-   Role: `AXMenuItem`
-   Title: `Clear All Notifications`

Invoke:

`AXPress`

Notifications are cleared immediately.

------------------------------------------------------------------------

### Closing Notification Center

Invoke `AXPress` again on the Clock menu bar item.

This cleanly dismisses Notification Center without keyboard simulation.

------------------------------------------------------------------------

## Technologies Used

-   Swift
-   ApplicationServices.framework
-   Accessibility (AX) API
-   CoreGraphics
-   AppKit
-   Accessibility Inspector (Xcode)

Historical tools used during reverse engineering:

-   Hammerspoon
-   AppleScript

------------------------------------------------------------------------

## Pre-macOS 27 Status

-   Native Swift implementation
-   No mouse movement
-   No mouse clicks
-   No keyboard navigation
-   No dependence on user-configured shortcuts
-   Pure Accessibility-based interaction

The original dismissal engine is now one subsystem of the integrated ShutUpMac
application. The current app adds embedded Notilog monitoring, Activity history,
rules-based automation, privacy controls, retention management, and a native
macOS Settings interface. Remaining release work is primarily distribution
validation, packaging, and documentation rather than core feature development.

------------------------------------------------------------------------

## macOS 27 (Golden Gate) Findings

The following Accessibility behavior was confirmed on macOS 27.3, build
26C62, during the Golden Gate compatibility investigation.

### Opening and closing Notification Center

The old search for the Clock menu extra in the Control Center and
SystemUIServer application trees does not reliably find it on macOS 27. The
actionable Clock item is owned by `MenuBarAgent`
(`com.apple.MenuBarAgent`). Its Accessibility element is:

- Role: `AXMenuBarItem`
- Subrole: `AXMenuExtra`
- Identifier: `com.apple.menuextra.clock`
- Actions: `AXShowMenu` and `AXPress`

The confirmed coordinate-free route is to read `AXExtrasMenuBar` from the
MenuBarAgent application element, traverse the available descendants, and
match the Clock identifier. A standalone probe also found the item through
`AXWindows`. Child positions vary and must not be treated as stable
identifiers.

One `AXPress` opens Notification Center when it is closed. A separately
issued `AXPress` closes it when it is open. Accessibility Inspector and the
standalone probe both confirmed this toggle behavior. Fixed screen coordinates
and synthetic keypresses are not needed for this route.

### Compatibility update

The shared ShutUpMac engine now searches MenuBarAgent first, using
`AXExtrasMenuBar` and then its Accessibility windows, and retains the earlier
Control Center and SystemUIServer searches as fallbacks for older macOS
versions. The lookup resolves the process and matches the Clock identifier at
runtime; it does not depend on a PID or child index.

Both the GUI app and `shutupmac-cli` use this shared path. The app and CLI
schemes built, the existing Xcode test suite passed, and the integrated
clear-all action was manually verified on the affected Golden Gate system.
Older macOS releases were not available for live testing, so backward
compatibility relies on retaining the previous discovery path.

### Scope of the findings

The change addresses how the Clock trigger is discovered and pressed. The
notification clearing flow continues to locate and invoke the accessible
“Clear All Notifications” menu item after Notification Center opens. Earlier
captures of Notification Center and UserNotificationCenter application roots
showed no usable notification window tree in some states, so those roots alone
are not a dependable way to discover the Clock trigger.

------------------------------------------------------------------------

## License

GPL2.0
