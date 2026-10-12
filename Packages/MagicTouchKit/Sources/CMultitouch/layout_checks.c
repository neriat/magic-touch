// layout_checks.c
// Compile-time checks of the struct layouts declared in CMultitouch.h
// (docs/03 §2). If MultitouchSupport ever changes MTTouch, update the header,
// these asserts, and CMT_HEADER_LAYOUT_VERSION together.

#include "CMultitouch.h"

#include <assert.h>
#include <stddef.h>

_Static_assert(sizeof(MTPoint) == 8, "MTPoint is two floats");
_Static_assert(sizeof(MTVector) == 16, "MTVector is two MTPoints");
_Static_assert(sizeof(MTTouchState) == 4, "MTTouchState is a 32-bit enum");

_Static_assert(sizeof(MTTouch) == CMT_MTTOUCH_EXPECTED_SIZE, "MTTouch must be 96 bytes on 64-bit macOS");
_Static_assert(_Alignof(MTTouch) == 8, "MTTouch is 8-byte aligned (it holds a double)");

_Static_assert(offsetof(MTTouch, frame) == 0, "MTTouch.frame offset");
_Static_assert(offsetof(MTTouch, timestamp) == 8, "MTTouch.timestamp offset");
_Static_assert(offsetof(MTTouch, identifier) == 16, "MTTouch.identifier offset");
_Static_assert(offsetof(MTTouch, state) == 20, "MTTouch.state offset");
_Static_assert(offsetof(MTTouch, fingerID) == 24, "MTTouch.fingerID offset");
_Static_assert(offsetof(MTTouch, handID) == 28, "MTTouch.handID offset");
_Static_assert(offsetof(MTTouch, normalized) == 32, "MTTouch.normalized offset");
_Static_assert(offsetof(MTTouch, size) == 48, "MTTouch.size offset");
_Static_assert(offsetof(MTTouch, unknown1) == 52, "MTTouch.unknown1 offset");
_Static_assert(offsetof(MTTouch, angle) == 56, "MTTouch.angle offset");
_Static_assert(offsetof(MTTouch, majorAxis) == 60, "MTTouch.majorAxis offset");
_Static_assert(offsetof(MTTouch, minorAxis) == 64, "MTTouch.minorAxis offset");
_Static_assert(offsetof(MTTouch, absolute) == 68, "MTTouch.absolute offset");
_Static_assert(offsetof(MTTouch, unknown2) == 84, "MTTouch.unknown2 offset");
_Static_assert(offsetof(MTTouch, density) == 92, "MTTouch.density offset");

int32_t cmt_header_layout_version(void) {
    return CMT_HEADER_LAYOUT_VERSION;
}

size_t cmt_mttouch_size(void) {
    return sizeof(MTTouch);
}
