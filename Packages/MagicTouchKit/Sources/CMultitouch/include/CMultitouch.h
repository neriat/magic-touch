// CMultitouch.h
// Declarations for the private MultitouchSupport.framework types and
// function-pointer typedefs (docs/03 §2). Nothing here links against the
// framework; MTSBridge resolves the symbols at runtime with dlopen/dlsym.
//
// The MTTouch layout is reverse-engineered. layout_checks.c pins its size and
// field offsets with static asserts, and MTSBridge runs a runtime sanity check
// on the first touches it receives.

#ifndef CMULTITOUCH_H
#define CMULTITOUCH_H

#include <CoreFoundation/CoreFoundation.h>
#include <stdbool.h>
#include <stdint.h>

/// Version of this header's struct layout declarations. Bumped whenever the
/// declared layout changes, so MTSBridge can validate it at startup.
#define CMT_HEADER_LAYOUT_VERSION 1

/// Expected size of one MTTouch on 64-bit macOS, in bytes.
#define CMT_MTTOUCH_EXPECTED_SIZE 96

/// A point in the touch surface's coordinate space.
typedef struct {
    float x, y;
} MTPoint;

/// A position plus a velocity.
typedef struct {
    MTPoint position;
    MTPoint velocity;
} MTVector;

/// The lifecycle state of one contact.
typedef enum {
    MTTouchStateNotTracking = 0,
    MTTouchStateStartInRange = 1,
    MTTouchStateHoverInRange = 2,
    MTTouchStateMakeTouch = 3,
    MTTouchStateTouching = 4,
    MTTouchStateBreakTouch = 5,
    MTTouchStateLingerInRange = 6,
    MTTouchStateOutOfRange = 7
} MTTouchState;

/// One contact, as delivered by the contact frame callback.
typedef struct {
    int32_t frame;
    double timestamp;
    int32_t identifier;   // stable per contact (path index)
    MTTouchState state;
    int32_t fingerID;     // 1…5 guessed finger; unreliable, do not depend on it
    int32_t handID;
    MTVector normalized;  // position 0…1 (origin bottom-left), velocity in normalized units/s
    float size;           // "zTotal"
    int32_t unknown1;
    float angle;          // radians
    float majorAxis;
    float minorAxis;
    MTVector absolute;    // millimetres (position) and mm/s
    int32_t unknown2[2];
    float density;
} MTTouch;

/// An opaque MultitouchSupport device.
typedef void *MTDeviceRef;

/// The contact frame callback. Must return 0.
typedef int (*MTFrameCallback)(MTDeviceRef device, MTTouch *touches, int32_t numTouches, double timestamp,
                               int32_t frame);

// Function-pointer typedefs resolved via dlsym.
typedef CFMutableArrayRef (*MTDeviceCreateList_t)(void);
typedef void (*MTRegisterContactFrameCallback_t)(MTDeviceRef, MTFrameCallback);
typedef void (*MTUnregisterContactFrameCallback_t)(MTDeviceRef, MTFrameCallback);
typedef int (*MTDeviceStart_t)(MTDeviceRef, int32_t mode);  // mode 0
// MTDeviceStop is deliberately not declared: Magic Touch must never stop a device (docs/03 §5.1).
typedef bool (*MTDeviceIsBuiltIn_t)(MTDeviceRef);
typedef int (*MTDeviceGetSensorSurfaceDimensions_t)(MTDeviceRef, int32_t *w, int32_t *h);  // 1/100 mm
typedef int (*MTDeviceGetFamilyID_t)(MTDeviceRef, int32_t *familyID);
typedef int (*MTDeviceGetDeviceID_t)(MTDeviceRef, uint64_t *deviceID);
typedef bool (*MTDeviceIsRunning_t)(MTDeviceRef);

/// Returns CMT_HEADER_LAYOUT_VERSION. Defined in layout_checks.c.
int32_t cmt_header_layout_version(void);

/// Returns sizeof(MTTouch) as compiled. Defined in layout_checks.c.
size_t cmt_mttouch_size(void);

#endif /* CMULTITOUCH_H */
