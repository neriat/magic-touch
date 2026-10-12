# 03 — Touch Input (MultitouchSupport bridge)

## 1. Why a private framework

Public AppKit APIs only deliver touches to a focused view (`NSTouch` with `allowedTouchTypes = .indirect`). They do not deliver touches globally. `NSEvent` global monitors do not deliver raw touches either. **MultitouchSupport.framework** (`/System/Library/PrivateFrameworks/MultitouchSupport.framework`) is the only way to receive every contact on every trackpad system-wide, with positions, velocity and size. Well-known apps such as BetterTouchTool, MiddleClick and Jitouch use it.

Consequences:
- The app is not sandboxed and cannot ship on the App Store.
- All private API use is isolated in `CMultitouch` and `MTSBridge`.
- Symbols are resolved at runtime with `dlopen`/`dlsym`. The app never links the framework at build time. Recent SDKs do not ship a `.tbd` for it, and runtime loading lets the app degrade gracefully.

## 2. C declarations (`CMultitouch/include/CMultitouch.h`)

```c
#pragma once
#include <CoreFoundation/CoreFoundation.h>

typedef struct { float x, y; } MTPoint;
typedef struct { MTPoint position; MTPoint velocity; } MTVector;

typedef enum {
    MTTouchStateNotTracking   = 0,
    MTTouchStateStartInRange  = 1,
    MTTouchStateHoverInRange  = 2,
    MTTouchStateMakeTouch     = 3,
    MTTouchStateTouching      = 4,
    MTTouchStateBreakTouch    = 5,
    MTTouchStateLingerInRange = 6,
    MTTouchStateOutOfRange    = 7
} MTTouchState;

typedef struct {
    int32_t      frame;
    double       timestamp;
    int32_t      identifier;     // stable per contact (path index)
    MTTouchState state;
    int32_t      fingerID;       // 1…5 guessed finger; unreliable, do not depend on it
    int32_t      handID;
    MTVector     normalized;     // position 0…1, velocity in normalized units/s
    float        size;           // "zTotal"
    int32_t      unknown1;
    float        angle;          // radians
    float        majorAxis;
    float        minorAxis;
    MTVector     absolute;       // millimetres (position) and mm/s
    int32_t      unknown2[2];
    float        density;
} MTTouch;

typedef void *MTDeviceRef;
typedef int (*MTFrameCallback)(MTDeviceRef device, MTTouch *touches,
                               int32_t numTouches, double timestamp, int32_t frame);

// Function-pointer typedefs resolved via dlsym:
typedef CFMutableArrayRef (*MTDeviceCreateList_t)(void);
typedef void  (*MTRegisterContactFrameCallback_t)(MTDeviceRef, MTFrameCallback);
typedef void  (*MTUnregisterContactFrameCallback_t)(MTDeviceRef, MTFrameCallback);
typedef int   (*MTDeviceStart_t)(MTDeviceRef, int32_t mode);   // mode 0
typedef int   (*MTDeviceStop_t)(MTDeviceRef);
typedef bool  (*MTDeviceIsBuiltIn_t)(MTDeviceRef);
typedef int   (*MTDeviceGetSensorSurfaceDimensions_t)(MTDeviceRef, int32_t *w, int32_t *h); // 1/100 mm
typedef int   (*MTDeviceGetFamilyID_t)(MTDeviceRef, int32_t *familyID);
typedef int   (*MTDeviceGetDeviceID_t)(MTDeviceRef, uint64_t *deviceID);
typedef bool  (*MTDeviceIsRunning_t)(MTDeviceRef);
```

> ⚠️ The `MTTouch` layout is reverse-engineered. Its expected size on 64-bit macOS is **96 bytes**. On first frame, `MTSBridge` must run a **layout sanity check**:
> - `normalized.position` ∈ [0, 1]
> - `state` ∈ 0…7
> - `identifier` ≥ 0
> - `timestamp` is monotonic
>
> If more than 5% of the first 200 touches fail the check, the bridge disables itself and raises the issue "Touch input format not recognized on macOS X.Y". The size constant and the field offsets are documented with `static_assert`s in a C file.

## 3. `MTSBridge` design

```swift
public final class MultitouchBridge: @unchecked Sendable {
    public static let shared: MultitouchBridge   // C callbacks cannot capture context
    public enum LoadError: Error { case frameworkMissing, symbolMissing(String), layoutMismatch }

    public func load() throws                    // dlopen + dlsym all symbols
    public func devices() -> [MTDevice]          // MTDeviceCreateList
    public func start(_ device: MTDevice, sink: FrameSink)
    public func stop(_ device: MTDevice)
}

public struct MTDevice: Sendable, Hashable {
    let ref: UnsafeMutableRawPointer             // MTDeviceRef (retained by the list we keep alive)
    public let id: UInt64
    public let isBuiltIn: Bool
    public let familyID: Int32
    public let surfaceSizeMM: SIMD2<Float>?      // width/height in mm
}

public protocol FrameSink: AnyObject, Sendable {
    func receive(_ frame: TouchFrame)            // called on MT thread
}
```

Callback mechanics:
- There is one global `@convention(c)` function, `mtFrameCallback`. It looks up the sink by device pointer in a `Mutex<[UnsafeMutableRawPointer: FrameSink]>` table. The table is read-mostly, and the lookup is O(1).
- The callback converts `MTTouch` to `TouchPoint`:
  - Map `state` to `TouchPhase`.
  - Drop `NotTracking` and `OutOfRange`.
  - Keep `Hover`/`Linger` as `.hovering`. The engine ignores hovering touches, but the visualizer can draw them faintly.
- The callback builds a `TouchFrame` and calls `sink.receive`. It must return `0`.
- The `CFMutableArray` returned by `MTDeviceCreateList` must stay retained for the lifetime of the devices. Store it in the bridge.

Mapping `MTTouchState` to `TouchPhase`:

| MT state | TouchPhase |
|---|---|
| MakeTouch (3) | `.began` (only if `id` was not already active) |
| Touching (4) | `.moved` if the position moved more than 0.0005 from where the touch last reported `.began`/`.moved` (so slow drift still produces moves), otherwise `.stationary`. A Touching contact that was never seen begin (the device started mid-touch) is reported as `.began` |
| BreakTouch (5) | `.ended` |
| StartInRange, HoverInRange, LingerInRange | `.hovering`. If the id was active (it went from touching straight to hovering), synthesize `.ended` at its last touching position |
| NotTracking, OutOfRange | dropped. If the id was active, synthesize `.ended` |

**Empty frames:** MT sends a final frame with `numTouches == 0` when the last finger lifts. The bridge must forward it, because the engine uses it to close sessions. An active id that is missing from a frame (including an empty one) gets a synthesized `.ended` at its last position in that frame. BreakTouch for an id that is not active is dropped.

## 4. Coordinate system

- `position` is normalized: **x = 0 at the left edge and 1 at the right edge. y = 0 at the bottom (the edge nearest the user) and 1 at the top (the edge nearest the screen).**
- Zones in config use the **same convention**, so "Top Edge" means `y ∈ [0.8, 1.0]`.
- Any UI canvas (Phase 2) must flip y when drawing, because SwiftUI's origin is top-left. Keep this conversion in **one helper**, such as `func viewPoint(_ p: SIMD2<Float>, in size: CGSize) -> CGPoint`.
- Aspect ratio: draw the pad using `surfaceSizeMM` when it is available, for example about 160 × 100 mm on a 16" MacBook Pro or about 160 × 115 mm on a Magic Trackpad. Fall back to 16:10.
- Distances in thresholds are expressed in **normalized units of the shorter axis**, so behavior is similar across trackpad sizes. Store `minorAxisScale = min(w,h) / max(w,h)` per device, and convert with `distanceNorm(a, b, device)`. Document this helper in `TouchCore`.
- An optional per-device calibration lets the user swap or invert axes. It should never be needed, but it is cheap insurance against a future layout change.

## 5. `DeviceManager` (TouchCore + SystemIntegration glue)

Responsibilities:
- Enumerate devices at start. Start every device, or only the devices the user enabled in Settings ▸ Devices.
- **Hot-plug:** Use `IOServiceAddMatchingNotification` for `AppleMultitouchDevice` (`kIOFirstMatchNotification` and `kIOTerminatedNotification`). On any change, debounce for 500 ms, then re-enumerate with `MTDeviceCreateList`. Stop removed devices and start new ones. This covers a Bluetooth Magic Trackpad connecting or disconnecting.
- **Sleep/wake:** On `NSWorkspace.didWakeNotification`, wait 1 s, then stop, re-enumerate and start all devices. Devices often stop delivering frames after sleep.
- **Watchdog:** If a device is reported running and the user is clearly using the trackpad, but no frame arrives for 10 s, restart that device. "Clearly using the trackpad" means the event tap sees `scrollWheel` or `gesture` events from it. Log this event. A CGEvent does not say which trackpad produced it, so a restart happens only when **every** running device has been silent for 10 s. The check runs only when activity is reported (`DeviceManager.noteTrackpadActivity()`), so it costs nothing while idle. Since M5 the app's event tap reports activity: an unmarked scroll with a scroll phase or a gesture-family event (mouse wheels and momentum don't count), checked once a second ([09 §12](09-system-integration.md#12-implementation-notes-m5)). Each restart is a `STATE` log line.
- Expose `devices: [DeviceInfo]` (observable on the main actor) and `frames: AsyncStream<TouchFrame>`, which merges all devices.

```swift
public struct DeviceInfo: Sendable, Identifiable, Hashable {
    public let id: UInt64
    public var name: String          // "Built-in Trackpad" / "Magic Trackpad"
    public var isBuiltIn: Bool
    public var surfaceSizeMM: SIMD2<Float>?
    public var isRunning: Bool
    public var framesPerSecond: Double   // measured, for Settings ▸ Devices
    public var enabled: Bool             // user setting
}
```

## 6. `mtctl dump` (formerly `mtdump`)

`mtctl dump [--device N] [--json] [--record out.mtrec] [--duration 10] [--list]` (`make dump`). M3 moved the M1 `mtdump` executable into `mtctl` unchanged ([13 §2](13-cli-and-verification.md#2-commands)).

- It prints one line per frame: `t=… dev=… n=2 [#3 (0.81,0.42) v=(0.0,1.2) s=0.9] …`.
- `--record` writes the `.mtrec` format defined in [13 §10](13-cli-and-verification.md#10-recording-format-mtrec).
- It is used in M1 to validate the bridge before any UI exists, and later to capture test fixtures.

## 7. Failure modes

| Failure | Detection | Behavior |
|---|---|---|
| Framework is missing | `dlopen` returns NULL | Issue: "Touch input unavailable." Disable the engine. The UI still works for editing. |
| A symbol is missing | `dlsym` returns NULL | Same as above, and the issue names the missing symbol. |
| Layout mismatch | Sanity check (§2) | Same as above. Suggest updating the app. |
| No devices | Empty list | Issue: "No trackpad found" in the menu and in `mtctl doctor`. Keep watching hot-plug. |
| A device stops sending frames | Watchdog | Restart the device. Log it. |
| Input Monitoring is required (future macOS) | Devices start, but no frames arrive while the HID tap sees trackpad activity | Show the permission prompt for Input Monitoring. See [09](09-system-integration.md). |

## 8. Implementation notes (M1)

Measured on macOS 27.0 (build 26A428), Apple silicon, built-in trackpad (family 109, 124.8 × 76.8 mm):
- Every symbol in §2 resolves with `dlsym`. `sizeof(MTTouch)` is 96 and the field offsets match the header. `layout_checks.c` pins them with `_Static_assert`s.
- Real frames arrive at about 125 Hz (8 ms apart) and pass the sanity check. Positions are bottom-left origin as documented, and the empty frame after the last lift is delivered. On BreakTouch the framework zeroes `size`, `majorAxis` and `minorAxis`.
- No frames arrive while nothing touches the pad, so an idle running device costs nothing.

Where things live (adjusting §3 and §5 to the module boundaries of [02](02-architecture.md)):
- `FrameSink` lives in `TouchCore`, so both the bridge and `TouchCore`'s `FrameHub` can use it.
- `DeviceManager` (TouchCore) drives the bridge through the `MultitouchDeviceProvider` protocol, which `MultitouchBridge` conforms to. TouchCore cannot import MTSBridge, and tests substitute a fake provider.
- `DeviceManager` exposes `devices` (observable on the main actor) and a `FrameHub` (`hub`). `hub.frames()` returns a new `AsyncStream` per subscriber (`.bufferingNewest(256)`, drops counted per device), and `hub.history` is the lock-protected `FrameRingBuffer` (256 frames per device) that visualizers read without observation.
- `TouchSource` is the protocol for anything that produces frames: `DeviceManager` (live) and `FakeTouchSource` (plays a `.mtrec`; used by previews, `--uitest` and tests).
- The IOKit hot-plug and NSWorkspace sleep/wake observers live in `SystemIntegration.DeviceEventMonitor` (AppKit is not allowed in TouchCore). They call `devicesDidChange()` (debounced 500 ms), `systemWillSleep()` (stop all) and `systemDidWake()` (restart all after 1 s).
- The layout sanity check allows normalized positions in [-0.05, 1.05], because real contacts at the edge can read slightly outside the unit square. It runs per device on the first 200 contacts and then costs nothing.
